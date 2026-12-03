use std::thread::sleep;
use std::time::{Duration, Instant};

use anyhow::Result;

use crate::os::{Disk, DiskId};
use crate::scsi::Data;

pub const SECTOR: usize = 0x1000;
pub const FLASH_SIZE: usize = 0x10000;

pub const DEV_TABLE: u16 = 0x1707; // drive table, 15 bytes per drive, flags first
pub const DEV_SELECT: u16 = 0x1725; // drive select value per drive, bit 6 = LBA
pub const GEOMETRY: u16 = 0x1760; // patch mailbox (+ 0x10 for the slave)
pub const PIO_REQUEST: u16 = 0x1780; // patch mailbox for the PIO mode
pub const LUN_TYPE: u16 = 0x1766; // device type of the last command's LUN: 1 SATA, 2/3 IDE master/slave
pub const IDE_CONTROL: u16 = 0x8000; // bit 4 = wait for IORDY
const IDE_REGISTERS: u16 = 0x8001; // task file: features/error .. command/status at 0x8007
const IDE_WRITE: u16 = 0x800A; // bit n: send register 0x8000 + n to the drive
const IDE_READ: u16 = 0x800B; // bit n: fetch register 0x8000 + n from the drive
pub const UDMA_MODE: u16 = 0x8020; // Ultra DMA mode of the IS611 in bits 0..2
pub const SSTATUS: u16 = 0x0728; // SATA SStatus: DET in bits 3..0, SPD in 7..4

/// Revision string at settings 33h of the firmware from this package
const REVISION: &[u8] = b"SER1";
const REVISION_AT: usize = 0x33;

/// FC 01 vendor command: <sub> <b3> <arg be32> 0 0 0 0 'IS8X'
pub fn vcdb(sub: u8, b3: u8, arg: u32) -> [u8; 16] {
    let mut cdb = [0u8; 16];
    cdb[0] = 0xFC;
    cdb[1] = 0x01;
    cdb[2] = sub;
    cdb[3] = b3; // 0 = read, 1 = write
    cdb[4..8].copy_from_slice(&arg.to_be_bytes());
    cdb[12..16].copy_from_slice(b"IS8X");
    cdb
}

/// Flash offset the ROM loads the patch from, by settings ADh bits 1-2
pub fn patch_location(settings: &[u8]) -> Option<usize> {
    match (settings[0xAD] >> 1) & 3 {
        0 => Some(0x2000),
        1 => Some(0x1000),
        2 => Some(settings[0x5B] as usize * SECTOR),
        _ => None,
    }
}

pub struct Adapter {
    pub d: Disk,
}

impl Adapter {
    pub fn open(id: &DiskId) -> Result<Adapter> {
        Ok(Adapter { d: Disk::open(id)? })
    }

    /// Reply to the vendor inquiry: a table from the mask ROM
    pub fn vendor_inquiry(&self) -> Result<Vec<u8>> {
        let mut cdb = [0u8; 16];
        cdb[0] = 0xFC;
        cdb[12..16].copy_from_slice(b"INQU");
        self.d.cmd(&cdb, Data::In(512), 3)
    }

    pub fn is_is611(&self) -> bool {
        self.vendor_inquiry().is_ok_and(|r| r.windows(4).any(|w| w == b"IS8X"))
    }

    pub fn peek(&self, addr: u16, n: usize) -> Result<Vec<u8>> {
        self.d.cmd(&vcdb(0x01, 0, addr as u32), Data::In(n), 3)
    }

    pub fn peek1(&self, addr: u16) -> Result<u8> {
        Ok(self.peek(addr, 1)?[0])
    }

    pub fn poke(&self, addr: u16, data: &[u8]) -> Result<()> {
        self.d.cmd(&vcdb(0x01, 1, addr as u32), Data::Out(data), 3).map(drop)
    }

    /// Sectors and sector size the host sees
    pub fn capacity(&self) -> Result<(u64, u32)> {
        let mut cdb = [0u8; 10];
        cdb[0] = 0x25; // READ CAPACITY(10)
        let r = self.d.cmd(&cdb, Data::In(8), 10)?;
        // Last sector number, then the sector size
        let last = u32::from_be_bytes(r[..4].try_into()?);
        let size = u32::from_be_bytes(r[4..8].try_into()?);
        if last != u32::MAX {
            return Ok((last as u64 + 1, size));
        }

        // Over 2 TB: READ CAPACITY(16)
        let mut cdb = [0u8; 16];
        cdb[0] = 0x9E;
        cdb[1] = 0x10;
        cdb[13] = 32;
        let r = self.d.cmd(&cdb, Data::In(32), 10)?;
        Ok((u64::from_be_bytes(r[..8].try_into()?) + 1, u32::from_be_bytes(r[8..12].try_into()?)))
    }

    pub fn name(&self) -> Result<String> {
        let mut cdb = [0u8; 6];
        cdb[0] = 0x12; // INQUIRY
        cdb[4] = 36;
        let r = self.d.cmd(&cdb, Data::In(36), 10)?;
        // The IS611 splits the drive's model name over the 8 byte vendor and
        // 16 byte product fields, so join them without a space
        Ok(String::from_utf8_lossy(&r[8..32]).trim().to_string())
    }

    /// True if the adapter runs the patch from this package. Older versions
    /// pass ATA commands on wrongly, that can hang the adapter
    pub fn patch_matches(&self) -> Result<bool> {
        let settings = self.flash_read(0, 0x200)?;
        Ok(settings[REVISION_AT..REVISION_AT + REVISION.len()] == *REVISION)
    }

