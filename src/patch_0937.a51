; Innostor IS611 firmware overlay 09.37 (611ExFW_09_37.BIN), rebuilt as source.
; Assembles byte-identical to the official image.
;
; The mask ROM calls slot n through the big-endian vector at F000h+2n when
; bit n of the hook mask (settings AEh:AFh, copied from the footer) is set.
; Labels L_xxxx keep the original address for cross-reference with the IDB.

$INCLUDE(is611.inc)

SLOT_STORAGE_INIT       EQU 2   ; 'StorageInit'
SLOT_POWER_MODE         EQU 13  ; 'GetDescBos'
SLOT_GPIO_LED           EQU 14  ; 'SetU1U2at'
SLOT_MAIN_LOOP          EQU 15  ; 'SCSI_ReadToc'

HOOKS   EQU (1 SHL SLOT_STORAGE_INIT) OR (1 SHL SLOT_POWER_MODE) OR (1 SHL SLOT_GPIO_LED) OR (1 SHL SLOT_MAIN_LOOP)

VER_HI  EQU 09h
VER_LO  EQU 37h

        ORG     0F000h
        DW      0, 0, storage_init, 0, 0, 0, 0, 0
        DW      0, 0, 0, 0, 0, power_mode_set, gpio_led_stub, main_loop

; Hook 15: replaces the whole ROM main loop
main_loop:
        POP    PSW
        CLR    A
        CLR    A
        MOV    DPTR,#X_GEN1_LATCH0
        MOVX   @DPTR,A
        INC    DPTR
        MOVX   @DPTR,A
        MOV    DPTR,#X_GPIO180
        MOVX   A,@DPTR
        ANL    A,#0BFh
        MOVX   @DPTR,A
        MOV    DPTR,#0105h
        MOVX   A,@DPTR
        ORL    A,#80h
        MOVX   @DPTR,A
        CLR    A
        MOV    v53,A
L_F03B:
        MOV    R7,v53
        MOV    A,R7
        ADD    A,#25h
        MOV    R7,A
        CLR    A
        RLC    A
        MOV    R6,A
        CLR    A
        MOV    R4,A
        MOV    R5,A
        LCALL  rom_flash_read_byte
        MOV    R6,v53
        MOV    A,#0A5h
        ADD    A,R6
        MOV    DPL,A
        CLR    A
        ADDC   A,#01h
        MOV    DPH,A
        MOV    A,R7
        MOVX   @DPTR,A
        INC    v53
        MOV    A,v53
        CLR    C
        SUBB   A,#08h
        JC     L_F03B
        LCALL  drive_init
        MOV    A,dev_flags
        JNB    ACC.0,L_F080
        LCALL  rom_pata_any_drive
        MOV    A,R7
        JNZ    L_F080
        MOV    DPTR,#X_IDLE_LIMIT
        LCALL  ld32_dptr
        MOV    R0,#01h
        LCALL  c_lshl
        MOV    DPTR,#X_IDLE_LIMIT
        LCALL  c_lstxdata
L_F080:
        MOV    R7,#08h
        LCALL  power_mode_set
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        JNB    ACC.1,L_F092
        MOV    DPTR,#0402h
        MOV    A,#40h
        MOVX   @DPTR,A
L_F092:
        LCALL  rom_pata_any_drive
        MOV    A,R7
        JZ     L_F09B
        ORL    dev_flags,#01h
L_F09B:
        MOV    DPTR,#0503h
        MOVX   A,@DPTR
        ANL    A,#7Fh
        MOVX   @DPTR,A
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        ORL    A,#20h
        MOVX   @DPTR,A
L_F0A9:
        MOV    A,usb_evt
        JNB    ACC.1,L_F0B4
        LCALL  usb_bus_reset
        LJMP   L_F14A
L_F0B4:
        MOV    A,usb_evt
        JB     ACC.3,L_F0BE
        MOV    A,usb_evt
        JNB    ACC.5,L_F0F5
L_F0BE:
        MOV    A,usb_evt
        JNB    ACC.3,L_F0CA
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        JNB    ACC.7,L_F0D6
L_F0CA:
        MOV    A,usb_evt
        JNB    ACC.5,L_F0DF
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        JNB    ACC.7,L_F0DF
L_F0D6:
        LCALL  usb_suspend
        LCALL  rom_usb_resume
        ORL    opt_flags,#10h
L_F0DF:
        ANL    usb_evt,#0F7h
        ANL    usb_evt,#0DFh
        MOV    DPTR,#0418h
        MOVX   A,@DPTR
        ANL    A,#0FBh
        MOVX   @DPTR,A
        MOV    DPTR,#0518h
        MOVX   A,@DPTR
        ANL    A,#0FBh
        MOVX   @DPTR,A
        SJMP   L_F14A
L_F0F5:
        MOV    A,usb_evt
        JNB    ACC.0,L_F14A
        ANL    usb_evt,#0FEh
        MOV    DPTR,#0405h
        MOVX   A,@DPTR
        ANL    A,#0FEh
        MOVX   @DPTR,A
        LCALL  rom_usb_setup_dispatch
        MOV    A,dev_flags
        JNB    ACC.0,L_F125
        MOV    R0,#81h
        MOV    A,@R0
        JNZ    L_F125
        INC    R0
        MOV    A,@R0
        CJNE   A,#09h,L_F125
        INC    R0
        MOV    A,@R0
        JNZ    L_F125
        MOV    R7,#01h
        LCALL  flush_all_drives
        MOV    R0,#92h
        MOV    A,@R0
        ORL    A,#10h
        MOV    @R0,A
L_F125:
        MOV    A,sys_flags
        JNB    ACC.0,L_F14A
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        MOV    DPTR,#X_GPIO180
        JNB    ACC.7,L_F140
        MOVX   A,@DPTR
        ORL    A,#40h
        MOVX   @DPTR,A
        MOV    R0,#93h
        MOV    A,@R0
        ORL    A,#04h
        MOV    @R0,A
        SJMP   L_F14A
L_F140:
        MOVX   A,@DPTR
        ANL    A,#0BFh
        MOVX   @DPTR,A
        MOV    R0,#93h
        MOV    A,@R0
        ANL    A,#0FBh
        MOV    @R0,A
L_F14A:
        MOV    DPTR,#X_CMD_STATE
        MOVX   A,@DPTR
        DEC    A
        JNZ    L_F154
        LJMP   L_F1DC
L_F154:
        DEC    A
        JNZ    L_F15A
        LJMP   L_F1F9
L_F15A:
        DEC    A
        JNZ    L_F160
        LJMP   L_F348
L_F160:
        ADD    A,#0FEh
        JNZ    L_F167
        LJMP   L_F3BC
L_F167:
        ADD    A,#05h
        JZ     L_F16E
        LJMP   L_F3E7
L_F16E:
        MOV    A,usb_evt
        JB     ACC.4,L_F176
        LJMP   L_F3E7
L_F176:
        ANL    usb_evt,#0EFh
        MOV    A,opt_flags
        JNB    ACC.4,L_F190
        CLR    A
        MOV    DMA_LEN3,A
        MOV    DMA_LEN2,A
        MOV    DMA_LEN1,A
        MOV    DMA_LEN0,#1Fh
        MOV    DMA_CH,#31h
        LCALL  rom_5BED
        SJMP   L_F198
L_F190:
        ORL    DMA_CTRL,#80h
L_F193:
        MOV    A,DMA_CTRL
        JB     ACC.7,L_F193
L_F198:
        MOV    A,DMA_STAT
        ANL    A,#0C0h
        JZ     L_F1BF
        ORL    sys_flags,#08h
        ORL    hw_flags,#20h
        ORL    SFR_F1,#01h
        LCALL  csw_ptr
        MOV    A,#08h
        MOVX   @DPTR,A
        MOV    A,#12h
        ADD    A,R7
        LCALL  dptr_r6_a
        MOVX   A,@DPTR
        ANL    A,#0FEh
        MOVX   @DPTR,A
        MOV    DPTR,#X_CMD_STATE
        MOV    A,#05h
        MOVX   @DPTR,A
        SJMP   L_F1D6
L_F1BF:
        LCALL  cbw_prefilter
        MOV    A,DMA_STAT
        JNB    ACC.4,L_F1D6
        MOV    A,DMA_STAT
        JB     ACC.5,L_F1D6
        MOV    DPTR,#0281h
        MOVX   A,@DPTR
        JNB    ACC.6,L_F1D6
        LCALL  wake_after_standby
L_F1D6:
        ANL    opt_flags,#0EFh
        LJMP   L_F3E7
