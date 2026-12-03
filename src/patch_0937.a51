; Innostor IS611 firmware overlay, based on 09.37 (611ExFW_09_37.BIN).
; 0937's Keil C output is rewritten by hand for size. Code that the mask ROM
; also contains (Keil runtime, accessors, fragments ending in RET) is called
; there (rom_* in is611.inc). chs.a51 adds CHS addressing for old IDE drives.
;
; The ROM maps the overlay at code F000h and calls slot n through the
; big-endian vector at F000h+2n when bit n of the hook mask (settings
; AEh:AFh, copied from the footer) is set. Used here:
;   2  storage_init     SATA detection and IDENTIFY
;   13 power_mode_set   active/idle clocking
;   14 gpio_led_stub    LED calls ignored
;   15 main_loop        replaces the ROM main loop
; L_xxxx labels keep their 0937 address (ida/is611_rom_0937.bin.i64).
; After editing, `is611-dev relax` picks the short call/jump forms.

$INCLUDE(is611.inc)

SLOT_STORAGE_INIT       EQU 2   ; 'StorageInit'
SLOT_POWER_MODE         EQU 13  ; 'GetDescBos'
SLOT_GPIO_LED           EQU 14  ; 'SetU1U2at'
SLOT_MAIN_LOOP          EQU 15  ; 'SCSI_ReadToc'

HOOKS   EQU (1 SHL SLOT_STORAGE_INIT) OR (1 SHL SLOT_POWER_MODE) OR (1 SHL SLOT_GPIO_LED) OR (1 SHL SLOT_MAIN_LOOP)

; 0937's own READ CAPACITY(16): only differs from the ROM's with 4K sector
; emulation (settings B1h bit 0). Left out to make room for the CHS code.
RC16_4K EQU 0

VER_HI  EQU 09h
VER_LO  EQU 37h

        ORG     0F000h
        DW      0, 0, storage_init, 0, 0, 0, 0, 0
        DW      0, 0, 0, 0, 0, power_mode_set, gpio_led_stub, main_loop

; Hook 15: replaces the whole ROM main loop, never returns
main_loop:
        POP    PSW
        CLR    A                        ; XDATA is not cleared at power on
        MOV    DPTR,#GEOMETRY
        MOVX   @DPTR,A
        MOV    DPL,#LOW (GEOMETRY + 16)
        MOVX   @DPTR,A
        MOV    DPL,#LOW PIO_REQUEST
        MOVX   @DPTR,A
        MOV    DPL,#LOW X_GEN1_LATCH0
        MOVX   @DPTR,A
        INC    DPTR
        MOVX   @DPTR,A
        MOV    DPTR,#0105h
        MOVX   A,@DPTR
        ORL    A,#80h
        MOVX   @DPTR,A
        ACALL  drive_init
        JNB    dev_flags.0,main_init_pm
        LCALL  rom_pata_any_drive
        JNZ    main_init_pm
        ; SATA only: the idle timer ticks twice as fast
        MOV    DPTR,#X_IDLE_LIMIT
        LCALL  rom_ld32_dptr
        MOV    R0,#01h
        LCALL  rom_c_lshl
        MOV    DPTR,#X_IDLE_LIMIT
        LCALL  rom_c_lstxdata
main_init_pm:
        MOV    R7,#08h
        LCALL  power_mode_set
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        JNB    ACC.1,main_init_pata
        MOV    DPTR,#0402h
        MOV    A,#40h
        MOVX   @DPTR,A
main_init_pata:
        LCALL  rom_pata_any_drive
        JZ     main_init_usb
        SETB   dev_flags.0
main_init_usb:
        MOV    DPTR,#0503h
        MOVX   A,@DPTR
        ANL    A,#7Fh
        MOVX   @DPTR,A
        LCALL  rom_sysctl_set5

main_poll:
        JNB    usb_evt.1,main_no_reset
        ACALL  usb_bus_reset
        SJMP   main_state
main_no_reset:
        ; suspend: event bit 3 at USB 2, bit 5 at USB 3
        MOV    A,usb_evt
        ANL    A,#28h
        JZ     main_no_suspend
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        MOV    C,usb_evt.5
        JB     ACC.7,main_suspend_usb3
        MOV    C,usb_evt.3
main_suspend_usb3:
        JNC    main_suspend_done
        ACALL  usb_suspend
        LCALL  rom_usb_resume
        SETB   opt_flags.4
main_suspend_done:
        ANL    usb_evt,#0D7h
        MOV    DPTR,#0418h
        MOVX   A,@DPTR
        ANL    A,#0FBh
        MOVX   @DPTR,A
        MOV    DPH,#05h
        MOVX   A,@DPTR
        ANL    A,#0FBh
        MOVX   @DPTR,A
        SJMP   main_state
main_no_suspend:
        JNB    usb_evt.0,main_state
        CLR    usb_evt.0
        MOV    DPTR,#0405h
        MOVX   A,@DPTR
        ANL    A,#0FEh
        MOVX   @DPTR,A
        LCALL  rom_usb_setup_dispatch
        ; SET_CONFIGURATION 0 (setup packet at IRAM 81h): the host lets go of
        ; the device, flush and spin down
        JNB    dev_flags.0,main_setup_done
        MOV    R0,#81h
        MOV    A,@R0
        JNZ    main_setup_done
        INC    R0
        MOV    A,@R0
        CJNE   A,#09h,main_setup_done
        INC    R0
        MOV    A,@R0
        JNZ    main_setup_done
        MOV    R7,#01h
        ACALL  flush_all_drives
        MOV    R0,#92h
        MOV    A,@R0
        ORL    A,#10h
        MOV    @R0,A
main_setup_done:
        JNB    sys_flags.0,main_state
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        RLC    A                        ; C = USB 3
        MOV    R0,#93h
        MOV    A,@R0
        MOV    ACC.2,C                  ; for usb_suspend
        MOV    @R0,A

; Bulk-only transport state in 179Eh
main_state:
        MOV    DPTR,#X_CMD_STATE
        MOVX   A,@DPTR
        CJNE   A,#6,$+3
        JNC    main_states_4
        RL     A
        MOV    DPTR,#main_states
        JMP    @A+DPTR
main_states:
        AJMP   st_idle                  ; 0: wait for a CBW
        AJMP   st_halted                ; 1: wait until the host clears the halt
        AJMP   st_data                  ; 2: data phase
        AJMP   st_csw                   ; 3: send the CSW
main_states_4:
        AJMP   main_tail                ; 4 and up: nothing
        AJMP   st_bad_cbw               ; 5: invalid CBW, wait for reset recovery

