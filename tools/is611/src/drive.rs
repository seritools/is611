//! Commands for the drives behind the adapter

use std::collections::BTreeMap;
use std::io::{Read, Seek, SeekFrom};
use std::thread::sleep;
use std::time::{Duration, Instant};

use anyhow::Result;

use crate::adapter::{Adapter, DEV_SELECT, DEV_TABLE, GEOMETRY, IDE_CONTROL, LUN_TYPE, PIO_REQUEST, SSTATUS, UDMA_MODE};
use crate::identify::{self as id, word};
use crate::os::{self, DiskId, disk_label};
use crate::scsi::AlignedBuf;
use crate::{Mode, confirm};

#[derive(Clone, Copy)]
pub struct Drive {
    pub index: usize,
    pub name: &'static str,
    pub lba: bool,
}

/// The hard disks the adapter found
pub fn drives(a: &Adapter) -> Result<Vec<Drive>> {
    let table = a.peek(DEV_TABLE, 30)?;
    let select = a.peek(DEV_SELECT, 2)?;
    let mut found = Vec::new();
    for (index, name) in [(0, "master"), (1, "slave")] {
        let flags = table[15 * index];
        // bit 7 = present, bit 4 = ATAPI (CD-ROM and similar)
        if flags & 0x80 == 0 || flags & 0x10 != 0 {
            continue;
        }
        found.push(Drive { index, name, lba: select[index] & 0x40 != 0 });
    }
    Ok(found)
}

/// The IDE hard disk behind this disk. The adapter numbers its LUNs in the
/// order it found the drives (SATA, IDE master, IDE slave); the patch keeps
/// the device type of the last command's LUN, which is this peek's own
pub fn this_drive(a: &Adapter, found: &[Drive]) -> Result<Option<Drive>> {
    let index = match a.peek1(LUN_TYPE)? {
        2 => 0,
        3 => 1,
        _ => return Ok(None),
    };
    Ok(found.iter().find(|d| d.index == index).copied())
}

fn line(label: &str, value: impl std::fmt::Display) {
    println!("{label:19}{value}");
}

fn current_mode(a: &Adapter, found: &[Drive], index: usize, data: Option<&[u8]>, table: &[u8]) -> Result<String> {
    // Device table +0 bit 6: the adapter uses DMA with this drive
    if table[15 * index] & 0x40 != 0 {
        return Ok(id::dma_current(data));
    }
    let request = a.peek1(PIO_REQUEST)?;
    Ok(format!("PIO{}", id::pio_current(table, request, found.iter().any(|d| !d.lba))))
}

/// What the adapter uses now, the size is what the OS sees
fn geometry_text(a: &Adapter, drive: Drive, data: Option<&[u8]>) -> Result<String> {
    let (sectors, sector_size) = a.capacity()?;
    let size = id::size_text(sectors, sector_size as u64);
    if drive.lba {
        return Ok(format!("LBA ({size})"));
    }

    // Mailbox: marker C5, sectors, heads, last sector number (3 bytes)
    let m = a.peek(GEOMETRY + 16 * drive.index as u16, 6)?;
    if m[0] == 0xC5 {
        let (spt, heads) = (m[1] as u32, m[2] as u32);
        let last = (m[3] as u32) << 16 | (m[4] as u32) << 8 | m[5] as u32;
        let cylinders = (last + 1) / (heads * spt).max(1);
        return Ok(format!("CHS {cylinders}, {heads}, {spt} ({size}) (overridden)"));
    }

    // Otherwise the patch uses the geometry from IDENTIFY
    Ok(match data {
        Some(d) => format!("CHS {}, {}, {} ({size})", word(d, 1), word(d, 3), word(d, 6)),
        None => format!("CHS ({size})"),
    })
}

pub fn show(a: &Adapter, found: &[Drive], drive: Drive) -> Result<()> {
    let data = a.identify();
    line("Drive:", model(a, data.as_deref())?);
    if data.is_none() {
        line("IDENTIFY:", "no answer from the drive");
    }
    let data = data.as_deref();

    let table = a.peek(DEV_TABLE, 30)?;

    if let Some(d) = data {
        line("Firmware:", id::string(d, 23, 26));
        line("Serial:", id::string(d, 10, 19));
        line("ATA version:", id::version_text(d));
        line("Cache:", id::cache_text(d));
    }

    let mut name = drive.name.to_string();
    name[..1].make_ascii_uppercase();
    line("IDE Drive Select:", name);

    if let Some(d) = data {
        let (c, h, s) = (word(d, 1) as u64, word(d, 3) as u64, word(d, 6) as u64);
        line("Reported LBA Size:", id::lba_size_text(d));
        line("Reported CHS Size:", format!("{c}, {h}, {s} ({})", id::size_text(c * h * s, 512)));
    }

    line("Current geometry:", geometry_text(a, drive, data)?);
    line("Block Mode:", id::block_text(data, &table, drive.index));

    let modes = data.map_or(vec!["N/A".to_string()], id::transfer_modes);
    line("Transfer Modes:", &modes[0]);
    for more in &modes[1..] {
        line("", more);
    }

    line("Current Mode:", current_mode(a, found, drive.index, data, &table)?);
    line("IORDY:", id::iordy_text(a.peek1(IDE_CONTROL)?, data));

    if let Some(d) = data {
        line("PIO cycle:", id::cycle_text(d));
        line("Features:", id::features_text(d));
    }
    Ok(())
}