L_F1DC:
        LCALL  csw_ptr
        MOVX   A,@DPTR
        JNB    ACC.3,L_F1E6
        LJMP   L_F3E7
L_F1E6:
        MOV    A,#63h
        ADD    A,R7
        LCALL  dptr_r6_a
        MOVX   A,@DPTR
        JNB    ACC.3,L_F1F3
        LJMP   L_F3E7
L_F1F3:
        CLR    A
        MOV    csw_status,A
        LJMP   L_F2FC
L_F1F9:
        MOV    R0,#94h
        MOV    A,@R0
        MOV    R7,A
        JNB    ACC.4,L_F23A
        JNB    ACC.0,L_F208
        LCALL  rom_sata_data_phase
        SJMP   L_F212
L_F208:
        MOV    R0,#94h
        MOV    A,@R0
        ANL    A,#06h
        JZ     L_F212
        LCALL  rom_pata_data_phase
L_F212:
        MOV    DPTR,#X_CMD_STATE
        MOVX   A,@DPTR
        XRL    A,#03h
        JZ     L_F21D
        LJMP   L_F3E7
L_F21D:
        LCALL  ld32b_residue
        SETB   C
        LCALL  c_ulcmp
        JNC    L_F229
        LJMP   L_F3E7
L_F229:
        MOV    A,cbw_flags
        JB     ACC.7,L_F231
        LJMP   L_F3E7
L_F231:
        LCALL  rom_h_6B27
        MOV    DPTR,#X_CMD_STATE
        LJMP   L_F32F
L_F23A:
        MOV    R0,#94h
        MOV    A,@R0
        JNB    ACC.0,L_F282
        MOV    DPTR,#X_SATA_BUSY
        MOVX   A,@DPTR
        JZ     L_F249
        LJMP   L_F33B
L_F249:
        MOV    A,dev_flags
        JB     ACC.5,L_F255
        MOV    DPTR,#9032h
        MOVX   A,@DPTR
        JNB    ACC.0,L_F264
L_F255:
        MOV    R7,#01h
        LCALL  sata_comreset
        LCALL  rom_sata_rw_complete
        MOV    R7,#08h
        LCALL  power_mode_set
        SJMP   L_F273
L_F264:
        MOV    DPTR,#X_RESIDUE
        LCALL  c_lstkxdata
        DB      00h,00h,00h,00h
        CLR    A
        MOV    DPTR,#X_SENSE_CODE
        MOVX   @DPTR,A
L_F273:
        LCALL  rom_usb_ep_halted
        MOV    A,R7
        MOV    DPTR,#X_CMD_STATE
        JZ     L_F27F
        LJMP   L_F32F
L_F27F:
        LJMP   L_F335
L_F282:
        MOV    DPTR,#8000h
        MOVX   A,@DPTR
        JB     ACC.7,L_F301
        MOV    DPTR,#8022h
        MOVX   A,@DPTR
        JNB    ACC.0,L_F293
        LJMP   L_F3E7
L_F293:
        MOV    A,DMA_CH
        JZ     L_F2C9
        LCALL  ld32_residue
        MOV    A,R4
        ORL    A,R5
        ORL    A,R6
        ORL    A,R7
        JNZ    L_F2A3
        LJMP   L_F3E7
L_F2A3:
        MOV    DPTR,#1705h
        MOVX   A,@DPTR
        JNB    ACC.7,L_F2B1
        CLR    A
        MOV    R7,A
        LCALL  rom_pata_rw_cmd
        SJMP   L_F2B4
L_F2B1:
        LCALL  rom_pata_rw_lba28
L_F2B4:
        LCALL  residue_sub_xfer
        MOV    A,R4
        ORL    A,R5
        ORL    A,R6
        ORL    A,R7
        JNZ    L_F2C0
        LJMP   L_F3E7
L_F2C0:
        LCALL  ld32_xferlen
        LCALL  rom_advance_lba
        LJMP   L_F3E7
L_F2C9:
        LCALL  ide_wait_args
        LCALL  rom_ide_wait_not_busy
        MOV    v53,R7
        MOV    A,v53
        JNB    ACC.0,L_F2E1
        LCALL  pata_dma_abort_all
        MOV    DPTR,#X_SENSE_CODE
        MOV    A,#09h
        MOVX   @DPTR,A
        SJMP   L_F2FC
L_F2E1:
        MOV    R7,cur_dev
        LCALL  rom_pata_dev_flag2
        MOV    A,R7
        JZ     L_F2F7
        CLR    A
        MOV    R5,A
        MOV    R7,cur_dev
        LCALL  rom_pata_dev_flags_update_a
        MOV    R5,#01h
        MOV    R7,cur_dev
        LCALL  rom_pata_dev_flags_update_b
L_F2F7:
        CLR    A
        MOV    DPTR,#X_SENSE_CODE
        MOVX   @DPTR,A
L_F2FC:
        MOV    DPTR,#X_CMD_STATE
        SJMP   L_F335
L_F301:
        MOV    DPTR,#8031h
        MOVX   A,@DPTR
        JB     ACC.7,L_F30F
        MOV    DPTR,#1706h
        MOVX   A,@DPTR
        JNB    ACC.0,L_F33B
L_F30F:
        MOV    DPTR,#1706h
        MOVX   A,@DPTR
        ANL    A,#0FEh
        MOVX   @DPTR,A
        MOV    DPTR,#8000h
        MOVX   A,@DPTR
        ANL    A,#7Fh
        MOVX   @DPTR,A
        LCALL  pata_pio_data_phase
        MOV    A,R7
        JZ     L_F326
        LJMP   L_F3E7
L_F326:
        LCALL  rom_usb_ep_halted
        MOV    A,R7
        MOV    DPTR,#X_CMD_STATE
        JZ     L_F335
L_F32F:
        MOV    A,#01h
        MOVX   @DPTR,A
        LJMP   L_F3E7
L_F335:
        MOV    A,#03h
        MOVX   @DPTR,A
        LJMP   L_F3E7
L_F33B:
        MOV    DPTR,#X_IDLE_COUNT
        LCALL  c_lstkxdata
        DB      00h,00h,00h,00h
        LJMP   L_F3E7
L_F348:
        MOV    csw_status,#01h
        MOV    DPTR,#X_SENSE_CODE
        MOVX   A,@DPTR
        ADD    A,#0FEh
        JZ     L_F36E
        DEC    A
        JZ     L_F376
        DEC    A
        JZ     L_F37E
        DEC    A
        JZ     L_F386
        ADD    A,#0FCh
        JZ     L_F38E
        ADD    A,#0F7h
        JZ     L_F396
        ADD    A,#11h
        JNZ    L_F39B
        CLR    A
        MOV    R3,A
        MOV    R5,#24h
        SJMP   L_F372
L_F36E:
        CLR    A
        MOV    R3,A
        MOV    R5,#20h
L_F372:
        MOV    R7,#05h
        SJMP   L_F3A1
L_F376:
        CLR    A
        MOV    R3,A
        MOV    R5,#3Ah
        MOV    R7,#02h
        SJMP   L_F3A1
L_F37E:
        CLR    A
        MOV    R3,A
        MOV    R5,#4Bh
        MOV    R7,#04h
        SJMP   L_F3A1
L_F386:
        CLR    A
        MOV    R3,A
        MOV    R5,#12h
        MOV    R7,#03h
        SJMP   L_F3A1
L_F38E:
        MOV    R3,#03h
        MOV    R5,#08h
        MOV    R7,#04h
        SJMP   L_F3A1
L_F396:
        MOV    csw_status,#02h
        SJMP   L_F3A4
L_F39B:
        CLR    A
        MOV    csw_status,A
        MOV    R3,A
        MOV    R5,A
        MOV    R7,A
L_F3A1:
        LCALL  rom_set_sense
L_F3A4:
        LCALL  rom_finish_cmd_send_csw
        CLR    A
        MOV    DPTR,#X_SENSE_CODE
        MOVX   @DPTR,A
        MOV    DPTR,#X_CMD_STATE
        MOVX   @DPTR,A
        MOV    DPTR,#0512h
        MOVX   A,@DPTR
        ANL    A,#0FEh
        MOVX   @DPTR,A
        MOV    DPTR,#0412h
        SJMP   L_F3E3
L_F3BC:
        MOV    A,sys_flags
        JB     ACC.3,L_F3C8
        CLR    A
        MOV    DPTR,#X_CMD_STATE
        MOVX   @DPTR,A
        SJMP   L_F3E7
L_F3C8:
        MOV    A,usb_evt
        JNB    ACC.4,L_F3E7
        ORL    DMA_CTRL,#80h