st_halted:
        LCALL  rom_usb_ep_halted
        MOV    A,R7
        JNZ    main_states_4
        MOV    csw_status,A
        AJMP   st_to_csw

st_idle:
        JNB    usb_evt.4,main_states_4  ; no CBW yet
        CLR    usb_evt.4
        JNB    opt_flags.4,st_idle_dma
        CLR    A
        MOV    DMA_LEN3,A
        MOV    DMA_LEN2,A
        MOV    DMA_LEN1,A
        MOV    DMA_LEN0,#1Fh
        MOV    DMA_CH,#31h
        LCALL  rom_5BED
        SJMP   st_idle_check
st_idle_dma:
        ACALL  dma_kick
st_idle_check:
        MOV    A,DMA_STAT
        ANL    A,#0C0h
        JZ     st_idle_cbw
        SETB   sys_flags.3
        SETB   hw_flags.5
        ORL    SFR_F1,#01h
        LCALL  rom_csw_ptr
        MOV    A,#08h
        MOVX   @DPTR,A
        ACALL  ep_12_clr0
        MOV    DPTR,#X_CMD_STATE
        MOV    A,#05h
        MOVX   @DPTR,A
        SJMP   st_idle_done
st_idle_cbw:
        LCALL  chs_cbw
        MOV    A,DMA_STAT
        JNB    ACC.4,st_idle_done
        JB     ACC.5,st_idle_done
        MOV    DPTR,#0281h
        MOVX   A,@DPTR
        JNB    ACC.6,st_idle_done
        ; first command after the idle spin-down: restart the idle count
        JNB    dev_flags.6,st_idle_awake
        CLR    dev_flags.6
        ACALL  idle_reset
st_idle_awake:
        JB     dev_flags.3,st_idle_done
        MOV    R7,#08h
        LCALL  power_mode_set
st_idle_done:
        CLR    opt_flags.4
        AJMP   main_tail

; IRAM 94h: bit 4 ATAPI, bit 0 SATA, bits 1..2 IDE
st_data:
        MOV    R0,#94h
        MOV    A,@R0
        MOV    R7,A
        JNB    ACC.4,st_data_end
        JNB    ACC.0,st_data_ide
        LCALL  rom_sata_data_phase
        SJMP   st_data_more
st_data_ide:
        ANL    A,#06h
        JZ     st_data_more
        LCALL  rom_pata_data_phase
st_data_more:
        ; data-in ended short: halt bulk-in, the CSW follows the host's clear
        MOV    DPTR,#X_CMD_STATE
        MOVX   A,@DPTR
        XRL    A,#03h
        JNZ    st_ide_ret
        LCALL  ld32_residue
        JZ     st_ide_ret
        MOV    A,cbw_flags
        JNB    ACC.7,st_ide_ret
        LCALL  rom_halt_bulk_in
        MOV    DPTR,#X_CMD_STATE
        AJMP   state_1
st_data_end:
        JNB    ACC.0,st_ide_end
        MOV    DPTR,#X_SATA_BUSY
        MOVX   A,@DPTR
        JNZ    st_busy
        MOV    DPTR,#9032h              ; D2H status
        MOVX   A,@DPTR
        JNB    ACC.0,st_sata_no_err
        AJMP   st_sata_ata_err
st_sata_no_err:
        JNB    dev_flags.5,st_sata_ok
st_sata_err:
        MOV    R7,#01h
        ACALL  sata_comreset
        LCALL  rom_sata_rw_complete
        MOV    R7,#08h
        LCALL  power_mode_set
        AJMP   st_to_csw_halt
st_sata_ok:
        LCALL  rom_residue_zero
        MOV    A,ata_ret                ; 1: CHECK CONDITION, sense from ata_request_sense
        ANL    A,#01h
        MOV    DPTR,#X_SENSE_CODE
        MOVX   @DPTR,A
        AJMP   st_to_csw_halt
st_busy:
        ACALL  idle_reset
        AJMP   main_tail
st_ide_end:
        MOV    DPTR,#8000h
        MOVX   A,@DPTR
        JB     ACC.7,st_pio
        MOV    DPTR,#8022h
        MOVX   A,@DPTR
        JB     ACC.0,st_ide_ret
        MOV    A,DMA_CH
        JZ     st_ide_done
        LCALL  ld32_residue
        JZ     st_ide_ret
        MOV    DPTR,#1705h
        MOVX   A,@DPTR
        JNB    ACC.7,st_ide_rw
        LCALL  pt_next_block            ; ATA pass-through
        JNC    st_ide_next
        LCALL  pt_fail
        SJMP   st_ide_ret
st_ide_rw:
        LCALL  chs_rw_dma
st_ide_next:
        ACALL  xfer_next
st_ide_ret:
        AJMP   main_tail
st_ide_done:
        LCALL  rom_ide_wait_args
        LCALL  chs_wait_status
        MOV    A,R7
        JNB    ACC.0,st_ide_ok
        LCALL  pata_dma_abort_all
        ; the drive's error decides the sense: Linux requeues HARDWARE ERROR
        ; without counting retries (usb-storage sets retry_hwerror), so an
        ; IDNF or UNC as the ROM's code 9 is read again until the command
        ; times out. Only an interface CRC error keeps code 9
        MOV    R7,#02h
        LCALL  rom_ide_read_regs
        MOV    DPTR,#8001h
        MOVX   A,@DPTR
        JNB    ACC.7,st_ide_medium
        LCALL  rom_sense_9
        SJMP   st_to_csw
st_ide_medium:
        MOV    DPTR,#X_SENSE_CODE
        MOV    A,#05h                   ; MEDIUM ERROR
        MOVX   @DPTR,A
        SJMP   st_to_csw
st_ide_ok:
        MOV    R7,cur_dev
        LCALL  rom_pata_dev_flag2
        JZ     st_ide_pt
        CLR    A
        MOV    R5,A
        MOV    R7,cur_dev
        LCALL  rom_pata_dev_flags_update_a
        MOV    R5,#01h
        MOV    R7,cur_dev
        LCALL  rom_pata_dev_flags_update_b
st_ide_pt:
        ; a short IDE pass-through ends before this loop sees it, so the
        ; residue was never reduced and Linux drops the data
        MOV    DPTR,#1705h
        MOVX   A,@DPTR
        JNB    ACC.7,st_ide_sense       ; ROM: set for ATA pass-through
        LCALL  residue_sub_xfer
st_ide_sense:
        LCALL  rom_sense_clear
st_to_csw:
        MOV    DPTR,#X_CMD_STATE
        SJMP   state_3
st_busy_pio:
        ACALL  idle_reset
        AJMP   main_tail
