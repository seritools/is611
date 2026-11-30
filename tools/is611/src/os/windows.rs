use std::collections::BTreeMap;
use std::ffi::c_void;
use std::mem::{offset_of, size_of, zeroed};
use std::ptr::{null, null_mut};
use std::time::Instant;

use anyhow::{Result, bail};
use windows_sys::Win32::Devices::DeviceAndDriverInstallation::{
    CM_Get_Device_IDW, CM_Get_Parent, CR_SUCCESS, DIGCF_DEVICEINTERFACE, DIGCF_PRESENT, SP_DEVICE_INTERFACE_DATA,
    SP_DEVICE_INTERFACE_DETAIL_DATA_W, SP_DEVINFO_DATA, SetupDiDestroyDeviceInfoList, SetupDiEnumDeviceInterfaces,
    SetupDiGetClassDevsW, SetupDiGetDeviceInterfaceDetailW,
};
use windows_sys::Win32::Foundation::{
    CloseHandle, GENERIC_READ, GENERIC_WRITE, HANDLE, INVALID_HANDLE_VALUE, SYSTEMTIME,
};
use windows_sys::Win32::Storage::FileSystem::{
    CreateFileW, FILE_BEGIN, FILE_SHARE_READ, FILE_SHARE_WRITE, IOCTL_VOLUME_GET_VOLUME_DISK_EXTENTS, OPEN_EXISTING,
    ReadFile, SetFilePointerEx,
};
use windows_sys::Win32::Storage::IscsiDisc::{
    IOCTL_SCSI_GET_ADDRESS, IOCTL_SCSI_PASS_THROUGH, SCSI_ADDRESS, SCSI_PASS_THROUGH,
};
use windows_sys::Win32::System::IO::DeviceIoControl;
use windows_sys::Win32::System::Ioctl::{
    FSCTL_DISMOUNT_VOLUME, FSCTL_LOCK_VOLUME, GUID_DEVINTERFACE_DISK, IOCTL_DISK_UPDATE_PROPERTIES,
    IOCTL_STORAGE_GET_DEVICE_NUMBER, IOCTL_STORAGE_QUERY_PROPERTY, STORAGE_DEVICE_NUMBER,
};
use windows_sys::Win32::System::SystemInformation::GetLocalTime;
use windows_sys::Win32::UI::Shell::IsUserAnAdmin;

use crate::scsi::{AlignedBuf, Data, cdb_hex};

pub type DiskId = u32;

// USB device of the IS611, the parent of its disk
const IS611_USB: &str = "USB\\VID_1F75&PID_0611";
const MAX_DATA: usize = 0x1000;

// Header followed by sense and data buffers, sent in one ioctl
#[repr(C)]
struct SptBuf {
    spt: SCSI_PASS_THROUGH,
    pad: u32,
    sense: [u8; 32],
    data: [u8; MAX_DATA],
}

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(Some(0)).collect()
}

fn open(path: &str, access: u32) -> std::io::Result<HANDLE> {
    let path = wide(path);
    // SAFETY: path is NUL terminated
    let h = unsafe {
        CreateFileW(path.as_ptr(), access, FILE_SHARE_READ | FILE_SHARE_WRITE, null(), OPEN_EXISTING, 0, null_mut())
    };
    if h == INVALID_HANDLE_VALUE || h.is_null() {
        return Err(std::io::Error::last_os_error());
    }
    Ok(h)
}

/// DeviceIoControl with plain buffers, true on success
fn ioctl(h: HANDLE, code: u32, input: &[u8], output: &mut [u8]) -> bool {
    let mut ret = 0u32;
    // SAFETY: the buffers are valid for the lengths given
    unsafe {
        DeviceIoControl(
            h,
            code,
            if input.is_empty() { null() } else { input.as_ptr().cast() },
            input.len() as u32,
            if output.is_empty() { null_mut() } else { output.as_mut_ptr().cast() },
            output.len() as u32,
            &mut ret,
            null_mut(),
        ) != 0
    }
}