    /// IDENTIFY DEVICE through ATA PASS-THROUGH(12), 512 bytes
    pub fn identify(&self) -> Option<Vec<u8>> {
        let mut cdb = [0u8; 12];
        cdb[0] = 0xA1;
        cdb[1] = 4 << 1; // protocol 4: PIO data in
        cdb[2] = 0x0E; // from the drive, length in the count field, in sectors
        cdb[4] = 1;
        cdb[8] = 0xA0; // device, the patch sets the drive bit
        cdb[9] = 0xEC;
        self.d.cmd(&cdb, Data::In(512), 5).ok()
    }

    /// An ATA command without data through ATA PASS-THROUGH(12), true if the
    /// drive took it
    pub fn ata_nondata(&self, command: u8) -> bool {
        let mut cdb = [0u8; 12];
        cdb[0] = 0xA1;
        cdb[1] = 3 << 1; // protocol 3: no data
        cdb[8] = 0xA0;
        cdb[9] = command;
        self.d.cmd(&cdb, Data::None, 40).is_ok()
    }

    /// With CDB byte 6 set the patch passes head, cylinder and sector in
    /// bytes 2..5 to the drive as they are, instead of an LBA
    pub fn read_chs(&self, c: u32, h: u8, s: u8) -> bool {
        let mut cdb = [0u8; 10];
        cdb[0] = 0x28; // READ(10)
        cdb[2] = h;
        cdb[3] = (c >> 8) as u8;
        cdb[4] = c as u8;
        cdb[5] = s;
        cdb[6] = s; // not 0: already CHS
        cdb[8] = 1;
        self.d.cmd(&cdb, Data::In(512), 10).is_ok()
    }

    /// Drive status once it is not busy any more, None after 3 seconds
    fn wait_ready(&self) -> Result<Option<u8>> {
        let start = Instant::now();
        while start.elapsed() < Duration::from_secs(3) {
            self.poke(IDE_READ, &[0x80])?;
            let status = self.peek1(IDE_REGISTERS + 6)?;
            if status & 0x80 == 0 {
                return Ok(Some(status));
            }
            sleep(Duration::from_millis(10));
        }
        Ok(None)
    }

    /// A command without data straight through the IDE registers, the patch
    /// passes none of them on. Returns the drive's status
    pub fn ata_command(&self, select: u8, command: u8, feature: u8, count: u8) -> Result<Option<u8>> {
        let registers = [feature, count, 0, 0, 0, select, command];

        // Select the drive first and let it settle
        self.poke(IDE_REGISTERS + 5, &[select])?;
        self.poke(IDE_WRITE, &[0x40])?;
        sleep(Duration::from_millis(50));
        if self.wait_ready()?.is_none() {
            return Ok(None);
        }

        self.poke(IDE_REGISTERS, &registers)?;
        self.poke(IDE_WRITE, &[0x02 | 0x04 | 0x40 | 0x80])?; // features, count, device, command
        self.wait_ready()
    }

    pub fn flash_read(&self, addr: u32, n: usize) -> Result<Vec<u8>> {
        // Sub command 02 with 0 reads the SPI flash, with 1 writes it
        self.d.cmd(&vcdb(0x02, 0, addr), Data::In(n), 10)
    }

    pub fn flash_read_all(&self) -> Result<Vec<u8>> {
        let mut image = Vec::with_capacity(FLASH_SIZE);
        for addr in (0..FLASH_SIZE).step_by(SECTOR) {
            image.extend(self.flash_read(addr as u32, SECTOR)?);
        }
        Ok(image)
    }

    pub fn flash_erase_all(&self) -> Result<bool> {
        self.d.cmd(&vcdb(0x16, 1, 0), Data::None, 5)?; // the erase is ignored without this
        self.d.cmd(&vcdb(0x03, 0xFF, 0), Data::None, 10)?;

        // The chip reports no usable erase status, so wait until it reads blank
        for _ in 0..20 {
            sleep(Duration::from_secs(1));
            if self.flash_read_all()?.iter().all(|&b| b == 0xFF) {
                return Ok(true);
            }
        }
        Ok(false)
    }

    /// Program, read back, try up to three times
    fn flash_write_sector(&self, addr: u32, chunk: &[u8]) -> Result<bool> {
        for _ in 0..3 {
            self.d.cmd(&vcdb(0x02, 1, addr), Data::Out(chunk), 10)?;
            sleep(Duration::from_millis(100));
            if self.flash_read(addr, SECTOR)? == chunk {
                return Ok(true);
            }
        }
        Ok(false)
    }

    pub fn flash_write_image(&self, image: &[u8]) -> Result<bool> {
        for addr in (0..FLASH_SIZE).step_by(SECTOR) {
            let chunk = &image[addr..addr + SECTOR];
            // Blank sectors stay as the erase left them
            if chunk.iter().all(|&b| b == 0xFF) {
                continue;
            }
            if !self.flash_write_sector(addr as u32, chunk)? {
                return Ok(false);
            }
            println!("  wrote {addr:05X}");
        }
        Ok(self.flash_read_all()? == image)
    }

    pub fn reset(&self) {
        // The adapter drops off the bus here, so a failed status is expected
        let _ = self.d.cmd(&vcdb(0x0D, 0, 0x100), Data::None, 4);
    }
}