st_pio:
        MOV    DPTR,#8031h
        MOVX   A,@DPTR
        RLC    A
        MOV    DPTR,#1706h
        MOVX   A,@DPTR
        JC     st_pio_go
        JNB    ACC.0,st_busy_pio
st_pio_go:
        ANL    A,#0FEh
        MOVX   @DPTR,A
        MOV    DPTR,#8000h
        MOVX   A,@DPTR
        ANL    A,#7Fh
        MOVX   @DPTR,A
        ACALL  pata_pio_data_phase
        MOV    A,R7
        JNZ    st_ide_ret
st_to_csw_halt:
        LCALL  rom_usb_ep_halted
        MOV    A,R7
        MOV    DPTR,#X_CMD_STATE
        JZ     state_3
state_1:
        MOV    A,#01h
        SJMP   state_set
state_3:
        MOV    A,#03h
state_set:
        MOVX   @DPTR,A
        AJMP   main_tail

; CSW with the sense for the code in 1701h
st_csw:
        MOV    csw_status,#01h
        MOV    DPTR,#X_SENSE_CODE
        MOVX   A,@DPTR
        CJNE   A,#12h,st_csw_sense
        INC    csw_status               ; 2: phase error
        SJMP   st_csw_send
st_csw_sense:
        MOV    R3,#0
        CJNE   A,#9,st_csw_ascq
        MOV    R3,#03h
st_csw_ascq:
        DEC    A
        CJNE   A,#9,$+3
        JNC    st_csw_good
        RL     A
        MOV    R6,A
        MOV    DPTR,#sense_table
        MOVC   A,@A+DPTR
        JZ     st_csw_good
        MOV    R7,A
        MOV    A,R6
        INC    A
        MOVC   A,@A+DPTR
        MOV    R5,A
        SJMP   st_csw_set
st_csw_good:
        CLR    A
        MOV    csw_status,A
        MOV    R3,A
        MOV    R5,A
        MOV    R7,A
st_csw_set:
        LCALL  rom_set_sense
st_csw_send:
        LCALL  rom_finish_cmd_send_csw
        LCALL  rom_sense_clear
        MOV    DPTR,#X_CMD_STATE
        MOVX   @DPTR,A
        MOV    DPTR,#0512h
        ACALL  clr_bit0
        MOV    DPH,#04h
        ACALL  clr_bit0
        SJMP   main_tail

st_bad_cbw:
        JB     sys_flags.3,st_bad_cbw_wait
        CLR    A
        MOV    DPTR,#X_CMD_STATE
        MOVX   @DPTR,A
        SJMP   main_tail
st_bad_cbw_wait:
        JNB    usb_evt.4,main_tail
        ACALL  dma_kick
        CLR    usb_evt.4
        ACALL  ep_12_clr0

main_tail:
        MOV    DPTR,#0523h
        MOVX   A,@DPTR
        JNB    ACC.4,main_idle
        MOVX   A,@DPTR
        ORL    A,#10h
        MOVX   @DPTR,A
        JNB    dev_flags.6,main_idle
        LCALL  rom_sata_link_reinit
main_idle:
        ; idle spin-down when the idle count reaches the limit
        MOV    DPTR,#X_IDLE_LIMIT
        LCALL  rom_ld32_dptr
        MOV    DPTR,#X_IDLE_COUNT
        LCALL  rom_ld32b_dptr
        CLR    C
        LCALL  rom_c_ulcmp
        JC     main_hotplug
        JB     dev_flags.6,main_hotplug ; already spun down
        JNB    sys_flags.0,main_hotplug
        MOV    A,DMA_CH
        JNZ    main_idle_busy
        MOV    R7,#01h
        ACALL  flush_all_drives
        MOV    A,R7
        JZ     main_idle_none
        SETB   dev_flags.6
main_idle_none:
        ORL    SFR_F1,#01h
        ACALL  ep_12_clr0
        SJMP   main_hotplug
main_idle_busy:
        ACALL  idle_reset
main_hotplug:
        ; SATA drive plugged or unplugged: reconnect when configured, else
        ; detect the drives again
        JNB    dev_flags.0,main_hp_absent
        LCALL  det_state_xor5
        JZ     main_hp_absent
        LCALL  sata_det
        JNZ    main_again
        SJMP   main_hp_changed
main_hp_absent:
        LCALL  sata_det
        JZ     main_again
main_hp_changed:
        JB     sys_flags.0,main_hp_reconnect
        ACALL  drive_init
        SJMP   main_again
main_hp_reconnect:
        LCALL  rom_usb_reconnect
main_again:
        AJMP   main_poll

; Sense key and ASC for codes 1..9 in 1701h (ASCQ 3 for code 9, else 0)
sense_table:
        DB     05h, 24h                 ; 1: invalid field in CDB
        DB     05h, 20h                 ; 2: invalid command operation code
        DB     02h, 3Ah                 ; 3: medium not present
        DB     04h, 4Bh                 ; 4: data phase error
        DB     03h, 12h                 ; 5: address mark not found
        DB     0, 0, 0, 0, 0, 0         ; 6..8: good status
        DB     04h, 08h                 ; 9: LUN communication CRC error

; Restart the idle spin-down count
idle_reset:
        MOV    DPTR,#X_IDLE_COUNT
        LCALL  rom_zero3
        MOVX   @DPTR,A                  ; 32-bit zero, A = 0
        RET

; Start the USB DMA and wait for it
dma_kick:
        ORL    DMA_CTRL,#80h
dma_kick_wait:
        MOV    A,DMA_CTRL
        JB     ACC.7,dma_kick_wait
        RET

; Clear bit 0 at the endpoint block [8Dh:8Eh] + 12h
ep_12_clr0:
        LCALL  rom_ep_base
        ADD    A,#12h
        LCALL  rom_dptr_r6_a
clr_bit0:
        MOVX   A,@DPTR
        ANL    A,#0FEh
        MOVX   @DPTR,A
        RET

; Replaces ROM pata_pio_data_phase (hook 12 default): the IDE PIO data phase
; stopped (8000h.7). Settle the residue, then start the next block or finish.
; R7 = 1: next block started, 0: done, sense code set
pata_pio_data_phase:
        ACALL  pio_counts
        CLR    A
        MOV    R7,A
        MOV    R6,A
        LCALL  rom_pata_dma_mode
        MOV    A,cbw_flags
        JNB    ACC.7,pio_out
        ACALL  pio_status
        JC     pio_in_err
        LCALL  cmp32_pio
        JNZ    pio_in_short
        LCALL  ld32_residue
        JNZ    pio_next
pio_in_wait:
        JB     usb_evt.1,pio_in_end
        MOV    A,DMA_CH
        JNZ    pio_in_wait
pio_in_end:
        LCALL  clr_pio_err
        AJMP   pio_ok