L_F3D0:
        MOV    A,DMA_CTRL
        JB     ACC.7,L_F3D0
        ANL    usb_evt,#0EFh
        MOV    R0,#8Dh
        MOV    A,@R0
        MOV    R6,A
        INC    R0
        MOV    A,@R0
        ADD    A,#12h
        LCALL  dptr_r6_a
L_F3E3:
        MOVX   A,@DPTR
        ANL    A,#0FEh
        MOVX   @DPTR,A
L_F3E7:
        MOV    DPTR,#0523h
        MOVX   A,@DPTR
        JNB    ACC.4,L_F401
        MOVX   A,@DPTR
        ORL    A,#10h
        MOVX   @DPTR,A
        MOV    A,dev_flags
        JNB    ACC.6,L_F3FA
        LCALL  rom_sata_link_reinit
L_F3FA:
        MOV    DPTR,#X_GPIO180
        MOVX   A,@DPTR
        ANL    A,#0BFh
        MOVX   @DPTR,A
L_F401:
        MOV    DPTR,#X_IDLE_LIMIT
        LCALL  ld32_dptr
        MOV    DPTR,#X_IDLE_COUNT
        LCALL  ld32b_dptr
        CLR    C
        LCALL  c_ulcmp
        JC     L_F44A
        MOV    A,dev_flags
        JB     ACC.6,L_F44A
        MOV    A,sys_flags
        JNB    ACC.0,L_F44A
        MOV    A,DMA_CH
        JNZ    L_F440
        MOV    R7,#01h
        LCALL  flush_all_drives
        MOV    A,R7
        JZ     L_F42C
        ORL    dev_flags,#40h
L_F42C:
        ORL    SFR_F1,#01h
        MOV    R0,#8Dh
        MOV    A,@R0
        MOV    R6,A
        INC    R0
        MOV    A,@R0
        ADD    A,#12h
        LCALL  dptr_r6_a
        MOVX   A,@DPTR
        ANL    A,#0FEh
        MOVX   @DPTR,A
        SJMP   L_F44A
L_F440:
        MOV    DPTR,#X_IDLE_COUNT
        LCALL  c_lstkxdata
        DB      00h,00h,00h,00h
L_F44A:
        MOV    A,dev_flags
        JNB    ACC.0,L_F469
        LCALL  det_state_xor5
        JZ     L_F469
        LCALL  sata_det
        JZ     L_F45C
        LJMP   L_F0A9
L_F45C:
        MOV    A,sys_flags
        JNB    ACC.0,L_F463
        SJMP   L_F476
L_F463:
        LCALL  drive_init
        LJMP   L_F0A9
L_F469:
        LCALL  sata_det
        JNZ    L_F471
        LJMP   L_F0A9
L_F471:
        MOV    A,sys_flags
        JNB    ACC.0,L_F47C
L_F476:
        LCALL  rom_usb_reconnect
        LJMP   L_F0A9
L_F47C:
        LCALL  drive_init
        LJMP   L_F0A9

; Replaces ROM pata_pio_data_phase (hook 12 default); R7=1 when done
pata_pio_data_phase:
        CLR    A
        MOV    v56,A
        MOV    DPTR,#8037h
        MOVX   A,@DPTR
        MOV    v57,A
        MOV    DPTR,#8036h
        MOVX   A,@DPTR
        MOV    v58,A
        MOV    DPTR,#8035h
        MOVX   A,@DPTR
        MOV    v59,A
        CLR    A
        MOV    v2D,A
        MOV    DPTR,#8025h
        MOVX   A,@DPTR
        MOV    v2E,A
        MOV    DPTR,#8024h
        MOVX   A,@DPTR
        MOV    v2F,A
        MOV    DPTR,#8023h
        MOVX   A,@DPTR
        MOV    v30,A
        CLR    A
        MOV    R7,A
        MOV    R6,A
        LCALL  rom_pata_dma_mode
        MOV    R3,#00h
        MOV    R2,#00h
        MOV    R1,#55h
        MOV    R7,cur_dev
        LCALL  rom_pata_dev_kind
        MOV    R7,v55
        MOV    A,R7
        MOV    B,#0Fh
        MUL    AB
        ADD    A,#07h
        MOV    R1,A
        MOV    A,#17h
        ADDC   A,B
        MOV    v5A,#01h
        MOV    v5B,A
        MOV    v5C,R1
        MOV    A,cbw_flags
        JB     ACC.7,L_F4DA
        LJMP   L_F5BD
L_F4DA:
        LCALL  ide_wait_args
        LCALL  rom_ide_wait_not_busy
        MOV    v54,R7
        MOV    A,v54
        JNB    ACC.0,L_F4F4
        LCALL  ide_read_error
        CJNE   A,#84h,L_F4F4
        MOV    R5,#01h
        MOV    R7,cur_dev
        LCALL  rom_pata_dev_flags_update_a
L_F4F4:
        MOV    A,v54
        JNB    ACC.0,L_F4FC
        LJMP   L_F5A6
L_F4FC:
        LCALL  cmp32_pio
        JNZ    L_F535
        LCALL  ld32b_residue
        CLR    C
        LCALL  c_ulcmp
        JNZ    L_F520
L_F50A:
        MOV    A,usb_evt
        JB     ACC.1,L_F513
        MOV    A,DMA_CH
        JNZ    L_F50A
L_F513:
        LCALL  clr_pio_err
        LCALL  c_lstkxdata
        DB      00h,00h,00h,00h
        LJMP   L_F650
L_F520:
        LCALL  rom_pata_rw_lba28
        LCALL  residue_sub_xfer
        MOV    A,R4
        ORL    A,R5
        ORL    A,R6
        ORL    A,R7
        JZ     L_F532
        LCALL  ld32_xferlen
        LCALL  rom_advance_lba
L_F532:
        MOV    R7,#01h
        RET
L_F535:
        CLR    A
        MOV    R7,A
        MOV    R6,A
        MOV    R5,A
        MOV    R4,A
        LCALL  cmp32_pio_r4r7
        JNZ    L_F564
        LCALL  pata_dma_abort_all
        LCALL  rom_h_6B27
        MOV    DPTR,#X_RESIDUE
        MOVX   A,@DPTR
        MOV    R4,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R5,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R6,A
        INC    DPTR
        MOVX   A,@DPTR
        ADD    A,v30
        MOV    R7,A
        MOV    A,R6
        ADDC   A,v2F
        MOV    R6,A
        MOV    A,R5
        ADDC   A,v2E
        MOV    R5,A
        MOV    A,R4
        ADDC   A,v2D
        MOV    R4,A
        LJMP   L_F5B7
L_F564:
        LCALL  cmp32_pio
        JNC    L_F590
        LCALL  short_delay
        LCALL  rom_wait_dma_done
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        JNB    ACC.7,L_F57B
        MOV    DPTR,#05A0h
        SJMP   L_F57E
L_F57B:
        MOV    DPTR,#04A0h
L_F57E:
        MOVX   A,@DPTR
        ORL    A,#08h
        MOVX   @DPTR,A
        LCALL  rom_usb_wait_ep_ready
        LCALL  rom_h_6B4B_x8028
        LCALL  residue_to_r0r3_sub
        LCALL  add32
        SJMP   L_F5B7
L_F590:
        LCALL  rom_h_6B4B_x8028
        LCALL  short_delay
        LCALL  rom_wait_dma_done
        MOV    DPTR,#X_RESIDUE
        LCALL  c_lstkxdata
        DB      00h,00h,00h,00h
        LJMP   L_F649
L_F5A6:
        MOV    R7,#02h
        LCALL  rom_ide_read_regs
        LCALL  pata_dma_abort_all
        LCALL  rom_h_6B27
        LCALL  residue_to_r0r3_sub
        LCALL  add32
L_F5B7:
        LCALL  st32_residue
        LJMP   L_F649
L_F5BD:
        LCALL  cmp32_pio
        JZ     L_F602
        LCALL  pata_dma_abort_all
        LCALL  residue_to_r0r3_sub
        LCALL  add32
        LCALL  st32_residue
        LCALL  sub32_pio
        CLR    A
        MOV    R3,A
        MOV    R2,#10h
        MOV    R1,A
        MOV    R0,A
        CLR    C
        LCALL  c_ulcmp
        JNC    L_F5DF
        SJMP   L_F5F5
L_F5DF:
        LCALL  sub32_pio
        CLR    A
        MOV    R3,A
        MOV    R2,#04h
        MOV    R1,A
        MOV    R0,A
        CLR    C
        LCALL  c_ulcmp
        JNC    L_F5F8
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        JB     ACC.7,L_F5F8
L_F5F5:
        LCALL  rom_h_6A81