/// The model from IDENTIFY; the ROM's INQUIRY can carry another drive's
/// (it refreshes its copy only for IDE drives)
fn model(a: &Adapter, data: Option<&[u8]>) -> Result<String> {
    match data {
        Some(d) => Ok(id::string(d, 27, 46)),
        None => a.name(),
    }
}

/// True if this disk is the SATA drive
pub fn is_sata(a: &Adapter) -> Result<bool> {
    Ok(a.peek1(LUN_TYPE)? == 1)
}

/// Overview of the SATA drive; the CHS and transfer mode settings are IDE only
pub fn show_sata(a: &Adapter) -> Result<()> {
    let data = a.identify();
    line("Drive:", model(a, data.as_deref())?);
    let Some(data) = data else {
        line("IDENTIFY:", "no answer from the drive");
        return Ok(());
    };
    let d = &data[..];

    line("Firmware:", id::string(d, 23, 26));
    line("Serial:", id::string(d, 10, 19));
    line("ATA version:", id::version_text(d));
    line("Connected to:", format!("SATA, link at {}", id::link_text(a.peek1(SSTATUS)?)));
    if let Some(sata) = id::sata_text(d) {
        line("SATA speeds:", sata);
    }

    let mut size = id::lba_size_text(d);
    if let Some(physical) = id::physical_sector_text(d) {
        size += &format!(", {physical}");
    }
    line("Size:", size);
    if let Some(rotation) = id::rotation_text(d) {
        line("Rotation:", rotation);
    }
    line("Features:", id::features_text(d));
    line("", id::sata_features_text(d));
    Ok(())
}

/// MB/s of 64 KB reads from the start of the disk, past any cache
fn read_speed(a: &Adapter, seconds: f64) -> Option<f64> {
    let mut file = a.d.open_direct().ok()?;
    let mut buf = AlignedBuf::new(65536);
    // Untimed, it wakes a drive in standby (that can take seconds). The middle
    // of the disk, the start can still be in the drive's buffer
    let (sectors, sector_size) = a.capacity().ok()?;
    let middle = (sectors * sector_size as u64 / 2) & !0xFFFF;
    file.seek(SeekFrom::Start(middle)).ok()?;
    file.read(buf.as_mut()).ok().filter(|&got| got > 0)?;
    file.seek(SeekFrom::Start(0)).ok()?;
    let mut total = 0usize;
    let start = Instant::now();
    while start.elapsed().as_secs_f64() < seconds {
        match file.read(buf.as_mut()) {
            Ok(0) | Err(_) => return None,
            Ok(got) => total += got,
        }
    }
    Some(total as f64 / 1e6 / start.elapsed().as_secs_f64())
}

/// STANDBY IMMEDIATE, like hdparm -y
pub fn standby(a: &Adapter) -> i32 {
    if a.ata_nondata(0xE0) {
        println!("The drive is in standby, the next access spins it up.");
        0
    } else {
        println!("The drive refused STANDBY IMMEDIATE.");
        1
    }
}

pub fn bench(a: &Adapter) -> Result<i32> {
    println!("Reading for a few seconds...");
    match read_speed(a, 3.0) {
        Some(speed) => {
            println!("Reading:  {speed:.2} MB/s");
            Ok(0)
        }
        None => {
            println!("Reading:  failed, wrong geometry?");
            Ok(1)
        }
    }
}

/// PIO mode 0..4 through the patch, None for the adapter's own choice. The
/// patch applies it before the next command
fn set_pio(a: &Adapter, pio: Option<u8>) -> Result<()> {
    // bit 7: use this mode, bit 6: apply it
    let request = pio.map_or(0x40, |p| 0x80 | 0x40 | p);
    a.poke(PIO_REQUEST, &[request])?;
    a.capacity()?;
    Ok(())
}

