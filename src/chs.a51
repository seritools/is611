; CHS support for pre-LBA IDE drives, ported from is611_chs_0923.bin (V1.0).
; Included by patch_0937.a51. The host tool is611 talks to it through
; the XDATA mailboxes below (written with vendor command FC 01, sub 01).
;
; Per drive n (0 master, 1 slave) IRAM 08h+16n holds the geometry in use:
; +0 sectors per track (0 = drive uses LBA), +1 heads, +2..+4 last sector BE24.
; These are register banks 1 and 3, which neither the ROM nor 0937 use.

GEOMETRY        EQU 1760h       ; +16n: C5h, spt, heads, last sector BE24
PIO_REQUEST     EQU 1780h       ; bit 7: use mode in bits 0..2, bit 6: apply now
LUN_TYPE        EQU 1766h       ; device type of the last command's LUN: 1 SATA, 2/3 IDE master/slave
DEV_TABLE       EQU 1707h       ; ROM drive table, 15 bytes per drive
DEV_SELECT      EQU 1725h       ; ROM device register value per drive, bit 6 = LBA
TASKFILE        EQU 1727h       ; ROM taskfile copy 1727h..172Dh for rom_pata_issue_taskfile
IDE_REGS        EQU X_BUF       ; +32h..+3Ch, past the CBW; survives until REQUEST SENSE
IDE_CONTROL     EQU 8000h       ; bit 4: wait for IORDY
IDE_TIMING      EQU 800Ch       ; PIO timing: select at 800Ch, value at 800Dh

chs_geo0        DATA 08h
chs_geo1        DATA 18h
chs_sel         DATA 78h        ; device register value / retry counter
chs_dev         DATA 79h        ; drive index of the current command
chs_retry       DATA 7Ah
chs_more        DATA 7Bh        ; READ MULTIPLE commands still to issue
chs_block       DATA 7Ch        ; sectors per READ MULTIPLE block
chs_err         DATA 7Dh        ; error seen while waiting, ORed into the status
chs_spt         DATA 7Eh        ; geometry of the current command, 0 = LBA
chs_heads       DATA 7Fh

;------------------------------------------------------------------------------
; Bus init: wait for slow drives, read their geometry
;------------------------------------------------------------------------------