fn u32_at(b: &[u8], at: usize) -> u32 {
    u32::from_le_bytes(b[at..at + 4].try_into().unwrap())
}

pub struct Disk {
    pub n: DiskId,
    h: HANDLE,
}

impl Drop for Disk {
    fn drop(&mut self) {
        // SAFETY: h came from CreateFileW
        unsafe { CloseHandle(self.h) };
    }
}

impl Disk {
    pub fn open(n: &DiskId) -> Result<Disk> {
        Self::open_access(*n, GENERIC_READ | GENERIC_WRITE)
    }

    fn open_access(n: DiskId, access: u32) -> Result<Disk> {
        let h = open(&format!("\\\\.\\PhysicalDrive{n}"), access)?;
        Ok(Disk { n, h })
    }

    /// (on USB, vendor product revision) from IOCTL_STORAGE_QUERY_PROPERTY
    pub fn describe(&self) -> (bool, String) {
        let query = [0u8; 12]; // StorageDeviceProperty, PropertyStandardQuery
        let mut r = vec![0u8; 1024];
        if !ioctl(self.h, IOCTL_STORAGE_QUERY_PROPERTY, &query, &mut r) {
            return (false, String::new());
        }

        // Offsets of the vendor, product and revision strings
        let mut parts = Vec::new();
        for i in 0..3 {
            let off = u32_at(&r, 12 + 4 * i) as usize;
            if off == 0 || off >= r.len() {
                continue;
            }
            let end = r[off..].iter().position(|&b| b == 0).map_or(r.len(), |p| off + p);
            let text = String::from_utf8_lossy(&r[off..end]).trim().to_string();
            if !text.is_empty() {
                parts.push(text);
            }
        }

        // Byte 28 = bus type, 7 = USB
        (r[28] == 7, parts.join(" "))
    }

    /// True if the disk's USB device is 1F75:0611
    pub fn on_is611_usb(&self) -> bool {
        find_adapters().contains_key(&self.n)
    }

    pub fn cmd(&self, cdb: &[u8], data: Data, timeout_s: u32) -> Result<Vec<u8>> {
        let len = match data {
            Data::None => 0,
            Data::In(n) => n,
            Data::Out(d) => d.len(),
        };
        if len > MAX_DATA {
            bail!("transfer of {len} bytes is too long");
        }

        // SAFETY: plain data, all zero is valid
        let mut b: Box<SptBuf> = Box::new(unsafe { zeroed() });
        let s = &mut b.spt;
        s.Length = size_of::<SCSI_PASS_THROUGH>() as u16;
        s.CdbLength = cdb.len() as u8;
        s.SenseInfoLength = 32;
        s.TimeOutValue = timeout_s;
        s.SenseInfoOffset = offset_of!(SptBuf, sense) as u32;
        s.DataBufferOffset = offset_of!(SptBuf, data);
        s.Cdb[..cdb.len()].copy_from_slice(cdb);

        // DataIn: 0 = to the device, 1 = from the device, 2 = no data
        match data {
            Data::Out(d) => {
                s.DataIn = 0;
                s.DataTransferLength = d.len() as u32;
                b.data[..d.len()].copy_from_slice(d);
            }
            Data::In(n) => {
                s.DataIn = 1;
                s.DataTransferLength = n as u32;
            }
            Data::None => s.DataIn = 2,
        }
        let size = (offset_of!(SptBuf, data) + len) as u32;
        let p: *mut c_void = (&mut *b as *mut SptBuf).cast();
        let mut ret = 0u32;
        // SAFETY: p points at an SptBuf of at least size bytes
        let ok = unsafe { DeviceIoControl(self.h, IOCTL_SCSI_PASS_THROUGH, p, size, p, size, &mut ret, null_mut()) };
        if ok == 0 {
            return Err(std::io::Error::last_os_error().into());
        }
        if b.spt.ScsiStatus != 0 {
            bail!("command {} failed, status {:02X}", cdb_hex(cdb), b.spt.ScsiStatus);
        }

        match data {
            Data::In(_) => Ok(b.data[..b.spt.DataTransferLength as usize].to_vec()),
            _ => Ok(Vec::new()),
        }
    }

