# IS611 flash settings sector (flash 0x000-0x1FF)

Recovered from `MP Tool.exe` (`settings_from_ini` 0x404BF0, `settings_build_sector` 0x412E30,
`settings_set_serial_and_checksum` 0x42A890) and checked against both device dumps.
The tool zeroes the 512-byte buffer and then fills it as below.

| Offset      | Size      | Source                     | Meaning / encoding                                                                                                             | 090E (as shipped)             | 0937 (MP tool + IS611.ini)               |
| ----------- | --------- | -------------------------- | ------------------------------------------------------------------------------------------------------------------------------ | ----------------------------- | ---------------------------------------- |
| 0x00        | 2         | VID                        | little-endian                                                                                                                  | `1F75`                        | `1F75`                                   |
| 0x02        | 2         | PID                        | little-endian                                                                                                                  | `0611`                        | `0611`                                   |
| 0x04        | 1         | Use_Vendor_Name            | 0 = no vendor/product strings (0x04 and 0x3B forced to 0); 1 = length of Manu                                                  | `00`                          | `08`                                     |
| 0x05        | ≤31       | Manu                       | ASCII                                                                                                                          | —                             | "Innostor"                               |
| 0x24        | hi nibble | Pata_Parameter             | `(Pata_Parameter % 16) << 4`, only written for chip ID 0xD106                                                                  | `A0` (10)                     | `A0` (10)                                |
| 0x25-0x2C   | 8         | GUI Driver_Power           | combo index × 0x55 (0x00/0x55/0xAA/0xFF), repeated 8×                                                                          | `00 00 00 00 00 00 00 00` (0) | `00 00 00 00 00 00 00 00` (0)            |
| 0x33        | 4         | Reversion                  | ASCII, no length byte                                                                                                          | "0.00"                        | "0.00"                                   |
| 0x3B        | 1         | Product                    | length (0 if Use_Vendor_Name = 0)                                                                                              | `00`                          | `08`                                     |
| 0x3C        | ≤31       | Product                    | ASCII                                                                                                                          | —                             | "Ext. HDD"                               |
| 0x5B        | 1         | FW_sector                  | only if FW_setup_type = 2: patch location in 4 KB sectors                                                                      | `00`                          | `00`                                     |
| 0x5C        | 1         | FW32k_sector               | only if FW32k_auto_update                                                                                                      | `00`                          | `00`                                     |
| 0x5E        | 1         | Motor_Sleep                | bit 0; bit 3 = alternate FW location (see 0xAD)                                                                                | `01` (1)                      | `00` (0)                                 |
| 0x5F        | 1         | checksum                   | `(sum(0x00..0x5E) + 0x5A) & 0xFF`; **recompute after editing 0x00-0x5E**                                                       | `64` ok                       | `1E` ok                                  |
| 0x60        | 1         | Write_Protection           | bit 0                                                                                                                          | `00` (0)                      | `00` (0)                                 |
| 0x62        | 1         | SATA_after                 | hex                                                                                                                            | `40`                          | `40`                                     |
| 0x63        | 4         | Motor_Sleep_Time_min/sec   | milliseconds, little-endian                                                                                                    | 300000 ms (5 min 0 s)         | 60000 ms (1 min 0 s)                     |
| 0x67-0xA6   | 64        | —                          | filled with 0xFF                                                                                                               | all FF                        | all FF                                   |
| 0xA7        | 2         | PowerOn_Delay_Time         | hex, little-endian                                                                                                             | `0030`                        | `0030`                                   |
| 0xA9        | 1         | LED_blink_mode             | decimal                                                                                                                        | 193                           | 193                                      |
| 0xAA        | 1         | LED_blink_timer            | decimal                                                                                                                        | 02                            | 02                                       |
| 0xAB-0xAC   | 2         | GUI SPIsize                | 0→`FA 01`, 1→`FA 03`, 2→`FA 07`, 3→`FA 00`, 4→`00 50`; with Virtual ODD: ISO size instead                                      | `00 50` (4)                   | `FA 00` (3)                              |
| 0xAD        | 1         | XROM_enable, FW_setup_type | bit 0 = XROM_enable (load the patch at all); bits 1-2 = patch location: (0xAD>>1)=0 → 0x2000, 1 → 0x1000, 2 → FW_sector×0x1000 | `03` (XROM 1, patch @ 0x1000) | `03` (XROM 1, patch @ 0x1000)            |
| 0xAE        | 1         | hook mask (from FW[0xFFC]) | bit0 DoATAPI, 1 SCSIMD_sense6, 2 Idle_Loop, 3 SCSIRW, 4 U3config, 5 GetDescBos, 6 SetU1U2at, 7 SCSI_ReadToc                    | `A0` GetDescBos, SCSI_ReadToc | `E0` GetDescBos, SetU1U2at, SCSI_ReadToc |
| 0xAF        | 1         | hook mask (from FW[0xFFD]) | bit0 InitU2U3, 1 SetFeature, 2 StorageInit, 3 USBreset, 4 Suspend, 5 Quit_Suspend, 6 Setup_CMD, 7 CWBR_X_function              | `04` StorageInit              | `04` StorageInit                         |
| 0xB0        | 1         | SATA_before                | hex                                                                                                                            | `20`                          | `40`                                     |
| 0xB1        | 1         | 4k_sector                  | bit 0; +0x10 when Virtual ODD                                                                                                  | `00`                          | `00`                                     |
| 0xB2        | 1         | SCounter                   | count                                                                                                                          | 0                             | 0                                        |
| 0xB3+2i     | 2         | SRn, SDn                   | register, value                                                                                                                | —                             | —                                        |
| 0xC3        | 1         | FW32k_auto_update          | 0x5A = enabled                                                                                                                 | `00`                          | `00`                                     |
| 0xC7        | 1         | RCounter                   | count                                                                                                                          | 1                             | 2                                        |
| 0xC8+3i     | 3         | RRn (BE16), RDn            | register writes at boot, e.g. `01 07 B4` = reg 0x0107 ← 0xB4                                                                   | `0107=B4`, `0103=50` (unused) | `0107=B4`, `0108=24`                     |
| 0xE6        | 1         | UCounter                   | count                                                                                                                          | 1                             | 1                                        |
| 0xE7+2i     | 2         | URn, UDn                   | register, value                                                                                                                | `07=00`                       | `07=00`                                  |
| 0x100       | 1+n       | serial number              | length, ASCII (≤31)                                                                                                            | "20190504"                    | "20261130"                               |
| 0x1A2       | 1         | MAX_U2_P                   | USB 2 bMaxPower                                                                                                                | `FA`                          | `FA`                                     |
| 0x1A3       | 1         | MAX_U3_P                   | USB 3 bMaxPower                                                                                                                | `64`                          | `64`                                     |
| 0x1A4-0x1B6 | 19        | —                          | filled with 0xFF                                                                                                               | all FF                        | all FF                                   |

