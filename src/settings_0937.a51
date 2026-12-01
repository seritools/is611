; IS611 settings sector, flash 0000h-0FFFh.
; Values as written by the MP tool from the 0937 IS611.ini.
;
; The mask ROM reads this sector at boot when the checksum at 5Fh is valid.
; Otherwise it runs on built-in defaults and does not load the patch.
; Field offsets and MP tool encodings: SETTINGS_LAYOUT.md.
; "ROM:" notes come from tracing the mask ROM (ida/is611_rom_0937.bin.i64).

;==============================================================================
; Configuration
;==============================================================================

VID             EQU 1F75h
PID             EQU 0611h

; Vendor, product and revision strings for USB and SCSI INQUIRY.
; ROM: with USE_VENDOR_NAME = 0 the INQUIRY product comes from the drive's
; IDENTIFY model string. Max 31 characters each, the ROM uses the first
; 8 (vendor) / 16 (product).
USE_VENDOR_NAME EQU 0
MANU_STRING     MACRO
        CB      'I','n','n','o','s','t','o','r'
        ENDM
PRODUCT_STRING  MACRO
        CB      'E','x','t','.',' ','H','D','D'
        ENDM
REVISION_STRING MACRO                   ; exactly 4 characters; is611 checks for SER1
        CB      'S','E','R','1'
        ENDM

SERIAL_STRING   MACRO                   ; max 31 characters
        DB      '20261130'
        ENDM

; Idle spin-down. ROM: a timer counts while a SATA drive is idle. At
; MOTOR_SLEEP_S it flushes the cache and sends STANDBY IMMEDIATE.
; With only a SATA drive the timer ticks at 2 kHz; the 0937 patch doubles
; the limit at boot to match (measured), so MOTOR_SLEEP_S is real seconds.
MOTOR_SLEEP     EQU 1
MOTOR_SLEEP_S   EQU 300

; Options byte 5Eh
OPT_MOTOR_SLEEP EQU 01h                 ; enable idle spin-down
OPT_5E_BIT1     EQU 02h                 ; ROM: low-power mode at boot (hw_flags.2), purpose unclear
OPT_ALT_FW      EQU 08h                 ; ROM: sets 109h |= 3 at boot, alternate firmware location
OPT_SATA_GEN1   EQU 10h                 ; ROM: force SATA 1.5 Gb/s (SControl SPD = 1)
OPT_5E_BIT5     EQU 20h                 ; ROM: hw_flags.6, purpose unknown
OPT_U1U2        EQU 80h                 ; ROM: honour USB 3 U1/U2 enable requests
OPTIONS_5E      EQU MOTOR_SLEEP * OPT_MOTOR_SLEEP

; Options byte B1h
OPT_4K_SECTOR   EQU 01h                 ; ROM: report 4096-byte sectors (capacity / 8)
OPT_SUSPEND_SPINDOWN EQU 02h            ; ROM: spin drives down on USB suspend
OPT_B1_BIT2     EQU 04h                 ; ROM: opt_flags.2 and GPIO 121h.2 at boot, unknown
OPT_VIRTUAL_ODD EQU 10h                 ; ROM: flash-backed virtual CD (size = SPIsize)
OPT_CAP_LIMIT   EQU 20h                 ; ROM: cap capacity at flash 196h-199h
OPT_SERIAL_FLASH EQU 40h                ; ROM: serial-number handling via flash 1A4h, untraced
OPT_B1_BIT7     EQU 80h                 ; ROM: opt_flags.3, used with the bit above
OPTIONS_B1      EQU 0

PATA_PARAMETER  EQU 10                  ; ROM: high nibble of 17BEh, PATA timing options
DRIVER_POWER    EQU 0                   ; 0-3, unused: only the stock patches copied it to 1A5h-1ACh
WRITE_PROTECT   EQU 0                   ; bit 0. Only the 090E patch uses it, 0937 ignores it
SATA_AFTER_MS   EQU 40h                 ; ROM: wait after SATA PHY start (min 2)
SATA_BEFORE_10MS EQU 40h                ; ROM: wait before SATA PHY start, x10 ms
POWERON_DELAY   EQU 0030h               ; MP tool field, ROM use not traced
LED_BLINK_MODE  EQU 193                 ; MP tool field, ROM use not traced
LED_BLINK_TIMER EQU 2                   ; MP tool field, ROM use not traced
SPI_SIZE        EQU 0FA00h              ; ROM: only sizes the virtual CD. GUI 3 = FA00h, 4 = 0050h
MAX_U2_POWER    EQU 0FAh                ; USB 2 bMaxPower, 2 mA units
MAX_U3_POWER    EQU 64h                 ; USB 3 bMaxPower, 8 mA units

; Patch overlay. ROM: loaded when bit 0 is set; bits 1-2 select the flash
; location 0 = 2000h, 1 = 1000h, 2 = FW_SECTOR * 1000h.
XROM            EQU 03h                 ; enabled, at 1000h
FW_SECTOR       EQU 0
FW32K_SECTOR    EQU 0
FW32K_AUTO      EQU 0                   ; 5Ah = enabled
HOOKS           EQU 0E004h              ; must match the patch footer

; Register writes applied at boot by the ROM, in this order:
; PHY page 68h (address, value), PHY page 34h (address, value),
; then direct XDATA writes (16-bit address, value).
SATA_PHY_REGS   MACRO
        ENDM
