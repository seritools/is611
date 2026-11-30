//! Writing the adapter's SPI flash: settings and patch, or a backup

use std::fs;
use std::path::Path;

use anyhow::{Context, Result, bail};

use crate::adapter::{Adapter, FLASH_SIZE, SECTOR, patch_location};
use crate::os::{self, DiskId, disk_label};
use crate::confirm;

/// Bytes 00h-24h of the vendor inquiry reply, the table at 6043h of the mask
/// ROM; byte 3 also carries runtime flags and is not compared
const ROM_INQUIRY: &[u8; 0x25] = b"\xD1\x06\x11\x00\xB2\x03INQUIS8XP.M.Innostor\x05IS88X\x1A0888";

fn read_file(path: &Path, size: usize) -> Result<Vec<u8>> {
    let data = fs::read(path).with_context(|| format!("cannot read {}", path.display()))?;
    if data.len() != size {
        bail!("{} must be {size} bytes, it has {}", path.display(), data.len());
    }
    Ok(data)
}

/// The flash image for settings and patch: settings at 0, the patch where
/// the settings tell the ROM to load it from, the rest blank
pub fn build_image(settings_path: &Path, patch_path: &Path) -> Result<Vec<u8>> {
    let settings = read_file(settings_path, SECTOR)?;
    let patch = read_file(patch_path, SECTOR)?;

    if settings[..4] != [0x75, 0x1F, 0x11, 0x06] {
        bail!("{} is not for USB ID 1F75:0611", settings_path.display());
    }
    // The ROM ignores the settings without this checksum
    let sum = settings[..0x5F].iter().fold(0x5Au8, |s, &b| s.wrapping_add(b));
    if settings[0x5F] != sum {
        bail!("{}: checksum at 5Fh is {:02X}, should be {sum:02X}", settings_path.display(), settings[0x5F]);
    }
    if settings[0xAD] & 1 == 0 {
        bail!("{}: the patch is not enabled (ADh bit 0)", settings_path.display());
    }
    let at = match patch_location(&settings) {
        Some(at) if (SECTOR..FLASH_SIZE).contains(&at) => at,
        _ => bail!("{}: no valid patch location at ADh/5Bh", settings_path.display()),
    };
    // The settings enable the hook slots the patch footer lists
    if settings[0xAE..0xB0] != patch[0xFFC..0xFFE] {
        bail!("the hook mask in the settings (AEh) does not match the patch footer (FFCh)");
    }
    let sum = patch[0xFFC..].iter().fold(0u8, |s, &b| s.wrapping_add(b));
    if patch[0xFFB] != sum {
        bail!("{}: footer checksum at FFBh is {:02X}, should be {sum:02X}", patch_path.display(), patch[0xFFB]);
    }

    let mut image = vec![0xFF; FLASH_SIZE];
    image[..SECTOR].copy_from_slice(&settings);
    image[at..at + SECTOR].copy_from_slice(&patch);
    Ok(image)
}

/// The IS611 on this disk, after the user confirmed it
fn open_adapter(id: &DiskId) -> Option<Adapter> {
    let a = match Adapter::open(id) {
        Ok(a) => a,
        Err(e) => {
            println!("Cannot open {}! ({e:#})", disk_label(id));
            println!("Run without arguments to list the USB disks.");
            return None;
        }
    };

    let (usb, name) = a.d.describe();
    println!("{}: {name}", disk_label(id));
    if !usb {
        println!("Not a USB disk, aborting...");
        return None;
    }
    if !a.d.on_is611_usb() {
        println!("Not on a USB device with ID 1F75:0611, aborting...");
        return None;
    }

    if !confirm("Is this the IS611 adapter you wish to flash? Type YES: ") {
        return None;
    }

    // Nothing vendor specific is sent before the user has confirmed the disk
    let Ok(reply) = a.vendor_inquiry() else {
        println!("No answer to the vendor inquiry (with a CD/DVD drive the adapter passes it to the drive), aborting...");
        return None;
    };
    let rom = reply.len() >= ROM_INQUIRY.len()
        && (0..ROM_INQUIRY.len()).all(|i| i == 3 || reply[i] == ROM_INQUIRY[i]);
    if !rom {
        println!("The adapter's mask ROM is not the known IS611 one, aborting...");
        return None;
    }
    Some(a)
}

pub fn flash(id: &DiskId, image: Vec<u8>) -> Result<i32> {
    let Some(a) = open_adapter(id) else { return Ok(1) };

    // Always keep a copy of what was on the chip
    let current = a.flash_read_all()?;
    let [year, month, day, hour, minute, second] = os::local_time();
    let backup = format!("is611_backup_{year}{month:02}{day:02}_{hour:02}{minute:02}{second:02}.bin");
    fs::write(&backup, &current).with_context(|| format!("cannot write {backup}"))?;
    let shown = fs::canonicalize(&backup).map_or(backup.clone(), |p| p.display().to_string());
    println!("Flash backup saved to {shown}");

    if current == image {
        println!("The flash already holds this image.");
        return Ok(0);
    }

    println!("Erasing...");
    if !a.flash_erase_all()? {
        println!("ERASE FAILED! DO NOT UNPLUG! RE-RUN WITH --restore {backup}");
        return Ok(1);
    }

    println!("Writing...");
    if !a.flash_write_image(&image)? {
        println!("WRITE/VERIFY FAILED! DO NOT UNPLUG! RE-RUN WITH --restore {backup}");
        return Ok(1);
    }

    println!("Successfully written and verified.");
    println!("Resetting adapter...");
    a.reset();
    Ok(0)
}

pub fn restore_image(path: &Path) -> Result<Vec<u8>> {
    read_file(path, FLASH_SIZE)
}