L_F5F8:
        MOV    DPTR,#1706h
        MOVX   A,@DPTR
        ORL    A,#20h
        MOVX   @DPTR,A
        LJMP   L_F62A
L_F602:
        LCALL  ld32_residue
        MOV    A,R4
        ORL    A,R5
        ORL    A,R6
        ORL    A,R7
        JZ     L_F620
        LCALL  rom_pata_rw_lba28
        LCALL  residue_sub_xfer
        MOV    A,R4
        ORL    A,R5
        ORL    A,R6
        ORL    A,R7
        JZ     L_F61D
        LCALL  ld32_xferlen
        LCALL  rom_advance_lba
L_F61D:
        MOV    R7,#01h
        RET
L_F620:
        LCALL  clr_pio_err
        LCALL  c_lstkxdata
        DB      00h,00h,00h,00h
L_F62A:
        LCALL  ide_wait_args
        LCALL  rom_ide_wait_not_busy
        MOV    v54,R7
        MOV    A,v54
        JNB    ACC.0,L_F644
        LCALL  ide_read_error
        CJNE   A,#84h,L_F644
        MOV    R5,#01h
        MOV    R7,cur_dev
        LCALL  rom_pata_dev_flags_update_a
L_F644:
        MOV    A,v54
        JNB    ACC.0,L_F650
L_F649:
        MOV    DPTR,#1706h
        MOVX   A,@DPTR
        ORL    A,#20h
        MOVX   @DPTR,A
L_F650:
        MOV    DPTR,#1706h
        MOVX   A,@DPTR
        JNB    ACC.5,L_F663
        MOVX   A,@DPTR
        ANL    A,#0DFh
        MOVX   @DPTR,A
        MOV    DPTR,#X_SENSE_CODE
        MOV    A,#09h
        MOVX   @DPTR,A
        SJMP   L_F668
L_F663:
        CLR    A
        MOV    DPTR,#X_SENSE_CODE
        MOVX   @DPTR,A
L_F668:
        MOV    R7,#00h
        RET

; Latch IDE taskfile, A = error register
ide_read_error:
        MOV    R7,#02h
        LCALL  rom_ide_read_regs
        MOV    DPTR,#8001h
        MOVX   A,@DPTR
        RET

; COMRESET; R7!=0 (or 1737h.0 already set) forces SATA Gen1 until power off
sata_comreset:
        MOV    v5B,R7
        MOV    R7,#80h
        LCALL  power_mode_set
        CLR    A
        MOV    DPTR,#X_SATA_PHY
        MOVX   @DPTR,A
        MOV    DPTR,#0604h
        MOVX   A,@DPTR
        ORL    A,#01h
        MOVX   @DPTR,A
        MOV    R7,#0Ah
        MOV    R6,#00h
        LCALL  rom_delay_ms
        MOV    DPTR,#0607h
        MOV    A,#80h
        MOVX   @DPTR,A
        MOV    A,v5B
        JNZ    L_F6A0
        MOV    DPTR,#X_GEN1_LATCH
        MOVX   A,@DPTR
        JNB    ACC.0,L_F6B0
L_F6A0:
        MOV    DPTR,#X_SATA_SCTL
        MOVX   A,@DPTR
        ANL    A,#0Fh
        ORL    A,#10h
        MOVX   @DPTR,A
        MOV    DPTR,#X_GEN1_LATCH
        MOVX   A,@DPTR
        ORL    A,#01h
        MOVX   @DPTR,A
L_F6B0:
        MOV    DPTR,#X_SATA_PHY
        MOV    A,#13h
        MOVX   @DPTR,A
        MOV    R7,#1Eh
        MOV    R6,#00h
        LJMP   rom_delay_ms

; SATA detect, then PATA bus init
drive_init:
        CLR    A
        MOV    num_devices,A
        LCALL  storage_init
        LCALL  ide_nien_clear
        LJMP   rom_pata_bus_init

; IDENTIFY (R7=ECh) / IDENTIFY PACKET (A1h), 100 ms timeout; R7=AAh ok, 55h timeout
sata_identify:
        MOV    v5B,R7
        CLR    A
        MOV    v62,A
        MOV    v63,A
        MOV    v64,A
        MOV    v65,A
        MOV    v66,A
        MOV    R3,A
        MOV    R5,A
        MOV    R7,v5B
        LCALL  rom_sata_build_h2d_fis
        MOV    R7,#00h
        MOV    R6,#02h
        MOV    R5,#00h
        MOV    R4,#00h
        LCALL  rom_sata_set_xfer_len
        MOV    R5,#14h
        MOV    R7,#80h
        LCALL  rom_sata_start_cmd
        CLR    A
        MOV    DMA_LEN3,A
        MOV    DMA_LEN2,A
        MOV    DMA_LEN1,#02h
        MOV    DMA_LEN0,A
        MOV    DMA_CH,#41h
        MOV    v5C,#64h
L_F6FF:
        MOV    A,v5C
        JZ     L_F715
        MOV    DPTR,#X_SATA_BUSY
        MOVX   A,@DPTR
        JNB    ACC.0,L_F715
        DEC    v5C
        MOV    R7,#01h
        MOV    R6,#00h
        LCALL  rom_delay_ms
        SJMP   L_F6FF
L_F715:
        MOV    A,v5C
        JNZ    L_F71F
        LCALL  rom_wait_dma_done
        MOV    R7,#55h
        RET
L_F71F:
        MOV    A,dev_flags
        JB     ACC.4,L_F72D
        LCALL  rom_sata_parse_capacity
        LCALL  rom_build_inquiry_strings
        LCALL  rom_read_reg900_flags
L_F72D:
        LCALL  rom_store_udma_mode
        MOV    R7,#0AAh
        RET

; Replaces ROM usb_bus_reset
usb_bus_reset:
        CLR    A
        MOV    DPTR,#X_CMD_STATE
        MOVX   @DPTR,A
        MOV    DPTR,#X_SATA_BUSY
        MOVX   A,@DPTR
        JZ     L_F743
        CLR    A
        MOV    R7,A
        LCALL  sata_comreset
L_F743:
        LCALL  pata_dma_abort_all
        MOV    A,DMA_CH
        JZ     L_F759
        LCALL  rom_pata_any_drive
        MOV    A,R7
        JZ     L_F759
        LCALL  ide_nien_clear
        LCALL  rom_pata_soft_reset
        LCALL  rom_pata_set_xfer_modes
L_F759:
        CLR    A
        MOV    R0,#91h
        MOV    @R0,A
        MOV    DPTR,#0503h
        MOVX   A,@DPTR
        ANL    A,#0F0h
        MOVX   @DPTR,A
        ANL    usb_evt,#0FDh
        ANL    sys_flags,#0E0h
        MOV    DPTR,#X_IDLE_COUNT
        LCALL  c_lstkxdata
        DB      00h,00h,00h,00h
        MOV    DPTR,#0418h
        MOVX   A,@DPTR
        ANL    A,#0FDh
        MOVX   @DPTR,A
        MOV    DPTR,#0518h
        MOVX   A,@DPTR
        ANL    A,#0FDh
        MOVX   @DPTR,A
        LJMP   rom_reset_cmd_state

; Replaces ROM usb_suspend: flush (and standby) all drives, chip stays awake
usb_suspend:
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        JNB    ACC.7,L_F791
        MOV    DPTR,#0500h
        SJMP   L_F79F
L_F791:
        MOV    R0,#93h
        MOV    A,@R0
        JNB    ACC.2,L_F79C
        LCALL  rom_usb_reconnect
        SJMP   L_F7A3
L_F79C:
        MOV    DPTR,#0400h
L_F79F:
        MOVX   A,@DPTR
        ORL    A,#08h
        MOVX   @DPTR,A
L_F7A3:
        MOV    R7,#80h
        LCALL  rom_power_mode_set
        MOV    R0,#92h
        MOV    A,@R0
        JNB    ACC.0,L_F7D5
        MOV    A,dev_flags
        JB     ACC.6,L_F7DF
        MOV    DPTR,#X_IDLE_COUNT
        LCALL  c_lstkxdata
        DB      00h,00h,00h,00h
        MOV    A,usb_evt
        ANL    A,#13h
        JNZ    L_F7DF
        MOV    A,sys_flags
        JNB    ACC.0,L_F7DF
        ORL    dev_flags,#40h
        MOV    DPTR,#17A0h
        MOV    A,dev_flags
        MOVX   @DPTR,A
        MOV    R7,#01h
        SJMP   L_F7DC