/// Ultra DMA mode 0..6 for the drive, or None for no DMA. False if the drive
/// refused the mode
fn set_dma(a: &Adapter, index: usize, udma: Option<u8>) -> Result<bool> {
    if let Some(udma) = udma {
        let select = a.peek1(DEV_SELECT + index as u16)?;

        // SET FEATURES 03 sets the transfer mode, 0x40 + n = Ultra DMA mode n
        match a.ata_command(select, 0xEF, 0x03, 0x40 | udma)? {
            None => {
                println!("The drive does not answer.");
                return Ok(false);
            }
            Some(status) if status & 0x01 != 0 => {
                println!("The drive refused UDMA{udma}.");
                return Ok(false);
            }
            Some(_) => {}
        }

        // The IS611 side of the transfer runs at the same mode
        let value = a.peek1(UDMA_MODE)?;
        a.poke(UDMA_MODE, &[(value & 0xF8) | udma])?;
    }

    // Device table +0 and +1 bit 6: the adapter reads and writes this drive
    // with DMA commands, the ROM sets them for a drive in a UDMA mode
    for offset in 0..2 {
        let address = DEV_TABLE + 15 * index as u16 + offset;
        let value = a.peek1(address)?;
        a.poke(address, &[if udma.is_some() { value | 0x40 } else { value & 0xBF }])?;
    }
    Ok(true)
}

/// IDENTIFY data for a command that changes a setting, None after telling why
fn identify_for_setting(a: &Adapter) -> Option<Vec<u8>> {
    let data = a.identify();
    if data.is_none() {
        println!("No IDENTIFY answer from the drive.");
    }
    data
}

pub fn set_mode(a: &Adapter, found: &[Drive], drive: Drive, mode: &Mode) -> Result<i32> {
    let Some(data) = identify_for_setting(a) else { return Ok(1) };
    let supported = id::udma_modes(&data);

    match *mode {
        Mode::Udma { mode } => {
            if supported & (1 << mode) == 0 {
                println!("The drive does not support UDMA{mode}.");
                return Ok(1);
            }
            if !set_dma(a, drive.index, Some(mode))? {
                return Ok(1);
            }
        }
        Mode::Pio { mode } => {
            set_pio(a, mode)?;
            set_dma(a, drive.index, None)?;
        }
        Mode::Auto => {
            // What the adapter itself picks: its PIO choice, and the highest
            // UDMA mode if the drive has any
            set_pio(a, None)?;
            if let Some(highest) = id::highest_bit(supported, 7)
                && !set_dma(a, drive.index, Some(highest as u8))?
            {
                return Ok(1);
            }
        }
    }

    println!("Transfer mode set.");
    let data = a.identify();
    let table = a.peek(DEV_TABLE, 30)?;
    line("Current Mode:", current_mode(a, found, drive.index, data.as_deref(), &table)?);
    Ok(0)
}

/// READ/WRITE MULTIPLE with count sectors per block, None for the most the
/// drive supports. The adapter only turns block mode on by itself when the
/// drive comes up with a block size already set
pub fn set_block(a: &Adapter, drive: Drive, count: Option<u8>) -> Result<i32> {
    let Some(data) = identify_for_setting(a) else { return Ok(1) };

    // Word 47: most sectors per block, 0 = no block mode
    let most = (word(&data, 47) & 0xFF) as u8;
    if most == 0 {
        println!("The drive does not support block mode.");
        return Ok(1);
    }
    let count = count.unwrap_or(most);
    if count > most {
        println!("The drive supports up to {most} sectors per block.");
        return Ok(1);
    }

    // C6h: SET MULTIPLE MODE
    let select = a.peek1(DEV_SELECT + drive.index as u16)?;
    match a.ata_command(select, 0xC6, 0, count)? {
        None => {
            println!("The drive does not answer.");
            return Ok(1);
        }
        Some(status) if status & 0x01 != 0 => {
            println!("The drive refused {count} sectors per block.");
            return Ok(1);
        }
        Some(_) => {}
    }

    // Device table +3: sectors per block, +1 bit 7: use READ/WRITE MULTIPLE
    let entry = DEV_TABLE + 15 * drive.index as u16;
    a.poke(entry + 3, &[count])?;
    let flags = a.peek1(entry + 1)?;
    a.poke(entry + 1, &[flags | 0x80])?;

    println!("Block mode set.");
    let data = a.identify();
    let table = a.peek(DEV_TABLE, 30)?;
    line("Block Mode:", id::block_text(data.as_deref(), &table, drive.index));
    Ok(0)
}