Hook mask: slot n's vector is the big-endian 16-bit word at patch offset 2n. The mask word is
0xAE:0xAF big-endian, so StorageInit = slot 2 (drive detect, 0xFE45 in 090E),
GetDescBos = slot 13, SetU1U2at = slot 14, SCSI_ReadToc = slot 15 (patch main, 0xF020).
The mask must match the firmware footer, the tool copies it from there.

Patch footer: 0xFF5-0xFF8 build date (BCD), 0xFF9-0xFFA version, 0xFFB checksum
`= FW[0xFFC]+FW[0xFFD]+FW[0xFFE]+FW[0xFFF]`, 0xFFC-0xFFD hook mask, 0xFFE-0xFFF version.

## Keys this tool never writes to the device

Only shown in the GUI and saved to the INI, no effect on the adapter:

| Key                                          | Section | Note                                                           |
| -------------------------------------------- | ------- | -------------------------------------------------------------- |
| HD_Lock                                      | Setting | checkbox                                                       |
| GPIO_CP                                      | Setting | checkbox                                                       |
| SATA_Hot_Plug                                | Setting | checkbox                                                       |
| CPU30M                                       | Setting | checkbox                                                       |
| LEDtimer                                     | Setting | checkbox                                                       |
| FW32k                                        | Setting | checkbox                                                       |
| SATA1.5G                                     | Setting | checkbox                                                       |
| CPUmode                                      | Setting | checkbox                                                       |
| DualLED                                      | Setting | checkbox                                                       |
| EnterU1U2                                    | Setting | checkbox                                                       |
| Spin_Down                                    | Setting | checkbox                                                       |
| LED_X                                        | Setting | checkbox                                                       |
| CapacityLED                                  | Setting | checkbox                                                       |
| Vir_Rev                                      | Setting | checkbox                                                       |
| W_MODE                                       | Setting | checkbox                                                       |
| HDD_Bite                                     | Setting | checkbox                                                       |
| AI-Shield                                    | Setting | not even read by the tool                                      |
| FW_path, ISO_path, Copy_path, Product_String | Setting | tool input paths / window title                                |
| everything except SPIsize, Driver_Power, SN  | GUI     | tool behaviour only; SN only picks how the serial is generated |