pio_in_short:
        MOV    A,v57
        ORL    A,v58
        ORL    A,v59
        JZ     pio_in_none
        LCALL  cmp32_pio
        JNC    pio_in_over
        LCALL  short_delay
        LCALL  rom_wait_dma_done
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        MOV    DPTR,#04A0h
        JNB    ACC.7,pio_in_ep
        MOV    DPH,#05h
pio_in_ep:
        MOVX   A,@DPTR
        ORL    A,#08h
        MOVX   @DPTR,A
        LCALL  rom_usb_wait_ep_ready
        LCALL  rom_ide_8028_set1
        SJMP   pio_rest
pio_in_over:
        LCALL  rom_ide_8028_set1
        LCALL  short_delay
        LCALL  rom_wait_dma_done
        LCALL  rom_residue_zero
        SJMP   pio_fail
pio_in_err:
        MOV    R7,#02h
        LCALL  rom_ide_read_regs
pio_in_none:
        LCALL  pata_dma_abort_all
        LCALL  rom_halt_bulk_in
pio_rest:
        LCALL  residue_add_rest
        SJMP   pio_fail

; More data to move: next PIO block. R7 = 1
pio_next:
        LCALL  chs_rw_pio
; residue -= transferred; if anything is left, step the LBA on. R7 = 1
xfer_next:
        LCALL  residue_sub_xfer
        JZ     xfer_next_done
        LCALL  rom_ld32_xferlen
        LCALL  rom_advance_lba
xfer_next_done:
        MOV    R7,#01h
        RET

pio_out:
        LCALL  cmp32_pio
        JZ     pio_out_all
        LCALL  pata_dma_abort_all
        LCALL  residue_add_rest
        MOV    R2,#10h
        LCALL  rest_above
        JC     pio_out_halt
        MOV    R2,#04h
        LCALL  rest_above
        JNC    pio_out_err
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        JB     ACC.7,pio_out_err
pio_out_halt:
        LCALL  rom_halt_bulk_out
pio_out_err:
        LCALL  rom_set_1706_bit5
        SJMP   pio_out_status
pio_out_all:
        LCALL  ld32_residue
        JNZ    pio_next
        LCALL  clr_pio_err
pio_out_status:
        ACALL  pio_status
        JNC    pio_finish
pio_fail:
        LCALL  rom_set_1706_bit5
pio_finish:
        MOV    DPTR,#1706h
        MOVX   A,@DPTR
        JNB    ACC.5,pio_ok
        LCALL  rom_clr_bit5_sense_9
        SJMP   pio_done
pio_ok:
        LCALL  rom_sense_clear
pio_done:
        MOV    R7,#00h
        RET

; Wait for the drive, C = ERR. On an interface CRC error (84h) the ROM
; updates the drive's transfer flags; it uses v56..v5B as scratch, so the
; counts are read again.
pio_status:
        LCALL  rom_ide_wait
        MOV    A,R7
        RRC    A
        JNC    pio_status_ret
        LCALL  rom_ide_read_error
        CJNE   A,#84h,pio_status_err
        MOV    R5,#01h
        MOV    R7,cur_dev
        LCALL  rom_pata_dev_flags_update_a
        ACALL  pio_counts
pio_status_err:
        SETB   C
pio_status_ret:
        RET

; v56..v59 = bytes done (8035h..8037h), v2D..v30 = block length
; (8023h..8025h), big endian. Read high byte first like the Keil code did.
pio_counts:
        MOV    DPTR,#8037h
        MOV    R0,#v56
        ACALL  ld24_be
        MOV    DPL,#25h
        MOV    R0,#v2D
ld24_be:
        MOV    @R0,#0
        MOV    R2,#3
ld24_be_byte:
        INC    R0
        MOVX   A,@DPTR
        MOV    @R0,A
        DEC    DPL
        DJNZ   R2,ld24_be_byte
        RET

; the drive rejected or failed the command: only an interface CRC error is
; the link's fault, anything else would drop the link to Gen1 for good
st_sata_ata_err:
        JB     dev_flags.4,st_sata_err_far ; ATAPI: error is the sense key
        INC    DPTR
        MOVX   A,@DPTR                  ; D2H error
        JNB    ACC.7,st_sata_drive_err
st_sata_err_far:
        AJMP   st_sata_err              ; ICRC
st_sata_drive_err:
        ; rw_complete halts bulk-in, which without a data stage leaves the
        ; host waiting for a CSW
        LCALL  rom_cmp_cbwlen_zero
        JNZ    st_sata_drive_data
        LCALL  rom_residue_zero
        SJMP   st_sata_drive_sense
st_sata_drive_data:
        LCALL  rom_sata_rw_complete
st_sata_drive_sense:
        MOV    R7,#05h                 ; MEDIUM ERROR, see st_ide_done
        MOV    A,cdb0
        CJNE   A,#85h,st_sata_ata_12
        SJMP   st_sata_ata_pt
st_sata_ata_12:
        CJNE   A,#0A1h,st_sata_ata_set
st_sata_ata_pt:
        MOV    A,cdb1
        ANL    A,#01h                   ; extend
        RR     A
        INC    A
        MOV    ata_ret,A                ; registers from ata_request_sense
        MOV    R7,A
st_sata_ata_set:
        MOV    A,R7
        ANL    A,#7Fh
        MOV    DPTR,#X_SENSE_CODE
        MOVX   @DPTR,A
        AJMP   st_to_csw_halt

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
        LCALL  rom_delay_r7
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
        LJMP   rom_delay_r7

; SATA detect, then PATA bus init
drive_init:
        CLR    A
        MOV    num_devices,A
        LCALL  storage_init
        LCALL  ide_nien_clear
        LJMP   chs_bus_init

; IDENTIFY DEVICE (R7 = ECh) or IDENTIFY PACKET DEVICE (A1h) to the SATA
; drive; ATA allows 31 s busy, wait that long. C = 1: done
sata_identify:
        LCALL  rom_clr_v62_v66          ; A = 0
        MOV    R3,A
        MOV    R5,A
        LCALL  rom_sata_build_h2d_fis
        CLR    A
        MOV    R7,A
        MOV    R6,#02h
        MOV    R5,A
        MOV    R4,A
        ACALL  sata_issue
        CLR    A
        MOV    DMA_LEN3,A
        MOV    DMA_LEN2,A
        MOV    DMA_LEN1,#02h
        MOV    DMA_LEN0,A
        MOV    DMA_CH,#41h
        MOV    v5C,#125                 ; x 250 ms
id_outer:
        MOV    wait_cnt,#250
