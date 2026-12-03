# Fixes

## Firmware

- **Based on the latest patch firmware 09.37.**
- **Updated config defaults**
  - Idle spin-down: Drives spin down after 5 minutes idle.
  - The adapter reports the drive's own name instead of fixed vendor/product strings.

## CHS support

- **Old pre-LBA IDE drives work**, ported from oerg866's 09.23 CHS patch: geometry detection and
  setting (`probe`, `chs`), PIO mode (`mode`), block mode (`block`) and `reset`.
- **No IDE wait with only a SATA drive.** The adapter no longer waits for slow IDE drives at
  power-up when only a SATA drive is connected.

## SATA

- **Slow drives come up.** The adapter waits up to 31 s for the drive at power-up. This fixes drives
  such as HGST HUS726060ALA640 6 TB, that never appeared, as the adapter was resetting too early.
- **ATA pass-through without data no longer hangs the adapter.** For example, the SMART status query
  Linux sends at plug-in left the drive inaccessible. `smartctl -H` now reports the health status.
- **Drive errors no longer slow the link down.** A command the drive rejected, such as an
  unsupported SMART log, dropped the link to 1.5 Gb/s until power-off. Now only interface errors do,
  and a rejected command without data no longer hangs.

## IDE

- **Pass-through IDENTIFY and SMART data reach Linux.** Linux used to drop the data.
- **Pass-through without data**: SMART status, power mode check, standby, SET FEATURES and the Host
  Protected Area, including 48-bit commands. Fixes [this smartmontools
  issue](https://www.smartmontools.org/ticket/1487)
- **Pass-through reads of more than one sector**, for example SMART logs.
- **Commands the drive rejects return an error** instead of hanging the adapter.
- **`hdparm -C`, `-y` and `-N` work** (IDE and SATA). `-N` is right for drives over 128 GB.
- **Slow or dead IDE drives no longer keep the adapter off USB.** It waits up to 35 s for the drive
  at power-up, then starts without IDE.
- **Unreadable sectors no longer look like a hang.** They are reported as a read error at once.
  Linux used to retry until it timed out, and `probe` took minutes.
- **Failed reads and writes no longer hang.** A read or write the drive fails is reported as an
  error at once. With UDMA, Linux used to retry until it timed out; with PIO, the adapter hung until
  it was unplugged.
- **Interface CRC errors report the right transfer length.**

## SATA and IDE

- **Each drive reports its own name.** With a SATA and an IDE drive, the SATA drive showed the IDE
  drive's name. Model and firmware revision now come from the drive.
- **The drive's write cache gets flushed.** Hosts didn't know about the cache and never flushed it,
  so data could still sit in the drive's cache after unmounting.
- **4K sector emulation works for drives over 2 TB** (off by default). A 6 TB drive showed up as 1.6
  TB.

## Known limitations

- **`is611` can't use an optical drive's disk.** With a hard disk on the adapter too, use that disk
  (also for `flash`). With only an optical drive, disconnect it to flash or configure the adapter.
  The stock firmware behaves the same.

## Tools

- **One program, `is611`, for Windows and Linux**, with flashing built in. On Linux a udev rule
  (`70-is611.rules`) lets it run without root. Ported from oerg866's original python scripts.
- **`flash` checks the chip and the files** before it writes, and always saves a backup first.
  `flash --restore` writes a backup back.
- **`reset` works without an IDE hard disk** on the adapter.
- **`standby`** (also `spindown`) spins the drive down, IDE and SATA. `bench` wakes a drive in
  standby first, and reads past any cache on Windows too.
- **Overview of SATA drives too** (`is611 <disk>`): model, firmware, ATA version, link speed, size,
  rotation, NCQ and TRIM. `bench` works with them as well.
- **Each drive is accessible separately** (SATA, IDE master, IDE slave, numbered in that order).
  Without arguments `is611` lists only IS611 disks, each with its place on the adapter.
