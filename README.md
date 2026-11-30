# IS611 fixed firmware: CHS support, lots of bug fixes

Enables Innostor IS611-based USB to IDE/SATA adapters to work with old pre-LBA IDE hard disks, and a
giant number of [bug fixes and behavior improvements](FIXES.md) for the adapter.

Works with adapters with USB ID `1F75:0611`. The installer checks the chip's mask ROM before it
writes anything.

**Read [DISCLAIMER.txt](DISCLAIMER.txt) first.**

Everything goes through one program, `is611` (`is611.exe` on Windows).

Originally based on oerg866's IS611 CHS patch for firmware 0923.

## Linux

Everything below works the same on Linux, with these differences:

- `<disk>` is the adapter's disk instead of a number, for example `/dev/sdb`. Running `is611`
  without arguments lists the USB disks.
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
4. List the USB disks and find the adapter's number:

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

| Command                       | What it does                                                |
|-------------------------------|-------------------------------------------------------------|
| `is611`                       | list the USB disks                                          |
| `is611 monitor`               | show every IS611 that comes online (Ctrl+C stops)           |
| `is611 <number>`              | show the drive, its IDENTIFY data and transfer mode         |
| `is611 <number> bench`        | measure the read speed                                      |
| `is611 <number> probe`        | find the geometry and set it                                |
| `is611 <number> chs 615/4/17` | set a geometry by hand                                      |
| `is611 <number> mode udma 2`  | use Ultra DMA mode 2 (0 to 6)                               |
| `is611 <number> mode pio`     | no DMA, for drives with buggy UDMA firmware                 |
| `is611 <number> mode pio 0`   | no DMA and PIO mode 0 (0 to 4)                              |
| `is611 <number> mode auto`    | let the adapter choose again                                |
| `is611 <number> block`        | turn block mode on, see [Block mode](#block-mode)           |
| `is611 <number> block 8`      | block mode with 8 sectors per command                       |
| `is611 <number> reset`        | reset the adapter (also without a drive)                    |
| `is611 --help`                | show all commands                                           |

Notes:

- The settings are written at runtime in the chip's memory and are gone after unplugging or a reset.
- Windows mounts the drive with the wrong geometry before you can set it again, so do not write to
  it until you have.
- You cannot force a PIO mode higher than what the drive supports.

With two drives the adapter shows the master and the slave as two disks (LUN 0 and 1); the commands
work on the drive behind the disk you give. This hasn't been tested much.

### Block mode

The adapter leaves block mode off on some old drives, which makes them very slow ("Block Mode: ...
not used by the adapter" in the drive overview). Reads are several times faster with it on, so if an
old drive is a lot slower than expected, turn it on with the `block` command.

Some drives are also faster at a low PIO mode (PIO 0 or 1 rather than 2), so try `mode pio 0` too.