id_poll:
        MOV    DPTR,#X_SATA_BUSY
        MOVX   A,@DPTR
        JNB    ACC.0,id_done
        LCALL  rom_delay_1ms
        DJNZ   wait_cnt,id_poll
        DJNZ   v5C,id_outer
        LCALL  rom_wait_dma_done
        CLR    C
        RET
id_done:
        JB     dev_flags.4,id_udma
        LCALL  rom_sata_parse_capacity
        LCALL  rom_build_inquiry_strings
        LCALL  rom_read_reg900_flags
id_udma:
        LCALL  rom_store_udma_mode
        SETB   C
        RET

; R4..R7 = transfer length, then send the H2D FIS at 9058h
sata_issue:
        LCALL  rom_sata_set_xfer_len
        MOV    R5,#14h
        MOV    R7,#80h
        LJMP   rom_sata_start_cmd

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
        ACALL  sata_comreset
L_F743:
        LCALL  pata_dma_abort_all
        MOV    A,DMA_CH
        JZ     L_F759
        LCALL  rom_pata_any_drive
        JZ     L_F759
        LCALL  ide_nien_clear
        LCALL  rom_pata_soft_reset
        LCALL  chs_set_xfer_modes
L_F759:
        CLR    A
        MOV    R0,#91h
        MOV    @R0,A
        MOV    DPTR,#0503h
        MOVX   A,@DPTR
        ANL    A,#0F0h
        MOVX   @DPTR,A
        CLR    usb_evt.1
        ANL    sys_flags,#0E0h
        ACALL  idle_reset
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
        JB     dev_flags.6,L_F7DF
        ACALL  idle_reset
        MOV    A,usb_evt
        ANL    A,#13h
        JNZ    L_F7DF
        JNB    sys_flags.0,L_F7DF
        SETB   dev_flags.6
        MOV    DPTR,#17A0h
        MOV    A,dev_flags
        MOVX   @DPTR,A
        MOV    R7,#01h
        SJMP   L_F7DC
L_F7D5:
        JNB    sys_flags.0,L_F7DF
        CLR    A
        MOV    R7,A
L_F7DC:
        ACALL  flush_all_drives
L_F7DF:
        MOV    DPTR,#0421h
        LCALL  rom_anl7f_pulse_402
        MOV    DPTR,#0503h
        MOVX   A,@DPTR
        ANL    A,#0F3h
        LJMP   rom_movx_nop8_ret

; ATA PASS-THROUGH(12/16) without data on SATA: H2D FIS straight from the
; CDB. The ROM's own path sets up a zero-length DMA and hangs.
sat_nondata_sata:
        CLR    dev_flags.5
        MOV    R0,#94h
        MOV    @R0,#01h
        MOV    R5,#14h
        MOV    R4,#00h
        MOV    R7,#58h
        MOV    R6,#90h
        LCALL  rom_xdata_zero
        LCALL  rom_h2d_fis_header
        INC    DPTR
        MOV    A,cdb2
        JNB    ACC.5,L_FIS_NO_CK        ; CK_COND: return the ATA registers
        MOV    A,cdb1
        ANL    A,#01h                   ; extend (reserved in the 12-byte form)
        RR     A
        INC    A
        MOV    ata_ret,A                ; 1, 81h: 48-bit
L_FIS_NO_CK:
        MOV    R3,#0
        MOV    A,cdb0
        CJNE   A,#85h,L_FIS_12
        MOV    R3,#FIS_SAT16 - FIS_SAT12
L_FIS_12:
        MOV    R2,#FIS_SAT16 - FIS_SAT12
L_FIS_BYTE:
        MOV    A,R3
        ADD    A,#LOW (FIS_SAT12 - ($ + 3))
        MOVC   A,@A+PC
        JZ     L_FIS_NEXT
        MOV    R0,A
        MOV    A,@R0
        MOVX   @DPTR,A
L_FIS_NEXT:
        INC    DPTR
        INC    R3
        DJNZ   R2,L_FIS_BYTE
        CLR    A
        MOV    R7,A
        MOV    R6,A
        MOV    R5,A
        MOV    R4,A
        ACALL  sata_issue
        LJMP   rom_cmd_state_2

; IRAM address of the CDB byte for H2D FIS bytes 2..15, 0 = leave 0:
; command, features, LBA 0..2, device, LBA 3..5, features exp, count,
; count exp, ICC, control
FIS_SAT12:
        DB     cdb9, cdb3, cdb5, cdb6, cdb7, cdb8, 0, 0, 0, 0, cdb4, 0, 0, cdb11
FIS_SAT16:
        DB     cdb14, cdb4, cdb8, cdb10, cdb12, cdb13, cdb7, cdb9, cdb11, cdb3
        DB     cdb6, cdb5, 0, cdb15

; Runs before ROM handle_cbw: 4K flag, ATA pass-through, READ CAPACITY(16)
cbw_prefilter:
        ; 280h bit 3: 4K sector emulation (IRAM 92h bit 2) applies, LUN 0 only
        MOV    R0,#92h
        MOV    A,@R0
        MOV    C,ACC.2
        MOV    DPTR,#X_CBW_LUN
        MOVX   A,@DPTR
        JZ     prefilter_lun0
        CLR    C
prefilter_lun0:
        MOV    DPTR,#0280h
        MOVX   A,@DPTR
        MOV    ACC.3,C
        MOVX   @DPTR,A
        MOV    DPTR,#X_CBW_CDB
        MOVX   A,@DPTR
IF RC16_4K
        CJNE   A,#9Eh,prefilter_not_rc16
        LJMP   L_F927
prefilter_not_rc16:
ENDIF
        CJNE   A,#12h,prefilter_not_inq
        SJMP   inquiry
prefilter_not_inq:
        CJNE   A,#1Ah,prefilter_not_ms6
        AJMP   mode_sense
prefilter_not_ms6:
        CJNE   A,#5Ah,prefilter_not_ms10
        AJMP   mode_sense
prefilter_not_ms10:
        CJNE   A,#85h,prefilter_not16
        SJMP   prefilter_sat
prefilter_not16:
        CJNE   A,#0A1h,to_handle_cbw
prefilter_sat:
        LCALL  parse_cbw
        LCALL  rom_cmp_cbwlen_zero
        MOV    B,A                      ; 0: no data
        LCALL  rom_cur_dev_type
        CJNE   A,#2,$+3
        JC     prefilter_not_ide
        CJNE   A,#4,$+3
        JC     prefilter_ide            ; 2, 3: IDE master, slave
prefilter_not_ide:
        XCH    A,B
        JNZ    to_handle_cbw            ; with data: the ROM's pass-through
        XCH    A,B
        CJNE   A,#01h,prefilter_other
        JB     dev_flags.4,to_handle_cbw ; ATAPI
        AJMP   sat_nondata_sata