/// Highest sector, head and cylinder that read on this drive
fn probe(a: &Adapter) -> Option<(u32, u8, u8)> {
    // Sectors per track: go up until a sector does not read
    let spt = (1..=255u8).take_while(|&s| a.read_chs(0, 0, s)).count() as u8;
    // Heads: same, with sector 1 of each head
    let heads = (0..16u8).take_while(|&h| a.read_chs(0, h, 1)).count() as u8;
    if spt == 0 || heads == 0 {
        return None;
    }

    // Binary search for the last cylinder that still reads: good always
    // reads, bad never does, halve the gap until they meet
    let (mut good, mut bad) = (0u32, 65536u32);
    while bad - good > 1 {
        let middle = (good + bad) / 2;
        if a.read_chs(middle, 0, 1) {
            good = middle;
        } else {
            bad = middle;
        }
    }
    Some((good + 1, heads, spt))
}

/// False after telling why probe and chs can't work on this drive
pub fn is_chs(drive: Drive) -> bool {
    if drive.lba {
        println!("Drive {} uses LBA, cannot set CHS!", drive.name);
    }
    !drive.lba
}

pub fn probe_geometry(a: &Adapter, drive: Drive) -> Result<i32> {
    println!("Probing the {}...", drive.name);
    match probe(a) {
        None => {
            println!("Cannot read Cylinder 0!");
            Ok(1)
        }
        Some((c, h, s)) => confirm_geometry(a, drive, c, h, s),
    }
}

pub fn confirm_geometry(a: &Adapter, drive: Drive, c: u32, h: u8, s: u8) -> Result<i32> {
    // The very last sector must read, or the geometry is too big
    if !a.read_chs(c - 1, h - 1, s) {
        println!("Cannot read last sector with {c}/{h}/{s}! Refusing this setting...");
        return Ok(1);
    }

    let sectors = c * h as u32 * s as u32;
    println!("Geometry {c}/{h}/{s} is {sectors} sectors, {:.1} MB", sectors as f64 * 512.0 / 1e6);
    println!("ONLY DO THIS IF YOU'RE ABSOLUTELY SURE!");
    if !confirm("Type YES to set it: ") {
        return Ok(1);
    }

    // Nothing must be cached for the old geometry, so dismount its volumes first
    let Some(held) = os::release_volumes(&a.d) else { return Ok(1) };

    let last = sectors - 1;
    let mailbox = [0xC5, s, h, (last >> 16) as u8, (last >> 8) as u8, last as u8];
    a.poke(GEOMETRY + 16 * drive.index as u16, &mailbox)?;

    os::reload_disk(&a.d, held);
    println!("Geometry set to {c}/{h}/{s}, {} sectors", a.capacity()?.0);
    Ok(0)
}

/// Show the adapter on this disk. False while it has no drive to show yet,
/// it is tried again then
fn monitor_show(id: &DiskId) -> bool {
    let Ok(a) = Adapter::open(id) else { return false };
    if !a.patch_matches().unwrap_or(false) {
        return false;
    }
    let result = if is_sata(&a).unwrap_or(false) {
        show_sata(&a)
    } else {
        let Ok(found) = drives(&a) else { return false };
        let Ok(Some(drive)) = this_drive(&a, &found) else { return false };
        show(&a, &found, drive)
    };
    if result.is_err() {
        println!("The adapter stopped answering.");
    }
    true
}

#[allow(clippy::clone_on_copy)] // DiskId is a String on Linux
pub fn monitor() -> ! {
    println!("Waiting for IS611 adapters, Ctrl+C stops.");

    // The adapters seen (USB device and serial), and the ones still waiting
    // for their drive, with the time they came online
    let mut known: BTreeMap<DiskId, (String, String)> = BTreeMap::new();
    let mut waiting: BTreeMap<DiskId, Instant> = BTreeMap::new();

    loop {
        let now = os::find_adapters();
        let [_, _, _, hour, minute, second] = os::local_time();
        let stamp = format!("{hour:02}:{minute:02}:{second:02}");

        for (id, usb) in &now {
            if known.get(id) == Some(usb) {
                continue;
            }
            known.insert(id.clone(), usb.clone());
            waiting.insert(id.clone(), Instant::now());
            println!("\n{stamp}  IS611 online: {}, USB serial {}", disk_label(id), usb.1);
        }

        known.retain(|id, _| {
            let there = now.contains_key(id);
            if !there {
                println!("\n{stamp}  IS611 gone: {}", disk_label(id));
                waiting.remove(id);
            }
            there
        });

        waiting.retain(|id, since| {
            if monitor_show(id) {
                return false;
            }
            // Old drives can take a few seconds to show up
            if since.elapsed() > Duration::from_secs(30) {
                println!("No IDE drive found behind {}.", disk_label(id));
                return false;
            }
            true
        });

        sleep(Duration::from_secs(1));
    }
}