USB_PHY_REGS    MACRO
        DB      07h, 00h
        ENDM
XDATA_REGS      MACRO
        DB      01h, 07h, 0B4h          ; init sets 107h = 34h first
        DB      01h, 08h, 24h           ; never referenced by ROM or patch, purpose unknown
        ENDM

;==============================================================================
; Helpers
;==============================================================================

CKSUM   SET     0

; DB that also adds to the settings checksum (bytes 00h-5Eh)
CB      MACRO   p0,p1,p2,p3,p4,p5,p6,p7,p8,p9,p10,p11,p12,p13,p14,p15
        CB1     p0
        CB1     p1
        CB1     p2
        CB1     p3
        CB1     p4
        CB1     p5
        CB1     p6
        CB1     p7
        CB1     p8
        CB1     p9
        CB1     p10
        CB1     p11
        CB1     p12
        CB1     p13
        CB1     p14
        CB1     p15
        ENDM

CB1     MACRO   x
        IFNB    <x>
        DB      x
CKSUM   SET     CKSUM + (x)
        ENDIF
        ENDM

; Pad with val up to addr; fails to assemble if a field overflows into addr
PAD_TO  MACRO   addr, val
        IF      $ > (addr)
        DB      FIELD_OVERFLOW
        ENDIF
        REPT    (addr) - $
        DB      val
        ENDM
        ENDM

; 32-bit little-endian milliseconds (assembler expressions are 16 bit)
MS_LE32 MACRO   secs
MS_LO   SET     0
MS_HI   SET     0
        REPT    secs
MS_LO   SET     MS_LO + 1000
        IF      MS_LO < 1000
MS_HI   SET     MS_HI + 1
        ENDIF
        ENDM
        DB      LOW MS_LO, HIGH MS_LO, LOW MS_HI, HIGH MS_HI
        ENDM

VID_L           EQU LOW VID
VID_H           EQU HIGH VID
PID_L           EQU LOW PID
PID_H           EQU HIGH PID
PATA_BYTE       EQU PATA_PARAMETER SHL 4
DRIVER_BYTE     EQU DRIVER_POWER * 55h

;==============================================================================
; Sector layout
;==============================================================================

        ORG     0
        CB      VID_L, VID_H, PID_L, PID_H

        DB      MANU_LEN                        ; 04h, added to CKSUM at 5Fh
manu:
        IF      USE_VENDOR_NAME
        MANU_STRING
        ENDIF
MANU_LEN        EQU $ - manu
        PAD_TO  24h, 0

        CB      PATA_BYTE                       ; 24h
        CB      DRIVER_BYTE, DRIVER_BYTE, DRIVER_BYTE, DRIVER_BYTE
        CB      DRIVER_BYTE, DRIVER_BYTE, DRIVER_BYTE, DRIVER_BYTE
        PAD_TO  33h, 0
        REVISION_STRING                         ; 33h
        PAD_TO  3Bh, 0

        DB      PRODUCT_LEN                     ; 3Bh, added to CKSUM at 5Fh
product:
        IF      USE_VENDOR_NAME
        PRODUCT_STRING
        ENDIF
PRODUCT_LEN     EQU $ - product
        PAD_TO  5Bh, 0

        CB      FW_SECTOR                       ; 5Bh
        CB      FW32K_SECTOR                    ; 5Ch
        CB      0
        CB      OPTIONS_5E                      ; 5Eh
        DB      LOW (CKSUM + MANU_LEN + PRODUCT_LEN + 5Ah)      ; 5Fh

        DB      WRITE_PROTECT                   ; 60h
        DB      0                               ; 61h, ROM: bit 0 samples 900h status flags
        DB      SATA_AFTER_MS                   ; 62h
        MS_LE32 MOTOR_SLEEP_S                   ; 63h
        PAD_TO  0A7h, 0FFh

        DB      LOW POWERON_DELAY, HIGH POWERON_DELAY   ; A7h
        DB      LED_BLINK_MODE                  ; A9h
        DB      LED_BLINK_TIMER                 ; AAh
        DB      HIGH SPI_SIZE, LOW SPI_SIZE     ; ABh
        DB      XROM                            ; ADh
        DB      HIGH HOOKS, LOW HOOKS           ; AEh
        DB      SATA_BEFORE_10MS                ; B0h
        DB      OPTIONS_B1                      ; B1h

        DB      (sata_phy_end - $ - 1) / 2      ; B2h
        SATA_PHY_REGS
sata_phy_end:
        PAD_TO  0C3h, 0
        DB      FW32K_AUTO                      ; C3h
        PAD_TO  0C7h, 0

        DB      (xdata_end - $ - 1) / 3         ; C7h
        XDATA_REGS
xdata_end:
        PAD_TO  0E6h, 0

        DB      (usb_phy_end - $ - 1) / 2       ; E6h
        USB_PHY_REGS
usb_phy_end:
        PAD_TO  100h, 0

        DB      serial_end - $ - 1              ; 100h
        SERIAL_STRING
serial_end:
        PAD_TO  1A2h, 0

        DB      MAX_U2_POWER                    ; 1A2h
        DB      MAX_U3_POWER                    ; 1A3h
        PAD_TO  1B7h, 0FFh
        PAD_TO  200h, 0

        END