L_F7D5:
        MOV    A,sys_flags
        JNB    ACC.0,L_F7DF
        CLR    A
        MOV    R7,A
L_F7DC:
        LCALL  flush_all_drives
L_F7DF:
        MOV    DPTR,#0421h
        MOVX   A,@DPTR
        ANL    A,#7Fh
        MOVX   @DPTR,A
        MOV    DPTR,#0402h
        MOV    A,#05h
        MOVX   @DPTR,A
        CLR    A
        MOVX   @DPTR,A
        MOV    DPTR,#0503h
        MOVX   A,@DPTR
        ANL    A,#0F3h
        MOVX   @DPTR,A
        NOP
        NOP
        NOP
        NOP
        NOP
        NOP
        NOP
        NOP
        RET

; ATA PASS-THROUGH(12) without data on SATA: H2D FIS straight from the CDB
sat12_nondata_sata:
        ANL    dev_flags,#0DFh
        MOV    R0,#94h
        MOV    @R0,#01h
        MOV    R5,#14h
        MOV    R4,#00h
        MOV    R7,#58h
        MOV    R6,#90h
        LCALL  rom_xdata_zero
        MOV    DPTR,#X_H2D_FIS
        MOV    A,#27h
        MOVX   @DPTR,A
        INC    DPTR
        MOV    A,#80h
        MOVX   @DPTR,A
        INC    DPTR
        MOV    A,cdb9
        MOVX   @DPTR,A
        INC    DPTR
        MOV    A,cdb3
        MOVX   @DPTR,A
        INC    DPTR
        MOV    A,cdb5
        MOVX   @DPTR,A
        INC    DPTR
        MOV    A,cdb6
        MOVX   @DPTR,A
        INC    DPTR
        MOV    A,cdb7
        MOVX   @DPTR,A
        INC    DPTR
        MOV    A,cdb8
        MOVX   @DPTR,A
        MOV    DPTR,#9064h
        MOV    A,cdb4
        MOVX   @DPTR,A
        MOV    DPTR,#9067h
        MOV    A,cdb11
        MOVX   @DPTR,A
        MOV    R7,#00h
        MOV    R6,#00h
        MOV    R5,#00h
        MOV    R4,#00h
        LCALL  rom_sata_set_xfer_len
        MOV    R5,#14h
        MOV    R7,#80h
        LCALL  rom_sata_start_cmd
        MOV    DPTR,#X_CMD_STATE
        MOV    A,#02h
        MOVX   @DPTR,A
        RET

; Runs before ROM handle_cbw: 4K flag, SAT(12), READ CAPACITY(16)
cbw_prefilter:
        MOV    DPTR,#0280h
        MOVX   A,@DPTR
        ANL    A,#0F7h
        MOVX   @DPTR,A
        MOV    R0,#92h
        MOV    A,@R0
        JNB    ACC.2,L_F871
        MOV    DPTR,#X_CBW_LUN
        MOVX   A,@DPTR
        JNZ    L_F871
        MOV    DPTR,#0280h
        MOVX   A,@DPTR
        ORL    A,#08h
        MOVX   @DPTR,A
L_F871:
        MOV    DPTR,#X_CBW_CDB
        MOVX   A,@DPTR
        ADD    A,#62h
        JNZ    L_F87C
        LJMP   L_F927
L_F87C:
        ADD    A,#0FDh
        JZ     L_F883
        LJMP   L_F94B
L_F883:
        LCALL  parse_cbw
        LCALL  cmp_cbwlen_zero
        JNZ    L_F8A6
        LCALL  cur_dev_type
        CJNE   A,#01h,L_F89C
        MOV    A,dev_flags
        JNB    ACC.4,L_F899
        LJMP   L_F925
L_F899:
        LJMP   sat12_nondata_sata
L_F89C:
        MOV    DPTR,#X_CBW_FLAGS
        MOVX   A,@DPTR
        ORL    A,#80h
        MOVX   @DPTR,A
        LJMP   L_F94B
L_F8A6:
        CLR    A
        MOV    R0,#94h
        MOV    @R0,A
        LCALL  cur_dev_type
        CJNE   A,#02h,L_F8B6
        MOV    R0,#94h
        MOV    @R0,#02h
        SJMP   L_F8C3
L_F8B6:
        LCALL  cur_dev_type
        CJNE   A,#03h,L_F8C3
        MOV    R0,#94h
        MOV    @R0,#04h
        ORL    cdb8,#10h
L_F8C3:
        MOV    R0,#94h
        MOV    A,@R0
        ANL    A,#06h
        JZ     L_F925
        MOV    DPTR,#1706h
        MOVX   A,@DPTR
        ANL    A,#0FEh
        MOVX   @DPTR,A
        MOVX   A,@DPTR
        ANL    A,#0DFh
        MOVX   @DPTR,A
        MOV    R7,cbw_len_b0
        MOV    R6,cbw_len_b1
        MOV    R5,cbw_len_b2
        MOV    R4,cbw_len_b3
        LCALL  st32_residue
        MOV    DPTR,#020Fh
        MOV    A,cdb5
        MOVX   @DPTR,A
        MOV    DPTR,#020Eh
        MOV    A,cdb6
        MOVX   @DPTR,A
        MOV    DPTR,#020Dh
        MOV    A,cdb7
        MOVX   @DPTR,A
        MOV    DPTR,#8001h
        MOV    A,cdb3
        MOVX   @DPTR,A
        MOV    R7,#02h
        LCALL  rom_ide_write_regs
        MOV    R7,#01h
        LCALL  rom_pata_rw_cmd
        MOV    A,R7
        JNB    ACC.0,L_F91E
        MOV    DPTR,#X_SENSE_CODE
        MOV    A,#02h
        MOVX   @DPTR,A
        LCALL  cmp_cbwlen_zero
        JNZ    L_F916
        MOV    DPTR,#X_CMD_STATE
        SJMP   L_F945
L_F916:
        LCALL  rom_h_6B27
        MOV    DPTR,#X_CMD_STATE
        SJMP   L_F941
L_F91E:
        MOV    DPTR,#X_CMD_STATE
        MOV    A,#02h
        MOVX   @DPTR,A
        RET
L_F925:
        SJMP   L_F94B
L_F927:
        LCALL  parse_cbw
        LCALL  cur_dev_type
        CJNE   A,#01h,L_F949
        MOV    A,dev_flags
        JB     ACC.4,L_F949
        LCALL  read_capacity16
        LCALL  rom_usb_ep_halted
        MOV    A,R7
        MOV    DPTR,#X_CMD_STATE
        JZ     L_F945
L_F941:
        MOV    A,#01h
        MOVX   @DPTR,A
        RET
L_F945:
        MOV    A,#03h
        MOVX   @DPTR,A
        RET
L_F949:
        SJMP   L_F94B
L_F94B:
        LCALL  rom_handle_cbw
        RET

; Flush SATA and both PATA drives, R7=1 also STANDBY IMMEDIATE; R7 = any drive
flush_all_drives:
        MOV    v54,R7
        CLR    A
        MOV    v56,A
        MOV    A,dev_flags
        JNB    ACC.0,L_F96D
        LCALL  det_state_xor5
        JZ     L_F96D
        MOV    v56,#01h
        MOV    R7,#01h
        LCALL  rom_flush_cache
        MOV    A,v54
        JZ     L_F96D
        LCALL  rom_h_6B3A
L_F96D:
        CLR    A
        MOV    v55,A
L_F970:
        MOV    R7,v55
        MOV    A,R7
        MOV    B,#0Fh
        MUL    AB
        ADD    A,#07h
        MOV    DPL,A
        CLR    A
        ADDC   A,#17h
        MOV    DPH,A
        MOVX   A,@DPTR
        JNB    ACC.0,L_F9AB
        MOV    v56,#01h
        MOV    A,v55
        JNZ    L_F98F
        MOV    R7,#02h
        SJMP   L_F991
L_F98F:
        MOV    R7,#03h
L_F991:
        LCALL  rom_flush_cache
        MOV    A,v54
        JZ     L_F9AB
        MOV    R7,v55
        MOV    A,#25h
        ADD    A,R7
        MOV    DPL,A
        CLR    A
        ADDC   A,#17h
        MOV    DPH,A
        MOVX   A,@DPTR
        MOV    R7,A
        MOV    R5,#0E0h
        LCALL  rom_pata_cmd_nodata
L_F9AB:
        INC    v55
        MOV    A,v55
        CLR    C
        SUBB   A,#02h
        JC     L_F970
        MOV    R7,v56
        RET

