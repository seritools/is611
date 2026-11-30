# Fixes

## Firmware

- **Based on the latest patch firmware 09.37.**

## Tools

- **One program, `is611`, for Windows and Linux**, with flashing built in. On Linux a udev rule
  (`70-is611.rules`) lets it run without root. Ported from oerg866's original python scripts.
- **`flash` checks the chip and the files** before it writes, and always saves a backup first.
  `flash --restore` writes a backup back.
- **`reset` works without an IDE hard disk** on the adapter.