prefilter_ide:
        PUSH   B
        ADD    A,#0FEh
        LCALL  ide_atapi
        POP    B
        JC     to_handle_cbw
        MOV    A,B
        JNZ    prefilter_ide_data
        LJMP   ide_nondata
prefilter_ide_data:
        LJMP   ide_pio_in
prefilter_other:
        MOV    DPTR,#X_CBW_FLAGS
        MOVX   A,@DPTR
        ORL    A,#80h
        MOVX   @DPTR,A
to_handle_cbw:
        LJMP   rom_handle_cbw
IF RC16_4K
L_F927:
        LCALL  parse_cbw
        LCALL  rom_cur_dev_type
        CJNE   A,#01h,to_handle_cbw
        JB     dev_flags.4,to_handle_cbw
        LCALL  read_capacity16
        SJMP   csw_next_state
ENDIF

; Standard INQUIRY for a SATA or IDE hard disk. The ROM's reply has IDENTIFY
; words 0-3 as its header (IDE, no length) and for the SATA drive the model of
; the IDE drive it last asked. Optical drives and vendor strings from the
; settings stay with the ROM
inquiry:
        LCALL  parse_cbw
        MOV    A,cdb1
        JB     ACC.0,to_handle_cbw      ; EVPD
        JB     opt_flags.7,to_handle_cbw
        ACALL  hard_disk
        JNC    to_handle_cbw
        CJNE   A,#01h,inq_ide
        JNB    opt_flags.0,to_handle_cbw ; not identified (yet)
        MOV    R6,#HIGH X_IDENTIFY      ; the ROM keeps the SATA drive's here
        SJMP   inq_build
inq_ide:
        MOV    R7,cur_dev
        LCALL  rom_pata_identify        ; to X_BUF
        MOV    R6,#HIGH X_BUF
inq_build:
        ; vendor and product: the model (word 27), revision: the firmware (word 23)
        MOV    A,R6
        PUSH   ACC
        MOV    R7,#36h
        MOV    R5,#08h
        MOV    R3,#24
        ACALL  inq_copy
        POP    ACC
        MOV    R6,A
        MOV    R7,#2Eh
        MOV    R5,#20h
        MOV    R3,#4
        ACALL  inq_copy
        ; disk, not removable, version 0 as from the ROM, format 2, 31 more bytes
        MOV    DPTR,#X_BUF + 7
        CLR    A
inq_header:
        MOVX   @DPTR,A
        DJNZ   DPL,inq_header
        MOVX   @DPTR,A
        MOV    DPL,#03h
        MOV    A,#02h
        MOVX   @DPTR,A
        INC    DPTR
        MOV    A,#1Fh
        MOVX   @DPTR,A
        MOV    R7,#36

; Send R7 bytes of X_BUF, or what the host asked for if less; residue for the
; rest, the bulk-in pipe halted if the host wanted more
reply_r7:
        MOV    v56,R7
        CLR    A
        LCALL  rom_cmp_cbwlen           ; C: the host wants less
        JNC    reply_send
        MOV    v56,cbw_len_b0
reply_send:
        CLR    C
        MOV    A,cbw_len_b0
        SUBB   A,v56
        MOV    R7,A
        MOV    A,cbw_len_b1
        SUBB   A,#0
        MOV    R6,A
        MOV    A,cbw_len_b2
        SUBB   A,#0
        MOV    R5,A
        MOV    A,cbw_len_b3
        SUBB   A,#0
        MOV    R4,A
        LCALL  rom_st32_residue
        LCALL  rom_sense_send_v56       ; halts bulk-in if the host wanted more
        AJMP   csw_next_state

; MODE SENSE(6)/(10) of a SATA or IDE hard disk, pages 08h and 3Fh: the ROM
; has no caching page (hosts then assume no write cache and never send
; SYNCHRONIZE CACHE, which the ROM turns into FLUSH CACHE). This adds one with
; WCE to the ROM's pages; other pages stay with the ROM
mode_sense:
        LCALL  parse_cbw
        ACALL  hard_disk
        JNC    ms_rom
        MOV    A,cdb3                   ; subpage
        JNZ    ms_rom
        MOV    A,cdb2
        ANL    A,#3Fh
        CJNE   A,#08h,ms_all
        SJMP   ms_build
ms_all:
        CJNE   A,#3Fh,ms_rom
ms_build:
        LCALL  rom_regs_x_buf_80
        LCALL  rom_xdata_zero
        MOV    R4,#3                    ; table entries
        MOV    R3,#20                   ; page bytes
        MOV    A,cdb2
        JNB    ACC.5,ms_header          ; 08h, else 3Fh
        MOV    R4,#10
        MOV    R3,#76
ms_header:
        MOV    R5,#4                    ; header of MODE SENSE(6)
        MOV    A,cdb0
        CJNE   A,#5Ah,ms_wp
        MOV    R5,#8
ms_wp:
        MOV    DPH,#HIGH X_BUF
        JNB    hw_flags.3,ms_pages
        MOV    A,R5                     ; write protected: header byte 2 or 3
        RR     A
        RR     A
        INC    A
        MOV    DPL,A
        MOV    A,#80h
        MOVX   @DPTR,A
ms_pages:
        MOV    R2,#0
ms_entry:
        MOV    DPTR,#ms_table
        MOV    A,R2
        MOVC   A,@A+DPTR
        ADD    A,R5
        MOV    R1,A
        INC    R2
        MOV    A,R2
        MOVC   A,@A+DPTR
        INC    R2
        MOV    DPH,#HIGH X_BUF
        MOV    DPL,R1
        MOVX   @DPTR,A
        DJNZ   R4,ms_entry
        ; mode data length: byte 0, or bytes 0..1, counts what follows it
        MOV    A,R5
        ADD    A,R3
        MOV    R7,A
        MOV    DPL,#0
        CJNE   R5,#8,ms_len
        INC    DPL
ms_len:
        CLR    C
        SUBB   A,DPL
        DEC    A
        MOVX   @DPTR,A
        AJMP   reply_r7
ms_rom:
        LJMP   rom_handle_cbw

; Page offset, value: caching (WCE), then the ROM's control, protocol
; specific and power condition pages
ms_table:
        DB      0,08h, 1,12h, 2,04h
        DB      20,0Ah, 21,0Ah
        DB      32,18h, 33,02h, 34,08h
        DB      36,1Ah, 37,26h

; C = 1: the CBW's LUN is a SATA or IDE hard disk (not optical), A = its
; device type
hard_disk:
        LCALL  rom_cur_dev_type
        MOV    R7,A
        CJNE   A,#01h,hd_ide
        MOV    C,dev_flags.4
        CPL    C
        RET