; First READ/WRITE after idle spin-down: re-arm the idle timer
wake_after_standby:
        MOV    A,dev_flags
        JNB    ACC.6,L_F9C9
        ANL    dev_flags,#0BFh
        MOV    DPTR,#X_IDLE_COUNT
        LCALL  c_lstkxdata
        DB      00h,00h,00h,00h
L_F9C9:
        MOV    A,dev_flags
        JB     ACC.3,L_F9D3
        MOV    R7,#08h
        LCALL  power_mode_set
L_F9D3:
        RET

ide_nien_clear:
        MOV    DPTR,#8000h
        MOVX   A,@DPTR
        ANL    A,#0F7h
        MOVX   @DPTR,A
        MOV    R7,#01h
        MOV    R6,#00h
        LJMP   rom_delay_ms

pata_dma_abort_all:
        LCALL  rom_pata_dma_abort
        LCALL  rom_wait_dma_done
        LCALL  rom_usb_bulk_rearm
        LJMP   rom_h_6B4B_x8028

; READ CAPACITY(16) for SATA, block size 4096 in 4K mode (ROM always says 512)
read_capacity16:
        MOV    A,cdb1
        CJNE   A,#1Fh,L_F9F5
        SJMP   L_FA19
L_F9F5:
        MOV    A,cdb14
        JNZ    L_FA1F
        MOV    A,cdb2
        JNZ    L_FA19
        MOV    A,cdb3
        JNZ    L_FA19
        MOV    A,cdb4
        JNZ    L_FA19
        MOV    A,cdb5
        JNZ    L_FA19
        MOV    A,cdb6
        JNZ    L_FA19
        MOV    A,cdb7
        JNZ    L_FA19
        MOV    A,cdb8
        JNZ    L_FA19
        MOV    A,cdb9
        JZ     L_FA1F
L_FA19:
        LCALL  rom_h_6B27
        MOV    R7,#01h
        RET
L_FA1F:
        MOV    R6,#08h
        MOV    R7,#00h
        MOV    R5,#80h
        MOV    R4,#00h
        LCALL  rom_xdata_zero
        MOV    DPTR,#17B1h
        LCALL  ld32_dptr
        MOV    DPTR,#X_BUF
        LCALL  c_lstxdata
        MOV    DPTR,#17ADh
        LCALL  ld32_dptr
        MOV    DPTR,#0804h
        LCALL  c_lstxdata
        MOV    R0,#92h
        MOV    A,@R0
        JNB    ACC.2,L_FA50
        CLR    A
        MOV    R7,A
        MOV    R6,#10h
        MOV    R5,A
        MOV    R4,A
        SJMP   L_FA56
L_FA50:
        CLR    A
        MOV    R7,A
        MOV    R6,#02h
        MOV    R5,A
        MOV    R4,A
L_FA56:
        MOV    DPTR,#0808h
        LCALL  c_lstxdata
        CLR    A
        MOV    R7,#20h
        LCALL  cmp_cbwlen
        JNC    L_FA78
        MOV    R6,cbw_len_b1
        MOV    R7,cbw_len_b0
        MOV    R5,#01h
        LCALL  rom_dma_usb_buffer
        CLR    A
        MOV    cbw_len_b0,A
        MOV    cbw_len_b1,A
        MOV    cbw_len_b2,A
        MOV    cbw_len_b3,A
        SJMP   L_FA9A
L_FA78:
        MOV    R5,#01h
        MOV    R7,#20h
        MOV    R6,#00h
        LCALL  rom_dma_usb_buffer
        CLR    C
        MOV    A,cbw_len_b0
        SUBB   A,#20h
        MOV    cbw_len_b0,A
        MOV    A,cbw_len_b1
        SUBB   A,#00h
        MOV    cbw_len_b1,A
        MOV    A,cbw_len_b2
        SUBB   A,#00h
        MOV    cbw_len_b2,A
        MOV    A,cbw_len_b3
        SUBB   A,#00h
        MOV    cbw_len_b3,A
L_FA9A:
        MOV    R7,cbw_len_b0
        MOV    R6,cbw_len_b1
        MOV    R5,cbw_len_b2
        MOV    R4,cbw_len_b3
        MOV    A,R4
        ORL    A,R5
        ORL    A,R6
        ORL    A,R7
        JZ     L_FAAE
        LCALL  rom_usb_wait_ep_ready
        LCALL  rom_h_6B27
L_FAAE:
        MOV    R7,#00h
        RET

short_delay:
        CLR    A
        MOV    v5D,A
L_FAB4:
        INC    v5D
        MOV    A,v5D
        CJNE   A,#40h,L_FAB4
        RET

; residue -= transferred, R4..R7 = new residue
residue_sub_xfer:
        MOV    DPTR,#X_RESIDUE
        MOVX   A,@DPTR
        MOV    R4,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R5,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R6,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R7,A
        MOV    DPTR,#X_XFER_DONE
        MOVX   A,@DPTR
        MOV    R0,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R1,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R2,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R3,A
        CLR    C
        MOV    A,R7
        SUBB   A,R3
        MOV    R7,A
        MOV    A,R6
        SUBB   A,R2
        MOV    R6,A
        MOV    A,R5
        SUBB   A,R1
        MOV    R5,A
        MOV    A,R4
        SUBB   A,R0
        MOV    R4,A
        MOV    DPTR,#X_RESIDUE
        LCALL  c_lstxdata

ld32_residue:
        MOV    DPTR,#X_RESIDUE

; R4..R7 = BE32 at @DPTR
ld32_dptr:
        MOVX   A,@DPTR
        MOV    R4,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R5,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R6,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R7,A
        RET

residue_to_r0r3_sub:
        MOV    DPTR,#X_RESIDUE
        MOVX   A,@DPTR
        MOV    R0,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R1,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R2,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R3,A

sub32_pio:
        CLR    C
        MOV    A,v30
        SUBB   A,v59
        MOV    R7,A
        MOV    A,v2F
        SUBB   A,v58
        MOV    R6,A
        MOV    A,v2E
        SUBB   A,v57
        MOV    R5,A
        MOV    A,v2D
        SUBB   A,v56
        MOV    R4,A
        RET

cmp32_pio:
        MOV    R7,v30
        MOV    R6,v2F
        MOV    R5,v2E
        MOV    R4,v2D

cmp32_pio_r4r7:
        MOV    R3,v59
        MOV    R2,v58
        MOV    R1,v57
        MOV    R0,v56
        CLR    C
        LJMP   c_ulcmp

cbw_copy_byte:
        MOV    R7,v54
        MOV    A,#00h
        ADD    A,R7
        MOV    DPL,A
        CLR    A
        ADDC   A,#08h
        MOV    DPH,A
        MOVX   A,@DPTR
        MOV    R7,A
        MOV    R6,v54
        MOV    A,R6
        MOV    R4,#00h
        MOV    R3,#00h
        ADD    A,#29h
        MOV    R1,A
        MOV    A,R4
        ADDC   A,#00h

cbw_store_byte:
        MOV    R2,A
        MOV    A,R7
        LCALL  c_cstptr
        INC    v54
        MOV    A,v54
        RET

cmp_cbwlen_zero:
        CLR    A
        MOV    R7,A

cmp_cbwlen:
        MOV    R6,A
        MOV    R5,A
        MOV    R4,A
        MOV    R3,cbw_len_b0
        MOV    R2,cbw_len_b1
        MOV    R1,cbw_len_b2
        MOV    R0,cbw_len_b3
        CLR    C
        LJMP   c_ulcmp

csw_ptr:
        MOV    R0,#8Dh
        MOV    A,@R0
        MOV    R6,A
        INC    R0
        MOV    A,@R0
        MOV    R7,A
        ADD    A,#41h

dptr_r6_a:
        MOV    DPL,A
        CLR    A
        ADDC   A,R6
        MOV    DPH,A
        RET

ld32b_residue:
        MOV    R7,A
        MOV    R6,A
        MOV    R5,A
        MOV    R4,A
        MOV    DPTR,#X_RESIDUE

; R0..R3 = BE32 at @DPTR
ld32b_dptr:
        MOVX   A,@DPTR
        MOV    R0,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R1,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R2,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R3,A
        RET

ld32_xferlen:
        MOV    DPTR,#X_XFER_LEN
        MOVX   A,@DPTR
        MOV    R4,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R5,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R6,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    R7,A
        RET