    /// LUN of this disk; the adapter gives the master LUN 0 and the slave LUN 1
    pub fn lun(&self) -> u8 {
        let mut out = [0u8; size_of::<SCSI_ADDRESS>()];
        if !ioctl(self.h, IOCTL_SCSI_GET_ADDRESS, &[], &mut out) {
            return 0;
        }
        out[offset_of!(SCSI_ADDRESS, Lun)]
    }

    /// Sequential 64 KB reads from the start of the disk for a few seconds
    pub fn read_speed(&self, seconds: f64) -> Option<f64> {
        let mut buf = AlignedBuf::new(65536);
        // SAFETY: plain calls on our handle and buffer
        unsafe {
            SetFilePointerEx(self.h, 0, null_mut(), FILE_BEGIN);
            let mut total = 0usize;
            let start = Instant::now();
            while start.elapsed().as_secs_f64() < seconds {
                let mut got = 0u32;
                let b = buf.as_mut();
                if ReadFile(self.h, b.as_mut_ptr(), b.len() as u32, &mut got, null_mut()) == 0 || got == 0 {
                    return None;
                }
                total += got as usize;
            }
            Some(total as f64 / 1e6 / start.elapsed().as_secs_f64())
        }
    }
}

pub fn list_disks() {
    println!("USB disks:");
    for n in 0..32 {
        let Ok(d) = Disk::open_access(n, 0) else { continue };
        let (usb, name) = d.describe();
        if usb {
            println!("  {n}  {name}");
        }
    }
    println!("Run: is611 <disk>");
}

pub fn parse_disk(text: &str) -> Option<DiskId> {
    if !text.is_empty() && text.bytes().all(|b| b.is_ascii_digit()) { text.parse().ok() } else { None }
}

pub fn disk_label(id: &DiskId) -> String {
    format!("PhysicalDrive{id}")
}

pub const DISK_HELP: &str = "<DISK> is the PhysicalDrive number of the adapter";

pub fn have_rights() -> bool {
    // SAFETY: no arguments
    if unsafe { IsUserAnAdmin() } == 0 {
        println!("This tool needs administrator rights.");
        return false;
    }
    true
}

/// PhysicalDrive number of a disk interface path
fn disk_number(path: &[u16]) -> Option<u32> {
    let path = String::from_utf16_lossy(path);
    let h = open(&path, 0).ok()?;
    let mut out = [0u8; size_of::<STORAGE_DEVICE_NUMBER>()];
    let ok = ioctl(h, IOCTL_STORAGE_GET_DEVICE_NUMBER, &[], &mut out);
    // SAFETY: h came from CreateFileW
    unsafe { CloseHandle(h) };
    ok.then(|| u32_at(&out, offset_of!(STORAGE_DEVICE_NUMBER, DeviceNumber)))
}

/// Device instance ID of the parent of a device, "" if there is none
fn parent_id(devinst: u32) -> String {
    let mut parent = 0u32;
    let mut text = [0u16; 256];
    // SAFETY: the out pointers are valid for the sizes given
    unsafe {
        if CM_Get_Parent(&mut parent, devinst, 0) != CR_SUCCESS {
            return String::new();
        }
        if CM_Get_Device_IDW(parent, text.as_mut_ptr(), text.len() as u32, 0) != CR_SUCCESS {
            return String::new();
        }
    }
    let end = text.iter().position(|&c| c == 0).unwrap_or(text.len());
    String::from_utf16_lossy(&text[..end])
}

