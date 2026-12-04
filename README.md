# IS611 fixed firmware: CHS support, lots of bug fixes

Enables Innostor IS611-based USB to IDE/SATA adapters to work with old pre-LBA IDE hard disks, and a
giant number of [bug fixes and behavior improvements](FIXES.md) for the adapter.

Works with adapters with USB ID `1F75:0611`. The installer checks the chip's mask ROM before it
writes anything.

**Read [DISCLAIMER.txt](DISCLAIMER.txt) first.**

Everything goes through one program, `is611` (`is611.exe` on Windows).

Originally based on oerg866's IS611 CHS patch for firmware 0923.

## Addressing the slop in the room

This is fully vibecoded by Claude. Again, read the disclaimer. I tested with ~15 IDE drives ranging
from 85 MB to 250 GB, a handful of SATA drives, and a handful of optical drives.

## Linux

Everything below works the same on Linux, with these differences:

- `<disk>` is the adapter's disk instead of a number, for example `/dev/sdb`. Running `is611`
  without arguments lists the IS611 disks.
- Run it as root (`sudo is611 ...`), or install the udev rule [70-is611.rules](70-is611.rules) (see
  the instructions inside) to run it as your user.
- The commands go through the SCSI generic device (`/dev/sgN`), so the `sg` kernel module must be
  loaded (most distributions do this automatically).
- Setting a geometry (`probe`, `chs`) needs root even with the udev rule: the drive's mounted
  partitions are unmounted first, and Linux has to re-read the disk's size and partition table
  afterwards.

## How to install

1. Disconnect the drive from the adapter, or connect a hard disk. With a CD/DVD drive on it the
   adapter can't be flashed.
2. Plug the adapter in.
3. Open a command prompt as administrator in this folder.
4. List the IS611 disks and find the adapter's number:

   ```plain
   is611
   ```

5. Flash the firmware:

   ```plain
   is611 <number> flash settings_0937.bin patch_0937.bin
   ```

   The adapter's flash is backed up first. Keep the backup.
6. Unplug the adapter, connect the drive, plug it back in.

**When you download a new version of this package, always update the firmware by running the
installer again.**

To go back to the original firmware:

```plain
is611 <number> flash --restore <backup file>
```

## Drive commands

Show what the adapter and the drive are doing and change settings at runtime.

Some old drives report a geometry they do not use. For example, the Conner CP3024 says 637/2/33 but
runs as 615/4/17. The tool can find the real one with test reads, or take the numbers by hand.

It can also pick the transfer mode, for drives that give bad data at the speed the adapter picks,
and turn block mode on.

Run it from a command prompt as administrator, with the drive connected:

| Command                       | Drives    | What it does                                      |
|-------------------------------|-----------|---------------------------------------------------|
| `is611`                       |           | list the IS611 disks and where each drive is      |
| `is611 monitor`               | IDE, SATA | show every IS611 that comes online (Ctrl+C stops) |
| `is611 <number>`              | IDE, SATA | show the drive, IDENTIFY data and transfer mode   |
| `is611 <number> bench`        | IDE, SATA | measure the read speed                            |
| `is611 <number> standby`      | IDE, SATA | spin the drive down, the next access spins it up  |
| `is611 <number> probe`        | IDE CHS   | find the geometry and set it                      |
| `is611 <number> chs 615/4/17` | IDE CHS   | set a geometry by hand                            |
| `is611 <number> mode udma 2`  | IDE       | use Ultra DMA mode 2 (0 to 6)                     |
| `is611 <number> mode pio`     | IDE       | no DMA, for drives with buggy UDMA firmware       |
| `is611 <number> mode pio 0`   | IDE       | no DMA and PIO mode 0 (0 to 4)                    |
| `is611 <number> mode auto`    | IDE       | let the adapter choose again                      |
| `is611 <number> block`        | IDE       | turn block mode on, see [Block mode](#block-mode) |
| `is611 <number> block 8`      | IDE       | block mode with 8 sectors per command             |
| `is611 <number> reset`        | any       | reset the adapter (also without a drive)          |
| `is611 --help`                |           | show all commands                                 |

Drives: IDE and SATA mean hard disks, IDE CHS an IDE drive without LBA. None of the commands work
through a CD/DVD drive's disk, the adapter passes them on to the drive: use another disk of the
adapter, or disconnect the CD/DVD drive.

Notes:

- The settings are written at runtime in the chip's memory and are gone after unplugging or a reset.
- Windows mounts the drive with the wrong geometry before you can set it again, so do not write to
  it until you have.
- You cannot force a PIO mode higher than what the drive supports.

With more than one drive, each is its own disk (SATA, IDE master, IDE slave, numbered in that
order). The commands work on the drive behind the disk you give.

### Block mode

The adapter leaves block mode off on some old drives, which makes them very slow ("Block Mode: ...
not used by the adapter" in the drive overview). Reads are several times faster with it on, so if an
old drive is a lot slower than expected, turn it on with the `block` command.

Some drives are also faster at a low PIO mode (PIO 0 or 1 rather than 2), so try `mode pio 0` too.

## Building

Needs Rust with Cargo.

### The tool

```plain
cargo build --release
```

This builds `target/release/is611` (`is611.exe` on Windows).

### The firmware

The firmware is assembled with ASEM-51 1.3 by W.W. Heinz. Unpack it into `asem51/` in this folder
(`asem51/asem`, or `asem51/asem.exe` on Windows), or point the `ASEM` environment variable at the
`asem` binary. Then run:

```plain
cargo run -p is611-dev -- build
```

This assembles `src/` into `out/settings_0937.bin` and `out/patch_0937.bin` (plus `.hex` and
`.lst` listings) and reports how many bytes the patch has left. Flash them with:

```plain
is611 <disk> flash out/settings_0937.bin out/patch_0937.bin
```