; R4..R7 += R0..R3
add32:
        MOV    A,R3
        ADD    A,R7
        MOV    R7,A
        MOV    A,R2
        ADDC   A,R6
        MOV    R6,A
        MOV    A,R1
        ADDC   A,R5
        MOV    R5,A
        MOV    A,R0
        ADDC   A,R4
        MOV    R4,A
        RET

; A = SStatus DET (0 = no device)
sata_det:
        MOV    DPTR,#X_SATA_SSTATUS
        MOVX   A,@DPTR
        ANL    A,#0Fh
        RET

cur_dev_type:
        MOV    A,#4Fh
        ADD    A,cur_dev
        MOV    R0,A
        MOV    A,@R0
        RET

clr_pio_err:
        MOV    DPTR,#1706h
        MOVX   A,@DPTR
        ANL    A,#0DFh
        MOVX   @DPTR,A
        MOV    DPTR,#X_RESIDUE
        RET

ide_wait_args:
        MOV    R5,#0B8h
        MOV    R4,#88h
        MOV    R7,#80h
        RET

; A = 0 if DET_STATE is 5 (no drive)
det_state_xor5:
        MOV    DPTR,#X_DET_STATE
        MOVX   A,@DPTR
        XRL    A,#05h
        RET

st32_residue:
        MOV    DPTR,#X_RESIDUE
        LJMP   c_lstxdata
; FBD4-FC19 not referenced
        DB      0BBh,01h,06h,89h,82h,8Ah,83h,0E0h,22h,50h,02h,0E7h,22h,0BBh,0FEh,02h
        DB      0E3h,22h,89h,82h,8Ah,83h,0E4h,93h,22h,0BBh,01h,0Ch,0E5h,82h,29h,0F5h
        DB      82h,0E5h,83h,3Ah,0F5h,83h,0E0h,22h,50h,06h,0E9h,25h,82h,0F8h,0E6h,22h
        DB      0BBh,0FEh,06h,0E9h,25h,82h,0F8h,0E2h,22h,0E5h,82h,29h,0F5h,82h,0E5h,83h
        DB      3Ah,0F5h,83h,0E4h,93h,22h

; Keil ?C?CSTPTR
c_cstptr:
        CJNE   R3,#01h,L_FC23
        MOV    DPL,R1
        MOV    DPH,R2
        MOVX   @DPTR,A
        RET
L_FC23:
        JNC    L_FC27
        MOV    @R1,A
        RET
L_FC27:
        CJNE   R3,#0FEh,L_FC2B
        MOVX   @R1,A
L_FC2B:
        RET
; FC2C-FCD8 not referenced
        DB      0EFh,8Dh,0F0h,0A4h,0A8h,0F0h,0CFh,8Ch,0F0h,0A4h,28h,0CEh,8Dh,0F0h,0A4h,2Eh
        DB      0FEh,22h,0BBh,01h,10h,0E5h,82h,29h,0F5h,82h,0E5h,83h,3Ah,0F5h,83h,0E0h
        DB      0F5h,0F0h,0A3h,0E0h,22h,50h,09h,0E9h,25h,82h,0F8h,86h,0F0h,08h,0E6h,22h
        DB      0BBh,0FEh,0Ah,0E9h,25h,82h,0F8h,0E2h,0F5h,0F0h,08h,0E2h,22h,0E5h,83h,2Ah
        DB      0F5h,83h,0E9h,93h,0F5h,0F0h,0A3h,0E9h,93h,22h,0BBh,01h,0Dh,0C5h,82h,29h
        DB      0C5h,82h,0C5h,83h,3Ah,0C5h,83h,02h,0FDh,79h,50h,11h,0C5h,82h,29h,0F8h
        DB      08h,0E5h,0F0h,26h,0F6h,18h,0F5h,0F0h,0E5h,82h,36h,0F6h,22h,0BBh,0FEh,11h
        DB      0C5h,82h,29h,0F8h,08h,0E2h,25h,0F0h,0F5h,0F0h,0F2h,18h,0E2h,35h,82h,0F2h
        DB      22h,0F8h,0E5h,82h,29h,0F5h,82h,0E5h,83h,2Ah,0F5h,83h,74h,01h,93h,25h
        DB      0F0h,0F5h,0F0h,0E4h,93h,38h,22h,0EBh,9Fh,0F5h,0F0h,0EAh,9Eh,42h,0F0h,0E9h
        DB      9Dh,42h,0F0h,0ECh,64h,80h,0C8h,64h,80h,98h,45h,0F0h,22h

; Keil ?C?ULCMP
c_ulcmp:
        MOV    A,R3
        SUBB   A,R7
        MOV    B,A
        MOV    A,R2
        SUBB   A,R6
        ORL    B,A
        MOV    A,R1
        SUBB   A,R5
        ORL    B,A
        MOV    A,R0
        SUBB   A,R4
        ORL    A,B
        RET
; FCEA-FCFC not referenced
        DB      0E8h,60h,0Fh,0ECh,0C3h,13h,0FCh,0EDh,13h,0FDh,0EEh,13h,0FEh,0EFh,13h,0FFh
        DB      0D8h,0F1h,22h

; Keil ?C?LSHL
c_lshl:
        MOV    A,R0
        JZ     L_FD0F
L_FD00:
        MOV    A,R7
        CLR    C
        RLC    A
        MOV    R7,A
        MOV    A,R6
        RLC    A
        MOV    R6,A
        MOV    A,R5
        RLC    A
        MOV    R5,A
        MOV    A,R4
        RLC    A
        MOV    R4,A
        DJNZ   R0,L_FD00
L_FD0F:
        RET

; Keil ?C?LSTXDATA
c_lstxdata:
        MOV    A,R4
        MOVX   @DPTR,A
        INC    DPTR
        MOV    A,R5
        MOVX   @DPTR,A
        INC    DPTR
        MOV    A,R6
        MOVX   @DPTR,A
        INC    DPTR
        MOV    A,R7
        MOVX   @DPTR,A
        RET

; Keil ?C?LSTKXDATA: store the 4 bytes after the call at @DPTR
c_lstkxdata:
        MOV    R0,DPL
        MOV    B,DPH
        POP    DPH
        POP    DPL
        LCALL  c_lstk_byte
        LCALL  c_lstk_byte
        LCALL  c_lstk_byte
        LCALL  c_lstk_byte
        CLR    A
        JMP    @A+DPTR

c_lstk_byte:
        CLR    A
        MOVC   A,@A+DPTR
        INC    DPTR
        XCH    A,DPH
        XCH    A,B
        XCH    A,DPH
        XCH    A,R0
        XCH    A,DPL
        XCH    A,R0
        MOVX   @DPTR,A
        INC    DPTR
        XCH    A,DPH
        XCH    A,B
        XCH    A,DPH
        XCH    A,R0
        XCH    A,DPL
        XCH    A,R0
        RET
; FD4D-FD8E not referenced
        DB      0D0h,83h,0D0h,82h,0F8h,0E4h,93h,70h,12h,74h,01h,93h,70h,0Dh,0A3h,0A3h
        DB      93h,0F8h,74h,01h,93h,0F5h,82h,88h,83h,0E4h,73h,74h,02h,93h,68h,60h
        DB      0EFh,0A3h,0A3h,0A3h,80h,0DFh,8Ah,83h,89h,82h,0E4h,73h,0C5h,0F0h,0F8h,0A3h
        DB      0E0h,28h,0F0h,0C5h,0F0h,0F8h,0E5h,82h,15h,82h,70h,02h,15h,83h,0E0h,38h
        DB      0F0h,22h

; Copy CBW tag/length/CDB from the 800h buffer to IRAM
parse_cbw:
        MOV    v54,#04h
L_FD92:
        LCALL  cbw_copy_byte
        CJNE   A,#08h,L_FD92
        MOV    v54,#08h
L_FD9B:
        MOV    R7,v54
        MOV    A,#00h
        ADD    A,R7
        MOV    DPL,A
        CLR    A
        ADDC   A,#08h
        MOV    DPH,A
        MOVX   A,@DPTR
        MOV    R7,A
        MOV    R6,v54
        MOV    A,R6
        MOV    R5,A
        CLR    C
        MOV    A,#0Fh
        SUBB   A,R5
        MOV    R5,A
        CLR    A
        SUBB   A,#00h
        MOV    R4,A
        MOV    R3,#00h
        MOV    A,#2Dh
        ADD    A,R5
        MOV    R1,A
        MOV    A,#00h
        ADDC   A,R4
        LCALL  cbw_store_byte
        CJNE   A,#0Ch,L_FD9B
        MOV    v54,#0Ch