hd_ide:
        ADD    A,#0FEh                  ; 0: master, 1: slave
        CJNE   A,#2,$+3
        JNC    hd_ret
        LCALL  ide_atapi
        CPL    C
hd_ret:
        MOV    A,R7
        RET

; R3 bytes of ATA string from R6:R7 to X_BUF + R5, byte pairs swapped
inq_copy:
        MOV    R4,#HIGH X_BUF
        MOV    R2,#0
        MOV    v67,#1
        LJMP   rom_xdata_copy_swap

; Next BOT state after a command answered here: 1 if the host has to clear
; a halt first, else 3 (send the CSW)
csw_next_state:
        LCALL  rom_usb_ep_halted
        MOV    A,R7
        MOV    DPTR,#X_CMD_STATE
        JZ     csw_next_3
        MOV    A,#01h
        SJMP   csw_next_set
csw_next_3:
        MOV    A,#03h
csw_next_set:
        MOVX   @DPTR,A
        RET

; Flush the SATA and both IDE drives; R7 = 1: also STANDBY IMMEDIATE.
; R7 = 1 if there was any drive
flush_all_drives:
        MOV    v54,R7
        MOV    v56,#0
        JNB    dev_flags.0,flush_ide
        LCALL  det_state_xor5
        JZ     flush_ide
        MOV    v56,#01h
        MOV    R7,#01h
        LCALL  rom_flush_cache
        MOV    A,v54
        JZ     flush_ide
        LCALL  rom_sata_standby               ; SATA STANDBY IMMEDIATE
flush_ide:
        MOV    v55,#0
flush_ide_drive:
        MOV    R7,v55
        LCALL  rom_dev_flags_r7
        JNB    ACC.0,flush_ide_next
        MOV    v56,#01h
        MOV    A,v55
        ADD    A,#02h
        MOV    R7,A                     ; 2: master, 3: slave
        LCALL  rom_flush_cache
        MOV    A,v54
        JZ     flush_ide_next
        MOV    R7,v55
        LCALL  rom_dev_select_r7
        MOV    R7,A
        MOV    R5,#0E0h                 ; STANDBY IMMEDIATE
        LCALL  rom_pata_cmd_nodata
flush_ide_next:
        INC    v55
        MOV    A,v55
        CJNE   A,#2,flush_ide_drive
        MOV    R7,v56
        RET

ide_nien_clear:
        MOV    DPTR,#8000h
        MOVX   A,@DPTR
        ANL    A,#0F7h
        MOVX   @DPTR,A
        LJMP   rom_delay_1ms

pata_dma_abort_all:
        LCALL  rom_pata_dma_abort
        LCALL  rom_wait_dma_done
        LCALL  rom_usb_bulk_rearm
        LJMP   rom_ide_8028_set1

IF RC16_4K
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
        LCALL  rom_halt_bulk_in
        MOV    R7,#01h
        RET
L_FA1F:
        MOV    R6,#08h
        MOV    R7,#00h
        MOV    R5,#80h
        MOV    R4,#00h
        LCALL  rom_xdata_zero
        MOV    DPTR,#17B1h
        LCALL  rom_ld32_dptr
        MOV    DPTR,#X_BUF
        LCALL  rom_c_lstxdata
        MOV    DPTR,#17ADh
        LCALL  rom_ld32_dptr
        MOV    DPTR,#0804h
        LCALL  rom_c_lstxdata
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
        LCALL  rom_c_lstxdata
        CLR    A
        MOV    R7,#20h
        LCALL  rom_cmp_cbwlen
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
        LCALL  rom_halt_bulk_in
L_FAAE:
        MOV    R7,#00h
        RET
ENDIF

; At least 250 cycles
short_delay:
        MOV    R7,#0
        DJNZ   R7,$
        RET

; residue -= bytes transferred (172Eh). R4..R7 = residue, A = 0 if none left
residue_sub_xfer:
        MOV    DPTR,#X_XFER_DONE
        LCALL  rom_ld32b_dptr
        ACALL  ld32_residue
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
        LCALL  rom_st32_residue
        SJMP   or32

; R4..R7 = residue, A = 0 if it is 0
ld32_residue:
        MOV    DPTR,#X_RESIDUE
        LCALL  rom_ld32_dptr
or32:
        MOV    A,R4
        ORL    A,R5
        ORL    A,R6
        ORL    A,R7
        RET

; residue += length - done
residue_add_rest:
        LCALL  rom_ld32b_residue
        ACALL  sub32_pio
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
        LJMP   rom_st32_residue

; C = length - done > R2 * 100h
rest_above:
        ACALL  sub32_pio
        CLR    A
        MOV    R3,A
        MOV    R1,A
        MOV    R0,A
        CLR    C
        LJMP   rom_c_ulcmp

; R4..R7 = length - done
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

; A = 0 if length = done, C = done < length
cmp32_pio:
        MOV    R7,v30
        MOV    R6,v2F
        MOV    R5,v2E
        MOV    R4,v2D
        MOV    R3,v59
        MOV    R2,v58
        MOV    R1,v57
        MOV    R0,v56
        CLR    C
        LJMP   rom_c_ulcmp

; A = SStatus DET (0 = no device)
sata_det:
        MOV    DPTR,#X_SATA_SSTATUS
        MOVX   A,@DPTR
        ANL    A,#0Fh
        RET

clr_pio_err:
        MOV    DPTR,#1706h
        MOVX   A,@DPTR
        ANL    A,#0DFh
        MOVX   @DPTR,A
        RET

; A = 0 if DET_STATE is 5 (no drive)
det_state_xor5:
        MOV    DPTR,#X_DET_STATE
        MOVX   A,@DPTR
        XRL    A,#05h
        RET

; Copy the CBW at 800h to IRAM: tag (also to v2D..v30, as the ROM does),
; data length big endian, then flags, LUN, CDB length and CDB
parse_cbw:
        MOV    DPTR,#X_BUF + 4
        MOV    R0,#v2D
parse_cbw_byte:
        CJNE   R0,#cbw_tag0,parse_cbw_copy
        MOV    DPL,#LOW (X_BUF + 4)
parse_cbw_copy:
        MOVX   A,@DPTR
        MOV    @R0,A
        INC    DPTR
        INC    R0
        CJNE   R0,#cbw_tag3 + 1,parse_cbw_byte
        ; the length arrived little endian at cbw_len_b3..b0
        MOV    A,cbw_len_b3
        XCH    A,cbw_len_b0
        MOV    cbw_len_b3,A
        MOV    A,cbw_len_b2
        XCH    A,cbw_len_b1
        MOV    cbw_len_b2,A
        RET

