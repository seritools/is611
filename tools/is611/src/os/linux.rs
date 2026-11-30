use std::collections::BTreeMap;
use std::ffi::c_void;
use std::fs::{self, File, OpenOptions};
use std::io::Read;
use std::os::fd::AsRawFd;
use std::os::unix::fs::{FileTypeExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::Instant;

use anyhow::{Context, Result, bail};

use crate::scsi::{AlignedBuf, Data, cdb_hex};

pub type DiskId = String;

const SG_IO: libc::Ioctl = 0x2285;
const SG_DXFER_NONE: i32 = -1;
const SG_DXFER_TO_DEV: i32 = -2;
const SG_DXFER_FROM_DEV: i32 = -3;
const DRIVER_SENSE: u16 = 0x08;
const BLKRRPART: libc::Ioctl = 0x125F;
const BLKFLSBUF: libc::Ioctl = 0x1261;

#[repr(C)]
struct SgIoHdr {
    interface_id: i32,
    dxfer_direction: i32,
    cmd_len: u8,
    mx_sb_len: u8,
    iovec_count: u16,
    dxfer_len: u32,
    dxferp: *mut c_void,
    cmdp: *const u8,
    sbp: *mut u8,
    timeout: u32,
    flags: u32,
    pack_id: i32,
    usr_ptr: *mut c_void,
    status: u8,
    masked_status: u8,
    msg_status: u8,
    sb_len_wr: u8,
    host_status: u16,
    driver_status: u16,
    resid: i32,
    duration: u32,
    info: u32,
}

fn sysfs_text(dir: &Path, name: &str) -> String {
    fs::read_to_string(dir.join(name)).map(|s| s.trim().to_string()).unwrap_or_default()
}

fn basename(path: &str) -> String {
    Path::new(path).file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default()
}

/// sysfs directory of the USB device the block device is on
fn usb_device(name: &str) -> Option<PathBuf> {
    let mut path = fs::canonicalize(format!("/sys/block/{name}/device")).ok()?;
    loop {
        if path.join("idVendor").exists() {
            return Some(path);
        }
        if !path.pop() || path.as_os_str() == "/" {
            return None;
        }
    }
}

fn is611_usb(usb: &Path) -> bool {
    sysfs_text(usb, "idVendor") == "1f75" && sysfs_text(usb, "idProduct") == "0611"
}

fn disk_name(name: &str) -> String {
    let device = PathBuf::from(format!("/sys/block/{name}/device"));
    ["vendor", "model", "rev"]
        .iter()
        .map(|f| sysfs_text(&device, f))
        .filter(|p| !p.is_empty())
        .collect::<Vec<_>>()
        .join(" ")
}

fn block_names() -> Vec<String> {
    let mut names: Vec<String> = fs::read_dir("/sys/block")
        .map(|d| d.filter_map(|e| e.ok()).map(|e| e.file_name().to_string_lossy().into_owned()).collect())
        .unwrap_or_default();
    names.sort();
    names
}

pub struct Disk {
    pub path: String,
    name: String,
    sg: File,
}

impl Disk {
    pub fn open(path: &DiskId) -> Result<Disk> {
        // Commands go through the SCSI generic node: opened read-write it
        // passes vendor commands without root, the block node does not
        let name = basename(path);
        let sg = fs::read_dir(format!("/sys/block/{name}/device/scsi_generic"))
            .ok()
            .and_then(|mut d| d.next())
            .and_then(|e| e.ok())
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .with_context(|| format!("no SCSI generic device for {path}, is the sg module loaded?"))?;
        let sg_path = format!("/dev/{sg}");
        let sg = OpenOptions::new().read(true).write(true).open(&sg_path).with_context(|| sg_path.clone())?;
        Ok(Disk { path: path.clone(), name, sg })
    }

    pub fn describe(&self) -> (bool, String) {
        (usb_device(&self.name).is_some(), disk_name(&self.name))
    }

    /// True if the disk's USB device is 1F75:0611
    pub fn on_is611_usb(&self) -> bool {
        usb_device(&self.name).is_some_and(|u| is611_usb(&u))
    }

    pub fn cmd(&self, cdb: &[u8], data: Data, timeout_s: u32) -> Result<Vec<u8>> {
        let mut sense = [0u8; 32];
        let (direction, len) = match data {
            Data::None => (SG_DXFER_NONE, 0),
            Data::In(n) => (SG_DXFER_FROM_DEV, n),
            Data::Out(b) => (SG_DXFER_TO_DEV, b.len()),
        };
        let mut buf = vec![0u8; len];
        if let Data::Out(b) = data {
            buf.copy_from_slice(b);
        }

        let mut h = SgIoHdr {
            interface_id: b'S' as i32,
            dxfer_direction: direction,
            cmd_len: cdb.len() as u8,
            mx_sb_len: sense.len() as u8,
            iovec_count: 0,
            dxfer_len: len as u32,
            dxferp: if len > 0 { buf.as_mut_ptr().cast() } else { std::ptr::null_mut() },
            cmdp: cdb.as_ptr(),
            sbp: sense.as_mut_ptr(),
            timeout: timeout_s * 1000,
            flags: 0,
            pack_id: 0,
            usr_ptr: std::ptr::null_mut(),
            status: 0,
            masked_status: 0,
            msg_status: 0,
            sb_len_wr: 0,
            host_status: 0,
            driver_status: 0,
            resid: 0,
            duration: 0,
            info: 0,
        };

        // SAFETY: h points at live buffers of the lengths it gives
        if unsafe { libc::ioctl(self.sg.as_raw_fd(), SG_IO, &mut h as *mut SgIoHdr) } < 0 {
            return Err(std::io::Error::last_os_error()).context(format!("command {} failed", cdb_hex(cdb)));
        }
        if h.status != 0 {
            bail!("command {} failed, status {:02X}", cdb_hex(cdb), h.status);
        }
        if h.host_status != 0 || h.driver_status & !DRIVER_SENSE != 0 {
            bail!(
                "command {} failed, host status {:02X}, driver status {:02X}",
                cdb_hex(cdb),
                h.host_status,
                h.driver_status
            );
        }

        match data {
            Data::In(n) => {
                buf.truncate(n - (h.resid.max(0) as usize).min(n));
                Ok(buf)
            }
            _ => Ok(Vec::new()),
        }
    }

    /// LUN of this disk; the adapter gives the master LUN 0 and the slave LUN 1
    pub fn lun(&self) -> u8 {
        // The SCSI device in sysfs is named host:channel:target:lun
        fs::canonicalize(format!("/sys/block/{}/device", self.name))
            .ok()
            .and_then(|p| p.file_name()?.to_str()?.split(':').nth(3)?.parse().ok())
            .unwrap_or(0)
    }

    pub fn read_speed(&self, seconds: f64) -> Option<f64> {
        // O_DIRECT, so a second run does not measure the page cache
        let mut file = OpenOptions::new().read(true).custom_flags(libc::O_DIRECT).open(&self.path).ok()?;
        let mut buf = AlignedBuf::new(65536);
        let mut total = 0usize;
        let start = Instant::now();
        while start.elapsed().as_secs_f64() < seconds {
            let got = file.read(buf.as_mut()).ok()?;
            if got == 0 {
                return None;
            }
            total += got;
        }
        Some(total as f64 / 1e6 / start.elapsed().as_secs_f64())
    }
}

pub fn list_disks() {
    println!("USB disks:");
    for name in block_names() {
        if usb_device(&name).is_some() {
            println!("  /dev/{name}  {}", disk_name(&name));
        }
    }
    println!("Run: is611 /dev/sdX");
}

/// Path of the whole disk, or None
pub fn parse_disk(text: &str) -> Option<DiskId> {
    if !fs::metadata(text).ok()?.file_type().is_block_device() {
        return None;
    }
    let path = fs::canonicalize(text).ok()?;
    let path = path.to_str()?.to_string();
    if !Path::new(&format!("/sys/block/{}", basename(&path))).exists() {
        return None;
    }
    Some(path)
}

pub fn disk_label(id: &DiskId) -> String {
    id.clone()
}

pub const DISK_HELP: &str = "<DISK> is the adapter's disk, for example /dev/sdb";

pub fn have_rights() -> bool {
    // Missing permissions show up when the device is opened
    true
}

/// {disk: (USB device ID, serial)} of the disks on an IS611; nothing is sent
/// to any disk for this
pub fn find_adapters() -> BTreeMap<DiskId, (String, String)> {
    let mut found = BTreeMap::new();
    for name in block_names() {
        let Some(usb) = usb_device(&name).filter(|u| is611_usb(u)) else { continue };
        // devnum changes with every replug
        let device = format!("{}:{}", usb.display(), sysfs_text(&usb, "devnum"));
        found.insert(format!("/dev/{name}"), (device, sysfs_text(&usb, "serial")));
    }
    found
}

pub struct Held;

/// Unmount every partition of this disk, None if one stays mounted
pub fn release_volumes(d: &Disk) -> Option<Held> {
    let mut ours = vec![d.name.clone()];
    if let Ok(entries) = fs::read_dir(format!("/sys/block/{}", d.name)) {
        for e in entries.flatten() {
            let entry = e.file_name().to_string_lossy().into_owned();
            if entry.starts_with(&d.name) {
                ours.push(entry);
            }
        }
    }

    let mounts = fs::read_to_string("/proc/self/mounts").unwrap_or_default();
    for line in mounts.lines() {
        let Some(device) = line.split_whitespace().next() else { continue };
        if !device.starts_with("/dev/") {
            continue;
        }
        let real = fs::canonicalize(device).map(|p| p.to_string_lossy().into_owned()).unwrap_or_default();
        if !ours.contains(&basename(&real)) {
            continue;
        }
        if !Command::new("umount").arg(device).status().is_ok_and(|s| s.success()) {
            println!("Cannot unmount {device}, aborting...");
            return None;
        }
        println!("Unmounted {device}");
    }
    Some(Held)
}

/// Linux reads the new size and partition table again
pub fn reload_disk(d: &Disk, _held: Held) {
    let result = (|| -> std::io::Result<()> {
        fs::write(format!("/sys/block/{}/device/rescan", d.name), "1")?;
        let f = OpenOptions::new().read(true).custom_flags(libc::O_NONBLOCK).open(&d.path)?;
        for request in [BLKFLSBUF, BLKRRPART] {
            // SAFETY: both ioctls take no argument
            if unsafe { libc::ioctl(f.as_raw_fd(), request, 0) } < 0 {
                return Err(std::io::Error::last_os_error());
            }
        }
        Ok(())
    })();
    if let Err(e) = result {
        println!("Linux did not re-read the disk ({e}), that needs root.");
    }
}

/// Local time: year, month, day, hour, minute, second
pub fn local_time() -> [u32; 6] {
    // SAFETY: localtime_r only writes the tm it is given
    unsafe {
        let now = libc::time(std::ptr::null_mut());
        let mut tm: libc::tm = std::mem::zeroed();
        libc::localtime_r(&now, &mut tm);
        [
            (tm.tm_year + 1900) as u32,
            (tm.tm_mon + 1) as u32,
            tm.tm_mday as u32,
            tm.tm_hour as u32,
            tm.tm_min as u32,
            tm.tm_sec as u32,
        ]
    }
}