L_FDC8:
        LCALL  cbw_copy_byte
        CJNE   A,#1Fh,L_FDC8
        MOV    cbw_tag3,v30
        MOV    cbw_tag2,v2F
        MOV    cbw_tag1,v2E
        MOV    cbw_tag0,v2D
        RET
; FDDB-FE18 not referenced
        DB      0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh
        DB      0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh
        DB      0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh
        DB      0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh

; Hook 2: SATA detection, signature wait, IDENTIFY
storage_init:
        MOV    A,dev_flags
        JNB    ACC.0,L_FE21
        LJMP   L_FF8F
L_FE21:
        LCALL  det_state_xor5
        JNZ    L_FE29
        LJMP   L_FF8F
L_FE29:
        MOV    DPTR,#X_DET_STATE
        MOVX   A,@DPTR
        CJNE   A,#01h,L_FE34
        MOV    R7,#01h
        SJMP   L_FE36
L_FE34:
        MOV    R7,#00h
L_FE36:
        MOV    v58,R7
        MOV    DPTR,#X_DET_STATE
        MOVX   A,@DPTR
        ADD    A,#0FDh
        JZ     L_FE97
        ADD    A,#02h
        JZ     L_FE47
        LJMP   L_FF8F
L_FE47:
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        JNB    ACC.1,L_FE5C
L_FE4E:
        LCALL  sata_det
        JZ     L_FE4E
L_FE53:
        MOV    DPTR,#X_SATA_SIG
        MOVX   A,@DPTR
        CPL    A
        JNZ    L_FE97
        SJMP   L_FE53
L_FE5C:
        MOV    v57,#64h
L_FE5F:
        MOV    A,v57
        JZ     L_FE73
        LCALL  sata_det
        JNZ    L_FE73
        DEC    v57
        MOV    R7,#01h
        MOV    R6,#00h
        LCALL  rom_delay_ms
        SJMP   L_FE5F
L_FE73:
        MOV    A,v57
        JZ     L_FE90
        MOV    DPTR,#X_DET_STATE
        MOV    A,#03h
        MOVX   @DPTR,A
        MOV    R7,num_devices
        MOV    A,#4Fh
        ADD    A,R7
        MOV    R0,A
        MOV    @R0,#01h
        INC    num_devices
        MOV    R7,#28h
        MOV    R6,#00h
        LCALL  rom_delay_ms
        SJMP   L_FE97
L_FE90:
        MOV    DPTR,#X_DET_STATE
        MOV    A,#05h
        MOVX   @DPTR,A
        RET
L_FE97:
        CLR    A
        MOV    v57,A
        MOV    v59,#01h
        MOV    v5A,#2Ch
L_FEA0:
        MOV    A,v57
        CLR    C
        SUBB   A,#08h
        JC     L_FEAE
        MOV    A,v58
        JNZ    L_FEAE
        LJMP   L_FF8F
L_FEAE:
        MOV    DPTR,#X_SATA_SIG
        MOVX   A,@DPTR
        MOV    v54,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    v55,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    v56,A
        MOV    A,v54
        CPL    A
        JNZ    L_FF0E
        MOV    A,v55
        CPL    A
        JNZ    L_FF0E
        MOV    A,v56
        CPL    A
        JNZ    L_FF0E
        MOV    A,v57
        SETB   C
        SUBB   A,#04h
        JC     L_FEDA
        MOV    A,v58
        JNZ    L_FEDA
        MOV    R7,#01h
        SJMP   L_FEDC
L_FEDA:
        CLR    A
        MOV    R7,A
L_FEDC:
        LCALL  sata_comreset
        MOV    R7,v5A
        MOV    R6,v59
        LCALL  rom_delay_ms
        MOV    A,#32h
        ADD    A,v5A
        MOV    v5A,A
        CLR    A
        ADDC   A,v59
        MOV    v59,A
        SETB   C
        MOV    A,v5A
        SUBB   A,#0E8h
        MOV    A,v59
        SUBB   A,#03h
        JC     L_FF02
        MOV    R6,#01h
        MOV    R7,#18h
        SJMP   L_FF06
L_FF02:
        MOV    R6,v59
        MOV    R7,v5A
L_FF06:
        MOV    v59,R6
        MOV    v5A,R7
        INC    v57
        SJMP   L_FEA0
L_FF0E:
        ORL    dev_flags,#03h
        MOV    R0,#93h
        MOV    A,@R0
        ANL    A,#0FEh
        MOV    @R0,A
        ANL    dev_flags,#0EFh
        MOV    A,v55
        XRL    A,#3Ch
        JZ     L_FF31
        MOV    A,v56
        XRL    A,#0C3h
        JZ     L_FF31
        MOV    A,v55
        XRL    A,#14h
        JZ     L_FF31
        MOV    A,v56
        CJNE   A,#0EBh,L_FF34
L_FF31:
        ORL    dev_flags,#10h
L_FF34:
        MOV    DPTR,#0732h
        MOVX   A,@DPTR
        ORL    A,#01h
        MOVX   @DPTR,A
        MOV    R7,#10h
        LCALL  rom_device_type_match
        MOV    A,R7
        JZ     L_FF50
        ANL    sys_flags,#9Fh
        MOV    R0,#92h
        MOV    A,@R0
        ANL    A,#0FEh
        MOV    @R0,A
        MOV    R7,#0A1h
        SJMP   L_FF52
L_FF50:
        MOV    R7,#0ECh
L_FF52:
        LCALL  sata_identify
        MOV    v57,R7
        MOV    A,v57
        XRL    A,#0AAh
        JNZ    L_FF84
        MOV    DPTR,#0604h
        MOVX   A,@DPTR
        ORL    A,#02h
        MOVX   @DPTR,A
        MOV    DPTR,#0713h
        MOVX   A,@DPTR
        ANL    A,#0F7h
        MOVX   @DPTR,A
        MOVX   A,@DPTR
        ANL    A,#0BFh
        MOVX   @DPTR,A
        MOV    DPTR,#0717h
        MOVX   A,@DPTR
        ORL    A,#08h
        MOVX   @DPTR,A
        MOVX   A,@DPTR
        ORL    A,#40h
        MOVX   @DPTR,A
        ORL    opt_flags,#02h
        MOV    DPTR,#X_DET_STATE
        MOV    A,#04h
        MOVX   @DPTR,A
        RET
L_FF84:
        MOV    R7,#01h
        LCALL  sata_comreset
        MOV    v57,#05h
        LJMP   L_FEA0
L_FF8F:
        RET

; Hook 13: ROM power_mode_set plus 106h |= 83h for SATA-only standby
power_mode_set:
        MOV    v5C,R7
        MOV    A,v5C
        XRL    A,#08h
        JNZ    L_FFD3
        ORL    dev_flags,#08h
        MOV    DPTR,#1705h
        MOVX   A,@DPTR
        JNB    ACC.3,L_FFB5
        MOV    A,dev_flags
        JNB    ACC.0,L_FFB5
        LCALL  rom_pata_any_drive
        MOV    A,R7
        JNZ    L_FFB5
        MOV    DPTR,#0106h
        MOVX   A,@DPTR
        ORL    A,#83h
        SJMP   L_FFC9
L_FFB5:
        LCALL  rom_pata_any_drive
        MOV    A,R7
        JZ     L_FFC3
        MOV    A,sys_flags
        JNB    ACC.0,L_FFC3
        LCALL  rom_pata_set_xfer_modes
L_FFC3:
        MOV    DPTR,#0106h
        MOVX   A,@DPTR
        ANL    A,#0FEh
L_FFC9:
        MOVX   @DPTR,A
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        ORL    A,#10h
        MOVX   @DPTR,A
        SJMP   L_FFEB
L_FFD3:
        ANL    dev_flags,#0F7h
        LCALL  rom_pata_any_drive
        MOV    A,R7
        JZ     L_FFE4
        MOV    A,sys_flags
        JNB    ACC.0,L_FFE4
        LCALL  rom_pata_set_xfer_modes
L_FFE4:
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        ANL    A,#0EFh
        MOVX   @DPTR,A
L_FFEB:
        NOP
        NOP
        NOP
        NOP
        RET

; Hook 14: swallows every ROM gpio_led_set call
gpio_led_stub:
        MOV    v53,R7
        MOV    v54,R5
        RET

        ORG     0FFF5h
        DB      20h,14h,12h,23h         ; build date 2014-12-23, BCD
        DB      VER_HI,VER_LO
        DB      LOW (HIGH HOOKS + LOW HOOKS + VER_HI + VER_LO)
        DB      HIGH HOOKS,LOW HOOKS    ; copied to settings AEh/AFh by the MP tool
        DB      VER_HI,VER_LO

        END