; Hook 2: SATA detection. 179Dh: 1 = look for a drive (retries COMRESET
; until it answers), 3 = linked, 4 = identified, 5 = none
si_ret:
        RET
storage_init:
        JB     dev_flags.0,si_ret
        MOV    DPTR,#X_DET_STATE
        MOVX   A,@DPTR
        MOV    v58,#0
        CJNE   A,#3,si_not_linked
        SJMP   si_sig
si_not_linked:
        CJNE   A,#1,si_ret
        INC    v58
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        JNB    ACC.1,si_poll_det
si_wait_det:
        ACALL  sata_det
        JZ     si_wait_det
si_wait_sig:
        MOV    DPTR,#X_SATA_SIG
        MOVX   A,@DPTR
        CPL    A
        JZ     si_wait_sig
        SJMP   si_sig
si_poll_det:
        MOV    v57,#100
si_poll_det_1:
        ACALL  sata_det
        JNZ    si_linked
        LCALL  rom_delay_1ms
        DJNZ   v57,si_poll_det_1
        LJMP   rom_det_state_5
si_linked:
        MOV    DPTR,#X_DET_STATE
        MOV    A,#03h
        MOVX   @DPTR,A
        MOV    A,#dev_type0
        ADD    A,num_devices
        MOV    R0,A
        MOV    @R0,#01h                 ; SATA
        INC    num_devices
        MOV    R7,#28h
        LCALL  rom_delay_r7
si_sig:
        MOV    v57,#0
si_retry:
        MOV    A,v58
        JNZ    si_try
        MOV    A,v57
        CJNE   A,#8,$+3
        JNC    si_ret
si_try:
        ACALL  sata_sig
        JNZ    si_found
        ; COMRESET, at Gen1 from the 6th try unless retrying until found
        MOV    R7,#0
        MOV    A,v58
        JNZ    si_reset
        MOV    A,v57
        CJNE   A,#5,$+3
        JC     si_reset
        INC    R7
si_reset:
        LCALL  sata_comreset
        ACALL  sata_wait_signature
        INC    v57
        SJMP   si_retry
si_found:
        ORL    dev_flags,#03h
        MOV    R0,#93h
        MOV    A,@R0
        ANL    A,#0FEh
        MOV    @R0,A
        ; ATAPI (14h EBh) or SEMB (3Ch C3h) signature
        CLR    dev_flags.4
        MOV    A,v55
        XRL    A,#3Ch
        JZ     si_atapi
        XRL    A,#3Ch XOR 14h
        JZ     si_atapi
        MOV    A,v56
        XRL    A,#0C3h
        JZ     si_atapi
        XRL    A,#0C3h XOR 0EBh
        JNZ    si_ata
si_atapi:
        SETB   dev_flags.4
si_ata:
        LCALL  rom_set_732_bit0
        MOV    R7,#10h
        LCALL  rom_device_type_match
        MOV    A,R7
        MOV    R7,#0ECh                 ; IDENTIFY DEVICE
        JZ     si_identify
        ANL    sys_flags,#9Fh
        MOV    R0,#92h
        MOV    A,@R0
        ANL    A,#0FEh
        MOV    @R0,A
        MOV    R7,#0A1h                 ; IDENTIFY PACKET DEVICE
si_identify:
        LCALL  sata_identify
        JNC    si_identify_failed
        MOV    DPTR,#0604h
        MOVX   A,@DPTR
        ORL    A,#02h
        MOVX   @DPTR,A
        LCALL  rom_sata_enable_irqs
        SETB   opt_flags.1
        LJMP   rom_det_state_4
si_identify_failed:
        MOV    v57,#05h
        MOV    R7,#01h
        SJMP   si_reset

; Wait up to 31 s for the drive's signature after COMRESET. Large drives
; (e.g. 6 TB) take seconds, resetting again too early never lets them finish.
sata_wait_signature:
        MOV    v59,#31
sig_outer:
        MOV    wait_cnt,#100
sig_poll:
        ACALL  sata_sig
        JNZ    sig_done
        MOV    R7,#10
        LCALL  rom_delay_r7
        DJNZ   wait_cnt,sig_poll
        DJNZ   v59,sig_outer
sig_done:
        RET

; v55, v56 = signature LBA mid/high; A = 0 while there is none (all FFh)
sata_sig:
        MOV    DPTR,#X_SATA_SIG
        MOVX   A,@DPTR
        MOV    R6,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    v55,A
        INC    DPTR
        MOVX   A,@DPTR
        MOV    v56,A
        ANL    A,v55
        ANL    A,R6
        CPL    A
        RET

; Hook 13: ROM power_mode_set plus 106h |= 83h for SATA-only standby.
; R7 = 8: active, else idle
power_mode_set:
        CJNE   R7,#08h,pm_idle
        SETB   dev_flags.3
        MOV    DPTR,#1705h
        MOVX   A,@DPTR
        JNB    ACC.3,pm_active
        JNB    dev_flags.0,pm_active
        LCALL  rom_pata_any_drive
        JNZ    pm_active
        MOV    DPTR,#0106h
        MOVX   A,@DPTR
        ORL    A,#83h
        SJMP   pm_active_set
pm_active:
        ACALL  pm_ide_modes
        MOV    DPTR,#0106h
        MOVX   A,@DPTR
        ANL    A,#0FEh
pm_active_set:
        MOVX   @DPTR,A
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        ORL    A,#10h
        SJMP   pm_done
pm_idle:
        CLR    dev_flags.3
        ACALL  pm_ide_modes
        MOV    DPTR,#X_SYSCTL
        MOVX   A,@DPTR
        ANL    A,#0EFh
pm_done:
        MOVX   @DPTR,A
        LJMP   rom_nop4_ret

; Configured with an IDE drive: program its transfer mode again
pm_ide_modes:
        LCALL  rom_pata_any_drive
        JZ     gpio_led_stub
        JNB    sys_flags.0,gpio_led_stub
        AJMP   chs_set_xfer_modes

; Hook 14: swallows every ROM gpio_led_set call
gpio_led_stub:
        RET

$INCLUDE(chs.a51)

        IF $ > 0FFF5h
        DB      CODE_RUNS_INTO_FOOTER
        ENDIF
        ORG     0FFF5h
        DB      20h,14h,12h,23h         ; build date 2014-12-23, BCD
        DB      VER_HI,VER_LO
        DB      LOW (HIGH HOOKS + LOW HOOKS + VER_HI + VER_LO)
        DB      HIGH HOOKS,LOW HOOKS    ; copied to settings AEh/AFh by the MP tool
        DB      VER_HI,VER_LO

        END