/// {PhysicalDrive number: (USB instance ID, serial)} of the disks whose USB
/// parent is an IS611; nothing is sent to any disk for this
pub fn find_adapters() -> BTreeMap<DiskId, (String, String)> {
    let mut found = BTreeMap::new();
    // SAFETY: SetupAPI calls with buffers sized as it asks for
    unsafe {
        let devices =
            SetupDiGetClassDevsW(&GUID_DEVINTERFACE_DISK, null(), null_mut(), DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
        if devices == INVALID_HANDLE_VALUE as isize {
            return found;
        }

        let mut index = 0;
        loop {
            let mut interface: SP_DEVICE_INTERFACE_DATA = zeroed();
            interface.cbSize = size_of::<SP_DEVICE_INTERFACE_DATA>() as u32;
            if SetupDiEnumDeviceInterfaces(devices, null(), &GUID_DEVINTERFACE_DISK, index, &mut interface) == 0 {
                break;
            }
            index += 1;

            // First call for the size of the detail data, then the real one
            let mut size = 0u32;
            SetupDiGetDeviceInterfaceDetailW(devices, &interface, null_mut(), 0, &mut size, null_mut());
            let mut detail = vec![0u32; (size as usize).div_ceil(4).max(2)];
            let detail_ptr = detail.as_mut_ptr().cast::<SP_DEVICE_INTERFACE_DETAIL_DATA_W>();
            (*detail_ptr).cbSize = size_of::<SP_DEVICE_INTERFACE_DETAIL_DATA_W>() as u32;

            let mut info: SP_DEVINFO_DATA = zeroed();
            info.cbSize = size_of::<SP_DEVINFO_DATA>() as u32;
            if SetupDiGetDeviceInterfaceDetailW(devices, &interface, detail_ptr, size, null_mut(), &mut info) == 0 {
                continue;
            }

            let usb = parent_id(info.DevInst);
            if !usb.to_uppercase().starts_with(IS611_USB) {
                continue;
            }

            // The device path follows the 4 byte size field
            let words = std::slice::from_raw_parts(detail.as_ptr().cast::<u16>().add(2), (size as usize - 4) / 2);
            let end = words.iter().position(|&c| c == 0).unwrap_or(words.len());
            if let Some(number) = disk_number(&words[..end]) {
                let serial = usb.rsplit('\\').next().unwrap_or("").to_string();
                found.insert(number, (usb, serial));
            }
        }

        SetupDiDestroyDeviceInfoList(devices);
    }
    found
}

pub struct Held(Vec<HANDLE>);

/// Lock and dismount the volumes on this disk until reload_disk
pub fn release_volumes(d: &Disk) -> Option<Held> {
    let mut held = Vec::new();
    for letter in 'C'..='Z' {
        let Ok(h) = open(&format!("\\\\.\\{letter}:"), GENERIC_READ | GENERIC_WRITE) else { continue };
        let mut out = [0u8; 64];
        // Disk number of the volume's first extent
        if !ioctl(h, IOCTL_VOLUME_GET_VOLUME_DISK_EXTENTS, &[], &mut out) || u32_at(&out, 8) != d.n {
            // SAFETY: h came from CreateFileW
            unsafe { CloseHandle(h) };
            continue;
        }
        ioctl(h, FSCTL_LOCK_VOLUME, &[], &mut []);
        ioctl(h, FSCTL_DISMOUNT_VOLUME, &[], &mut []);
        println!("Dismounted {letter}:");
        held.push(h);
    }
    Some(Held(held))
}

/// Windows reads the new size and partition table again
pub fn reload_disk(d: &Disk, held: Held) {
    for h in held.0 {
        // SAFETY: h came from CreateFileW
        unsafe { CloseHandle(h) };
    }
    ioctl(d.h, IOCTL_DISK_UPDATE_PROPERTIES, &[], &mut []);
}

/// Local time: year, month, day, hour, minute, second
pub fn local_time() -> [u32; 6] {
    // SAFETY: GetLocalTime only writes the struct
    let t: SYSTEMTIME = unsafe {
        let mut t = zeroed();
        GetLocalTime(&mut t);
        t
    };
    [t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond].map(u32::from)
}