; Replaces rom_pata_bus_init. Old drives need several seconds after power up.
; Every ROM register access waits up to 35 s for BSY, so a bus that stays
; busy (a dead drive, or FFh floating) would keep the adapter off USB for
; minutes: give it as long as the ROM would once (ATA allows 31 s after a
; reset; a master jumpered for a slave that isn't there waits that long),
; then go on without IDE. Next to a SATA drive the ROM's init runs as before.
chs_bus_init:
        JNB    dev_flags.0,chs_bus_alone
        LCALL  rom_pata_bus_init
        SJMP   chs_bus_probed
chs_bus_alone:
        ; end the reset ide_nien_clear started (8000h.3 = RESET-), as
        ; rom_pata_soft_reset leaves it; its second reset would cost another 31 s
        MOV    DPTR,#8000h
        MOVX   A,@DPTR
        ORL    A,#0Ah
        MOVX   @DPTR,A
        ACALL  chs_bus_select
        MOV    R4,#HIGH 35000
        MOV    R5,#LOW 35000
        ACALL  chs_bus_status
        JB     ACC.7,chs_bus_none
        ; rom_pata_bus_init after its reset
        MOV    DPTR,#17BEh
        MOVX   A,@DPTR
        JNB    ACC.5,chs_bus_probe
        MOV    DPTR,#8010h
        MOVX   A,@DPTR
        ORL    A,#10h
        ANL    A,#0BFh
        MOVX   @DPTR,A
chs_bus_probe:
        LCALL  rom_pata_bus_init_probe
chs_bus_probed:
        LCALL  rom_pata_any_drive
        JNZ    chs_bus_found
        JB     dev_flags.0,chs_bus_found      ; a SATA drive is there, don't wait for IDE
        MOV    chs_retry,#60
chs_bus_wait:
        ACALL  chs_bus_select
        MOV    R4,#0
        MOV    R5,#100
        ACALL  chs_bus_status
        MOV    chs_sel,A
        JB     ACC.7,chs_bus_again
        JB     ACC.6,chs_bus_ready      ; DRDY
chs_bus_again:
        MOV    R7,#100
        LCALL  rom_delay_r7
        DJNZ   chs_retry,chs_bus_wait
        MOV    A,chs_sel
        JB     ACC.7,chs_bus_found      ; still busy: no probe
chs_bus_ready:
        LCALL  rom_pata_bus_init_probe
        SJMP   chs_bus_found
chs_bus_none:
        ; what rom_pata_bus_init does besides the probe, with no drive in the table
        MOV    R7,#LOW DEV_TABLE
        MOV    R6,#HIGH DEV_TABLE
        MOV    R5,#30
        MOV    R4,#0
        LCALL  rom_xdata_zero
        MOV    DPTR,#17BEh
        MOVX   A,@DPTR
        JNB    ACC.5,chs_bus_none_pm
        MOV    DPTR,#8010h
        MOVX   A,@DPTR
        ANL    A,#0BFh
        MOVX   @DPTR,A
chs_bus_none_pm:
        MOV    R7,#8
        LCALL  rom_power_mode_set
chs_bus_found:
        CLR    A
        MOV    R7,A
        LCALL  rom_pata_set_xfer_mode
        MOV    chs_dev,#0
chs_bus_each:
        ACALL  chs_drive_setup
        INC    chs_dev
        MOV    A,chs_dev
        CJNE   A,#2,chs_bus_each
        AJMP   chs_set_xfer_modes

; Select the master without the ROM's 35 s BSY wait
chs_bus_select:
        MOV    DPTR,#8006h
        MOV    A,#0A0h
        MOVX   @DPTR,A
        MOV    R7,#40h
        LJMP   rom_ide_write_regs

; Wait up to R4:R5 ms for BSY to clear, A = status
chs_bus_status:
        MOV    R7,#80h
        LCALL  rom_ide_wait_not_busy
        MOV    A,R7
        RET

; C = 1: IDE drive A (0: master, 1: slave) is ATAPI
ide_atapi:
        MOV    B,#15
        MUL    AB
        ADD    A,#LOW DEV_TABLE
        MOV    DPL,A
        MOV    DPH,#HIGH DEV_TABLE
        MOVX   A,@DPTR
        MOV    C,ACC.4
        RET

; DPTR = drive table +1, R0 = geometry +1, R6 = 4 for drive chs_dev
chs_entry_ptrs:
        MOV    DPTR,#DEV_TABLE + 1
        MOV    R0,#chs_geo0 + 1
        MOV    A,chs_dev
        JZ     chs_entry_ptrs_n
        MOV    DPL,#LOW (DEV_TABLE + 15 + 1)
        MOV    R0,#chs_geo1 + 1
chs_entry_ptrs_n:
        MOV    R6,#4
chs_ret:
        RET

; IDENTIFY drive chs_dev. Without LBA: INITIALIZE DEVICE PARAMETERS with its
; default geometry, keep that geometry, and switch the drive to CHS addressing.
chs_drive_setup:
        ACALL  chs_entry_ptrs
        DEC    R0
        MOV    @R0,#0
        DEC    DPL
        MOVX   A,@DPTR
        JNB    ACC.7,chs_ret        ; not present
        JB     ACC.4,chs_ret        ; ATAPI
        MOV    A,chs_dev
        ADD    A,#LOW DEV_SELECT
        MOV    DPL,A
        MOV    DPH,#HIGH DEV_SELECT
        MOVX   A,@DPTR
        MOV    chs_sel,A
        MOV    R7,A
        LCALL  rom_ide_select_device
        ; the ROM's IDENTIFY parser overwrites table +1..+4, keep the ones set at probe
        ACALL  chs_entry_ptrs
chs_drive_save:
        MOVX   A,@DPTR
        MOV    @R0,A
        INC    DPTR
        INC    R0
        DJNZ   R6,chs_drive_save
        MOV    R7,chs_sel
        MOV    R5,#0ECh
        LCALL  rom_pata_identify_cmd
        ACALL  chs_entry_ptrs
chs_drive_restore:
        MOV    A,@R0
        MOVX   @DPTR,A
        INC    DPTR
        INC    R0
        DJNZ   R6,chs_drive_restore
        MOV    A,R7
        JB     ACC.0,chs_drive_ret
        MOV    DPTR,#X_BUF + 2 * 3      ; IDENTIFY word 3: heads
        MOVX   A,@DPTR
        JZ     chs_drive_ret
        ACALL  chs_init_params
        MOV    DPTR,#X_BUF + 2 * 49 + 1 ; word 49 bit 9: LBA
        MOVX   A,@DPTR
        JB     ACC.1,chs_drive_ret
        MOV    DPTR,#X_BUF + 2 * 6      ; word 6: sectors per track
        MOVX   A,@DPTR
        JZ     chs_drive_ret
        MOV    R6,A
        MOV    DPTR,#X_BUF + 2 * 3
        MOVX   A,@DPTR
        MOV    B,A
        MOV    A,chs_dev
        SWAP   A
        ADD    A,#chs_geo0
        MOV    R0,A
        MOV    A,R6
        MOV    @R0,A
        INC    R0
        MOV    @R0,B
        MUL    AB
        MOV    R7,A
        MOV    R6,B
        MOV    DPTR,#X_BUF + 2 * 1      ; word 1: cylinders
        MOVX   A,@DPTR
        MOV    R5,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R4,A
        ; last sector = cylinders * (heads * spt) - 1
        MOV    A,#0FFh
        MOV    R1,A
        MOV    R2,A
        MOV    R3,A
chs_drive_mul:
        MOV    A,R3
        ADD    A,R5
        MOV    R3,A
        MOV    A,R2
        ADDC   A,R4
        MOV    R2,A
        CLR    A
        ADDC   A,R1
        MOV    R1,A
        MOV    A,R7
        JNZ    chs_drive_mul_lo
        DEC    R6
chs_drive_mul_lo:
        DEC    R7
        MOV    A,R6
        ORL    A,R7
        JNZ    chs_drive_mul
        INC    R0
        MOV    A,R1
        MOV    @R0,A
        INC    R0
        MOV    A,R2
        MOV    @R0,A
        INC    R0
        MOV    A,R3
        MOV    @R0,A
        MOV    A,chs_dev
        ADD    A,#LOW DEV_SELECT
        MOV    DPL,A
        MOV    DPH,#HIGH DEV_SELECT
        MOV    A,chs_dev
        SWAP   A
        ORL    A,#0A0h                  ; CHS addressing
        MOVX   @DPTR,A
chs_drive_ret:
        RET

; INITIALIZE DEVICE PARAMETERS (91h), A = heads, spt from IDENTIFY word 6
chs_init_params:
        DEC    A
        MOV    R7,A
        MOV    A,chs_sel
        ANL    A,#0B0h
        ORL    A,R7
        MOV    DPTR,#TASKFILE + 6       ; device/head
        MOVX   @DPTR,A
        MOV    DPTR,#TASKFILE           ; command
        MOV    A,#91h
        MOVX   @DPTR,A
        MOV    DPTR,#X_BUF + 2 * 6
        MOVX   A,@DPTR
        MOV    DPTR,#TASKFILE + 2       ; count
        MOVX   @DPTR,A
        MOV    R7,#0C4h
        LJMP   rom_pata_issue_taskfile

; Geometry set by the host tool for drive R6 replaces the IDENTIFY one
chs_load_mailbox:
        MOV    A,R6
        SWAP   A
        MOV    R0,A
        ADD    A,#LOW GEOMETRY
        MOV    DPL,A
        MOV    DPH,#HIGH GEOMETRY
        MOVX   A,@DPTR
        CJNE   A,#0C5h,chs_load_ret
        MOV    A,R0
        ADD    A,#chs_geo0
        MOV    R0,A
        MOV    R7,#5
chs_load_copy:
        INC    DPTR
        MOVX   A,@DPTR
        MOV    @R0,A
        INC    R0
        DJNZ   R7,chs_load_copy
chs_load_ret:
        RET

;------------------------------------------------------------------------------
; Transfer mode
;------------------------------------------------------------------------------

; Replaces rom_pata_set_xfer_modes: then apply the PIO mode the host asked
; for, PIO 0 for CHS drives, or fix the ROM's PIO 2 timing
chs_set_xfer_modes:
        LCALL  rom_pata_set_xfer_modes
chs_apply_pio:
        MOV    DPTR,#PIO_REQUEST
        MOVX   A,@DPTR
        JB     ACC.7,chs_pio_forced
        MOV    A,chs_geo0
        ORL    A,chs_geo1
        JZ     chs_pio_auto
        CLR    A
chs_pio_forced:
        ANL    A,#07h
        MOV    R7,A
        LCALL  rom_pata_set_xfer_mode
        MOV    A,v5F                    ; PIO mode the ROM programmed
        CJNE   A,#2,chs_iordy_on
chs_pio2_timing:
        LCALL  rom_pata_any_drive
        JZ     chs_pio_ret
        MOV    DPTR,#IDE_TIMING
        MOV    A,#80h
        MOVX   @DPTR,A
        INC    DPTR
        MOV    A,#06h
        MOVX   @DPTR,A
        DEC    DPL
        MOV    A,#40h
        MOVX   @DPTR,A
        INC    DPTR
        MOV    A,#05h
        MOVX   @DPTR,A
        DEC    DPL
        MOV    A,#20h
        MOVX   @DPTR,A
        INC    DPTR
        MOV    A,#01h
        MOVX   @DPTR,A
        SJMP   chs_iordy_on
chs_pio_auto:
        MOV    DPTR,#IDE_CONTROL
        MOVX   A,@DPTR
        JNB    ACC.4,chs_pio2_timing
chs_pio_ret:
        RET
chs_iordy_on:
        MOV    DPTR,#IDE_CONTROL
        MOVX   A,@DPTR
        ORL    A,#10h
        MOVX   @DPTR,A
        RET

; PIO_REQUEST bit 6: reprogram the transfer mode now
chs_apply_request:
        MOV    R7,#4
        LCALL  rom_pata_set_xfer_mode
        LCALL  rom_pata_set_multiple_all
        SJMP   chs_apply_pio

;------------------------------------------------------------------------------
; Commands
;------------------------------------------------------------------------------

; Runs before cbw_prefilter. For an IDE drive: filter ATA pass-through, use
; the CHS geometry for the capacity, and turn READ(10)/WRITE(10) LBAs into
; head, cylinder, sector in CDB bytes 2..5 (byte 6 = sector marks it as CHS).
chs_cbw:
        MOV    DPTR,#X_CBW_CDB
        MOVX   A,@DPTR
        CJNE   A,#03h,chs_cbw_no_sense
        MOV    A,ata_ret
        JZ     chs_cbw_no_sense
        AJMP   ata_request_sense
chs_cbw_no_sense:
        MOV    ata_ret,#0
        MOV    DPTR,#PIO_REQUEST
        MOVX   A,@DPTR
        JNB    ACC.6,chs_cbw_mode_done
        ANL    A,#0BFh
        MOVX   @DPTR,A
        ACALL  chs_apply_request
chs_cbw_mode_done:
        MOV    DPTR,#DEV_TABLE
        MOVX   A,@DPTR
        MOV    R7,A
        MOV    DPTR,#DEV_TABLE + 15
        MOVX   A,@DPTR
        ORL    A,R7
        JNB    ACC.7,chs_cbw_nodrive
        CLR    opt_flags.7
chs_cbw_nodrive:
        MOV    chs_spt,#0
        MOV    DPTR,#X_CBW_LUN
        MOVX   A,@DPTR
        ANL    A,#03h
        ADD    A,#dev_type0
        MOV    R0,A
        MOV    A,@R0
        MOV    DPTR,#LUN_TYPE           ; the host tool's peek runs on its own LUN
        MOVX   @DPTR,A
        CLR    C
        SUBB   A,#2                     ; 2 = IDE master, 3 = IDE slave
        JC     chs_cbw_done
        CJNE   A,#2,chs_cbw_ide
chs_cbw_ide:
        JNC    chs_cbw_done
        MOV    R6,A
        MOV    chs_dev,A
        ACALL  ide_atapi
        JC     chs_cbw_done             ; A1h is BLANK there, the ROM sends it all
        ACALL  chs_sat_filter
        MOV    R6,chs_dev
        ACALL  chs_load_mailbox
        MOV    A,R6
        SWAP   A
        ADD    A,#chs_geo0
        MOV    R0,A
        MOV    A,@R0
        JZ     chs_cbw_done
        MOV    chs_spt,A
        INC    R0
        MOV    chs_heads,@R0
        ; drive table +5..+8: capacity the ROM reports
        MOV    A,R6
        MOV    B,#15
        MUL    AB
        ADD    A,#LOW (DEV_TABLE + 5)
        MOV    DPL,A
        MOV    DPH,#HIGH DEV_TABLE
        CLR    A
        MOVX   @DPTR,A
        INC    DPTR
        INC    R0
        MOV    A,@R0
        MOVX   @DPTR,A
        INC    DPTR
        INC    R0
        MOV    A,@R0
        MOVX   @DPTR,A
        INC    DPTR
        INC    R0
        MOV    A,@R0
        MOVX   @DPTR,A
        MOV    DPTR,#X_CBW_CDB
        MOVX   A,@DPTR
        ANL    A,#0FDh
        CJNE   A,#28h,chs_cbw_done
        MOV    DPTR,#X_CBW_CDB + 6
        MOVX   A,@DPTR
        JNZ    chs_cbw_done             ; already CHS
        MOV    DPTR,#X_CBW_CDB + 3
        MOVX   A,@DPTR
        MOV    R2,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R3,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R4,A
        MOV    R5,chs_spt
        ACALL  chs_div24
        INC    A
        MOV    R6,A                     ; sector
        MOV    R5,chs_heads
        ACALL  chs_div24                ; A = head, R3:R4 = cylinder
        MOV    DPTR,#X_CBW_CDB + 2
        MOVX   @DPTR,A
        INC    DPTR
        MOV    A,R3
        MOVX   @DPTR,A
        INC    DPTR
        MOV    A,R4
        MOVX   @DPTR,A
        INC    DPTR
        MOV    A,R6
        MOVX   @DPTR,A
        INC    DPTR
        MOVX   @DPTR,A
chs_cbw_done:
        LJMP   cbw_prefilter

; R2:R3:R4 /= R5, A = remainder
chs_div24:
        MOV    R0,#24
        CLR    A
chs_div24_bit:
        CLR    C
        XCH    A,R4
        RLC    A
        XCH    A,R4
        XCH    A,R3
        RLC    A
        XCH    A,R3
        XCH    A,R2
        RLC    A
        XCH    A,R2
        RLC    A
        CLR    C
        SUBB   A,R5
        JNC    chs_div24_one
        ADD    A,R5
        SJMP   chs_div24_next
chs_div24_one:
        INC    R4
chs_div24_next:
        DJNZ   R0,chs_div24_bit
        RET

; IDE drive, ATA PASS-THROUGH(12/16): without data or PIO data-in of
; count x 512 bytes, handled by ide_nondata and ide_pio_in (via
; cbw_prefilter). Anything else can hang the IDE bus and is rejected.
; A 16-byte CDB is turned into the 12-byte layout.
chs_sat_filter:
        MOV    DPTR,#X_CBW_CDB
        MOVX   A,@DPTR
        CJNE   A,#85h,chs_sat_12
        ACALL  chs_sat16
        JC     chs_sat_reject
        SJMP   chs_sat_check
chs_sat_12:
        CJNE   A,#0A1h,chs_sat_ret
chs_sat_check:
        MOV    DPTR,#X_CBW_CDB + 1
        MOVX   A,@DPTR
        ANL    A,#1Eh                   ; protocol
        MOV    R6,#0                    ; non-data: no bytes
        CJNE   A,#3 SHL 1,chs_sat_pio
        SJMP   chs_sat_len
chs_sat_pio:
        CJNE   A,#4 SHL 1,chs_sat_reject
        MOV    DPTR,#X_CBW_CDB + 4      ; count
        MOVX   A,@DPTR
        JZ     chs_sat_reject
        MOV    R6,A
chs_sat_len:
        ; CBW data length (LE at 808h) must be count x 512
        MOV    DPTR,#X_BUF + 8
        MOVX   A,@DPTR
        JNZ    chs_sat_reject
        INC    DPTR
        MOV    A,R6
        ADD    A,R6
        MOV    R5,A
        MOVX   A,@DPTR
        XRL    A,R5
        JNZ    chs_sat_reject
        INC    DPTR
        CLR    A
        RLC    A
        MOV    R5,A
        MOVX   A,@DPTR
        XRL    A,R5
        JNZ    chs_sat_reject
        INC    DPTR
        MOVX   A,@DPTR
        JNZ    chs_sat_reject
        MOV    A,R6
        JZ     chs_sat_ret
        MOV    DPTR,#X_CBW_FLAGS
        MOVX   A,@DPTR
        JB     ACC.7,chs_sat_ret        ; PIO data-in needs a data-in CBW
chs_sat_reject:
        MOV    DPTR,#X_CBW_CDB
        MOV    A,#0FFh                  ; unknown opcode, the ROM fails it
        MOVX   @DPTR,A
chs_sat_ret:
        RET

; ATA PASS-THROUGH(16): with the extend bit, write its HOB registers
; (features, count, LBA 24..47) to the drive now; the command's own register
; writes then make them the "previous" values a 48-bit command uses. Then
; rewrite the CDB as ATA PASS-THROUGH(12). C = 1: more than 255 sectors
chs_sat16:
        MOV    DPTR,#X_CBW_CDB + 5      ; count 15..8
        MOVX   A,@DPTR
        SETB   C
        JNZ    chs_sat_ret
        MOV    DPL,#LOW (X_CBW_CDB + 1)
        MOVX   A,@DPTR
        JNB    ACC.0,chs_sat16_cdb
        MOV    R2,#3                    ; CDB 3, 5, 7, 9, 11
        MOV    R3,#LOW (TASKFILE + 1)
chs_sat16_hob:
        MOV    A,R2
        ADD    A,#LOW X_CBW_CDB
        MOV    DPL,A
        MOV    DPH,#HIGH X_CBW_CDB
        MOVX   A,@DPTR
        MOV    DPL,R3
        MOV    DPH,#HIGH TASKFILE
        MOVX   @DPTR,A
        INC    R2
        INC    R2
        INC    R3
        CJNE   R3,#LOW (TASKFILE + 6),chs_sat16_hob
        ACALL  chs_select
        MOV    R7,#3Eh                  ; 8001h..8005h
        LCALL  rom_pata_issue_taskfile
chs_sat16_cdb:
        ; in place, every byte moves down: A1, 1, 2, 4, 6, 8, 10, 12, 13, 14, 0, 15
        MOV    R3,#3
chs_sat16_byte:
        MOV    A,R3
        ADD    A,#LOW (chs_sat16_map - 3 - ($ + 3))
        MOVC   A,@A+PC
        ADD    A,#LOW X_CBW_CDB
        MOV    DPL,A
        MOV    DPH,#HIGH X_CBW_CDB
        MOVX   A,@DPTR
        MOV    R6,A
        MOV    A,R3
        ADD    A,#LOW X_CBW_CDB
        MOV    DPL,A
        MOV    A,R6
        MOVX   @DPTR,A
        INC    R3
        CJNE   R3,#12,chs_sat16_byte
        MOV    DPL,#LOW (X_CBW_CDB + 10)
        CLR    A
        MOVX   @DPTR,A
        ; the extend bit stays in byte 1 (reserved in the 12-byte form) for ide_check_cond
        MOV    DPL,#LOW X_CBW_CDB
        MOV    A,#0A1h
        MOVX   @DPTR,A
        CLR    C
        RET

chs_sat16_map:
        DB     4, 6, 8, 10, 12, 13, 14, 10, 15  ; sources for bytes 3..11, 10 is cleared after

; Select drive chs_dev with its device register value
chs_select:
        MOV    A,chs_dev
        ADD    A,#LOW DEV_SELECT
        MOV    DPL,A
        MOV    DPH,#HIGH DEV_SELECT
        MOVX   A,@DPTR
        MOV    R7,A
        LJMP   rom_ide_select_device

;------------------------------------------------------------------------------
; ATA status return
;------------------------------------------------------------------------------

; REQUEST SENSE after an ATA PASS-THROUGH with CK_COND (e.g. SMART RETURN
; STATUS) or an IDE error: descriptor format sense with the ATA Status Return
; descriptor (hdparm accepts no other, and only it has room for the 48-bit
; registers). RECOVERED ERROR (ABORTED COMMAND on ERR), 00/1D: ATA
; information available. ata_ret bit 7: 48-bit command, set EXTEND.
SENSE_LEN       EQU 22

ata_request_sense:
        MOV    A,ata_ret
        MOV    R4,A
        MOV    R2,#HIGH 9030h           ; 1: SATA D2H FIS
        JNB    ACC.1,ata_sense_sata
        MOV    R2,#HIGH IDE_REGS        ; 2: IDE registers saved by ide_check_cond
ata_sense_sata:
        MOV    ata_ret,#0
        LCALL  parse_cbw
        MOV    DPTR,#X_BUF
        MOV    A,#72h                   ; current, descriptor format
        MOVX   @DPTR,A
        MOV    R3,#0
ata_sense_byte:
        MOV    A,R3
        ADD    A,#LOW (ata_sense_map - ($ + 3))
        MOVC   A,@A+PC
        CJNE   A,#30h,ata_sense_cmp
ata_sense_cmp:
        JC     ata_sense_store          ; below 30h: constant
        MOV    DPL,A
        MOV    DPH,R2
        MOVX   A,@DPTR
ata_sense_store:
        MOV    B,A
        MOV    A,R3
        INC    A
        MOV    DPL,A
        MOV    DPH,#HIGH X_BUF
        MOV    A,B
        MOVX   @DPTR,A
        INC    R3
        CJNE   R3,#SENSE_LEN - 1,ata_sense_byte
        MOV    A,R4
        RL     A
        ANL    A,#01h
        MOV    DPTR,#X_BUF + 10         ; EXTEND
        MOVX   @DPTR,A
        MOV    DPL,#LOW (X_BUF + 21)    ; status
        MOVX   A,@DPTR
        JNB    ACC.0,ata_sense_send
        MOV    DPL,#LOW (X_BUF + 1)
        MOV    A,#0Bh                   ; ERR: ABORTED COMMAND
        MOVX   @DPTR,A
ata_sense_send:
        ; the CBW length, at most all of it; the ROM's own send stops at 18
        MOV    A,cbw_len_b3
        ORL    A,cbw_len_b2
        ORL    A,cbw_len_b1
        JNZ    ata_sense_all
        MOV    A,cbw_len_b0
        CJNE   A,#SENSE_LEN,$+3
        JC     ata_sense_len
ata_sense_all:
        MOV    A,#SENSE_LEN
ata_sense_len:
        MOV    v56,A
        LCALL  rom_sense_send_v56
        LCALL  rom_sense_clear
        LJMP   csw_next_state

; Sense bytes 1..21: constants, or offset n of the D2H FIS (9030h) or its
; IDE copy (IDE_REGS)
ata_sense_map:
        DB     01h, 0, 1Dh, 0, 0, 0     ; RECOVERED ERROR, ASC/ASCQ
        DB     0Eh                      ; additional length
        DB     09h, 0Ch, 0              ; ATA Status Return, its length, EXTEND
        DB     33h, 3Dh, 3Ch            ; error, count 15..8, 7..0
        DB     38h, 34h, 39h, 35h       ; LBA 31..24, 7..0, 39..32, 15..8
        DB     3Ah, 36h                 ; LBA 47..40, 23..16
        DB     37h, 32h                 ; device, status

;------------------------------------------------------------------------------
; ATA pass-through on IDE
;------------------------------------------------------------------------------

; Without data (12-byte layout by now): send the taskfile, wait up to 35 s.
; CHECK CONDITION with the registers on CK_COND or ERR.
ide_nondata:
        ACALL  ide_issue
        MOV    A,R7
        RRC    A                        ; C = ERR
        MOV    A,cdb2
        ANL    A,#20h                   ; CK_COND
        JC     ide_nondata_check
        JNZ    ide_nondata_check
        LCALL  rom_sense_clear
        SJMP   ide_nondata_done
ide_nondata_check:
        ACALL  ide_check_cond
ide_nondata_done:
        LCALL  rom_residue_zero
        LJMP   csw_next_state

; PIO data-in (12-byte layout, length checked): set up like the ROM's
; pass-through, but with the CDB's sector count, the ROM always sends 1.
; The main loop then moves 512 bytes per DRQ (pt_next_block).
ide_pio_in:
        CLR    dev_flags.5
        LCALL  rom_pio_flags_clear      ; R4..R7 = CBW length
        LCALL  rom_st32_residue
        MOV    DPTR,#0210h
        LCALL  rom_c_lstxdata
        MOV    DPTR,#1705h
        MOVX   A,@DPTR
        ANL    A,#0DFh                  ; 28-bit
        ORL    A,#80h                   ; ATA pass-through
        MOVX   @DPTR,A
        MOV    A,chs_dev
        INC    A
        RL     A
        MOV    R0,#94h
        MOV    @R0,A                    ; 2: IDE master, 4: slave
        ACALL  ide_issue
        MOV    A,R7
        RRC    A
        JC     ide_pio_fail             ; ERR
        JNB    ACC.2,ide_pio_fail       ; no DRQ
        LCALL  rom_cbw_len_r4r7
        MOV    v6A,#80h                 ; drive to host
        MOV    v6B,#1
        LCALL  rom_dma_pata_setup       ; USB DMA of the whole length
        CLR    A
        MOV    R4,A
        MOV    R5,A
        MOV    R7,A
        MOV    R6,#02h
        MOV    DPTR,#X_XFER_DONE        ; 512 bytes per block
        LCALL  rom_c_lstxdata
        INC    DPTR
        MOV    R6,A
        INC    A
        MOV    R7,A
        LCALL  rom_c_lstxdata           ; X_XFER_LEN: 1 sector
        MOV    R6,#02h
        DEC    R7
        LCALL  rom_pata_rw_set_count    ; engine: 512 bytes
        LJMP   rom_cmd_state_2

; Error before or during PIO data-in: registers as sense, the host clears
; the bulk-in halt and then reads the CSW
pt_fail:
        LCALL  pata_dma_abort_all
        LCALL  residue_sub_xfer
ide_pio_fail:
        ACALL  ide_check_cond
        LCALL  rom_halt_bulk_in
        LJMP   csw_next_state

; Taskfile from the CDB (12-byte layout) to drive chs_dev, then wait up to
; 35 s for BSY to clear. R7 = status
ide_issue:
        MOV    DPTR,#TASKFILE
        MOV    R0,#cdb9                 ; command
        ACALL  ide_tf_byte
        MOV    R0,#cdb3                 ; features, count, LBA 0..2
ide_issue_tf:
        ACALL  ide_tf_byte
        INC    R0
        CJNE   R0,#cdb8,ide_issue_tf
        MOV    A,chs_dev
        SWAP   A
        ORL    A,#0A0h
        MOV    R3,A
        MOV    A,cdb8
        ANL    A,#4Fh
        ORL    A,R3
        MOVX   @DPTR,A                  ; device
        ACALL  chs_select
        MOV    R7,#0FEh                 ; 8001h..8007h
        LCALL  rom_pata_issue_taskfile
        LJMP   rom_ide_wait

; @DPTR++ = @R0
ide_tf_byte:
        MOV    A,@R0
        MOVX   @DPTR,A
        INC    DPTR
        RET

; Keep 8001h..8007h at IDE_REGS for ata_request_sense, CHECK CONDITION
ide_check_cond:
        MOV    R7,#0FEh
        LCALL  rom_ide_read_regs
        MOV    R3,#1
        MOV    R2,#7
        ACALL  ide_copy_regs
        MOV    DPTR,#IDE_REGS + 38h     ; HOB 0 for a 28-bit command
        CLR    A
        MOVX   @DPTR,A
        INC    DPTR
        MOVX   @DPTR,A
        INC    DPTR
        MOVX   @DPTR,A
        MOV    DPL,#LOW (IDE_REGS + 3Dh)
        MOVX   @DPTR,A
        MOV    ata_ret,#2
        MOV    A,cdb1
        JNB    ACC.0,ide_check_done     ; extend bit, kept by chs_sat16
        MOV    A,#80h                   ; device control HOB: read the previous values
        ACALL  ide_devctl
        MOV    R7,#3Ch                  ; 8002h..8005h
        LCALL  rom_ide_read_regs
        MOV    R3,#10
        MOV    R2,#4
        ACALL  ide_copy_regs
        CLR    A
        ACALL  ide_devctl
        MOV    ata_ret,#82h
ide_check_done:
        MOV    A,#1
        MOV    DPTR,#X_SENSE_CODE
        MOVX   @DPTR,A
        RET

; Device control register = A
ide_devctl:
        MOV    DPTR,#8008h
        MOVX   @DPTR,A
        MOV    R7,#01h
        LJMP   rom_ide_write_regs

; R2 registers from map entry R3 on: IDE_REGS + map = [8000h + (R3 and 7)]
ide_copy_regs:
        MOV    A,R3
        ANL    A,#07h
        MOV    DPL,A
        MOV    DPH,#80h
        MOVX   A,@DPTR
        MOV    R6,A
        MOV    A,R3
        ADD    A,#LOW (ide_reg_map - 1 - ($ + 3))
        MOVC   A,@A+PC
        MOV    DPL,A
        MOV    DPH,#HIGH IDE_REGS
        MOV    A,R6
        MOVX   @DPTR,A
        INC    R3
        DJNZ   R2,ide_copy_regs
        RET

; D2H FIS offsets for 1..7 = 8001h..8007h: error, count, LBA 0..2, device,
; status; 10..13 = 8002h..8005h with HOB: count 15..8, LBA 24..47
ide_reg_map:
        DB     33h, 3Ch, 34h, 35h, 36h, 37h, 32h
        DB     0, 0
        DB     3Dh, 38h, 39h, 3Ah

; PIO data-in pass-through with more sectors to come: wait for the drive's
; next DRQ and let the engine move 512 more bytes. C = 1: error or no DRQ
pt_next_block:
        LCALL  rom_ide_wait
        MOV    A,R7
        RRC    A                        ; C = ERR
        JC     pt_next_ret
        JNB    ACC.2,pt_next_fail       ; DRQ
        MOV    DPTR,#X_XFER_DONE
        LCALL  rom_ld32_dptr_a
        MOV    R7,A
        LCALL  rom_pata_rw_set_count
        CLR    C
pt_next_ret:
        RET
pt_next_fail:
        SETB   C
        RET

;------------------------------------------------------------------------------
; Read/write
;------------------------------------------------------------------------------

; Replaces rom_pata_rw_lba28 in the DMA path: wait for DRQ between the
; READ MULTIPLE commands of one transfer
chs_rw_dma:
        MOV    chs_sel,#0
chs_rw_dma_wait:
        LCALL  rom_ide_wait
        MOV    A,R7
        JB     ACC.0,chs_rw_dma_err
        JB     ACC.3,chs_rw             ; DRQ
        MOV    A,chs_more
        JZ     chs_rw
        DJNZ   chs_retry,chs_rw_dma_wait
        DJNZ   chs_sel,chs_rw_dma_wait
chs_rw_dma_err:
        MOV    chs_err,#1
        MOV    chs_more,#0
        SJMP   chs_rw

; Replaces rom_ide_wait_not_busy after a DMA transfer: report a saved error
chs_wait_status:
        LCALL  rom_ide_wait_not_busy
        MOV    A,R7
        ORL    A,chs_err
        MOV    R7,A
        MOV    chs_err,#0
        RET

; Replaces rom_pata_rw_lba28 in the PIO path
chs_rw_pio:
        CLR    A
        MOV    chs_err,A
        MOV    chs_more,A

; The ROM advances the address as an LBA, carry the sector into head and
; cylinder for a CHS drive
chs_rw:
        MOV    A,chs_spt
        JZ     chs_rw_rom
        MOV    DPTR,#020Fh              ; sector
        MOVX   A,@DPTR
chs_rw_carry:
        MOV    B,A
        SETB   C
        SUBB   A,chs_spt
        JC     chs_rw_carried
        INC    A
        MOV    B,A
        MOV    DPTR,#020Ch              ; head
        MOVX   A,@DPTR
        INC    A
        CJNE   A,chs_heads,chs_rw_head
        CLR    A
        MOVX   @DPTR,A
        MOV    DPTR,#020Eh              ; cylinder low
        MOVX   A,@DPTR
        INC    A
        MOVX   @DPTR,A
        JNZ    chs_rw_next_sector
        MOV    DPTR,#020Dh              ; cylinder high
        MOVX   A,@DPTR
        INC    A
chs_rw_head:
        MOVX   @DPTR,A
chs_rw_next_sector:
        MOV    A,B
        SJMP   chs_rw_carry
chs_rw_carried:
        MOV    DPTR,#020Fh
        MOV    A,B
        MOVX   @DPTR,A
        MOV    A,chs_more
        JZ     chs_rw_first
        DEC    chs_more
        MOV    DPTR,#X_XFER_DONE
        LCALL  rom_ld32_dptr_a
        MOV    R7,A
        LJMP   rom_pata_rw_set_count

chs_rw_rom:
        LJMP   rom_pata_rw_lba28

; Reads in block mode: one READ MULTIPLE per block size instead of the
; ROM's single-block commands
chs_rw_first:
        MOV    A,cbw_flags
        JNB    ACC.7,chs_rw_rom
        MOV    DPTR,#X_RESIDUE + 1
        MOVX   A,@DPTR
        MOV    R7,#7Fh
        JNZ    chs_rw_sectors
        INC    DPTR
        MOVX   A,@DPTR
        CLR    C
        RRC    A
        MOV    R7,A                     ; sectors left
chs_rw_sectors:
        ACALL  chs_entry_ptrs
        MOVX   A,@DPTR
        JNB    ACC.7,chs_rw_rom         ; block mode off
        INC    DPTR
        INC    DPTR
        MOVX   A,@DPTR
        MOV    chs_block,A
        MOV    B,A
        MOV    A,R7
        DIV    AB
        JZ     chs_rw_rom
        DEC    A
        JZ     chs_rw_rom
        MOV    chs_more,A
        MOV    A,R7
        SUBB   A,B
        MOVX   @DPTR,A
        MOV    DPTR,#8028h
        MOV    A,#01h
        MOVX   @DPTR,A
        LCALL  rom_pata_rw_lba28
        LCALL  rom_pata_dma_off
        ACALL  chs_entry_ptrs
        INC    DPTR
        INC    DPTR
        MOV    A,chs_block
        MOVX   @DPTR,A
        MOV    v6A,A
        ADD    A,chs_block
        MOV    v65,A
        LJMP   rom_pata_rw_store_len
