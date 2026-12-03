; Symbols for the IS611 patch overlay (code F000h-FFFFh, loaded from flash
; into XDATA 7000h-7FFFh). Names follow ida/is611_rom_0937.bin.i64.

; ROM entry points used by the patch (names from the ROM IDB)
rom_read_reg900_flags    CODE 0016h
rom_handle_cbw           CODE 0046h
rom_sata_parse_capacity  CODE 0C0Fh
rom_pata_rw_lba28        CODE 0E04h
rom_pata_data_phase      CODE 182Dh
rom_sata_data_phase      CODE 1E51h
rom_usb_setup_dispatch   CODE 4415h
rom_build_inquiry_strings CODE 455Eh
rom_sata_rw_complete     CODE 4EE4h
rom_sata_link_reinit     CODE 504Ch
rom_ide_wait_not_busy    CODE 512Fh
rom_pata_dev_flags_update_a CODE 545Bh
rom_power_mode_set       CODE 5574h
rom_advance_lba          CODE 5888h
rom_pata_bus_init        CODE 5986h
rom_pata_dev_flags_update_b CODE 59DAh
rom_usb_resume           CODE 5B27h
rom_5BED                 CODE 5BEDh
rom_dma_pata_setup       CODE 5F11h     ; USB DMA of R4..R7 bytes, v6A = 80h: drive to host
rom_sata_build_h2d_fis   CODE 5CEAh
rom_pata_set_xfer_modes  CODE 5D31h
rom_device_type_match    CODE 5DBDh
rom_ide_read_regs        CODE 5E03h
rom_ide_write_regs       CODE 5E47h
rom_sata_set_xfer_len    CODE 5ECEh
rom_flush_cache          CODE 6007h
rom_sata_start_cmd       CODE 6196h
rom_usb_wait_ep_ready    CODE 62FEh
rom_finish_cmd_send_csw  CODE 63C0h
rom_wait_dma_done        CODE 641Dh
rom_pata_dma_mode        CODE 644Ah
rom_xdata_zero           CODE 64F4h
rom_pata_soft_reset      CODE 651Ch
rom_pata_dev_flag2       CODE 662Ch
rom_pata_dma_abort       CODE 6671h
rom_pata_cmd_nodata      CODE 6714h
rom_reset_cmd_state      CODE 6753h
rom_usb_reconnect        CODE 6772h
rom_store_udma_mode      CODE 6807h
rom_usb_ep_halted        CODE 6876h
rom_usb_bulk_rearm       CODE 68F2h
rom_set_sense            CODE 6932h
rom_pata_any_drive       CODE 69D1h
rom_halt_bulk_out        CODE 6A81h     ; endpoint block + 63h = 8, host must clear the halt
rom_halt_bulk_in         CODE 6B27h     ; endpoint block + 41h = 8, host must clear the halt
rom_sata_standby         CODE 6B3Ah     ; STANDBY IMMEDIATE if dev_flags.0
rom_ide_8028_set1        CODE 6B4Bh     ; [8028h] |= 2


; ROM helpers that are byte-identical to helpers in the 0937 overlay
rom_c_ulcmp              CODE 10C5h
rom_c_lshl               CODE 10E9h
rom_c_lstxdata           CODE 10FCh
rom_ide_read_error       CODE 1CBDh
rom_cur_dev_type         CODE 288Eh
rom_cmp_cbwlen_zero      CODE 2A89h
rom_cmp_cbwlen           CODE 2A8Bh
rom_c_ulshr              CODE 10D6h     ; Keil ?C?ULSHR: R4..R7 >>= R0
rom_dec32_a              CODE 27EEh     ; R4..R7 = (R4..R6, A) - 1, call with A = R7
rom_regs_x_buf_80        CODE 27FFh     ; R6:R7 = 800h, R4:R5 = 80h (for rom_xdata_zero)
rom_pata_identify        CODE 6233h     ; IDENTIFY (PACKET) DEVICE on LUN R7, data to 800h
rom_xdata_copy_swap      CODE 533Ah     ; R2:R3 bytes XDATA R6:R7 -> R4:R5, pairs swapped if v67 = 1
rom_csw_ptr              CODE 2AD3h
rom_dptr_r6_a            CODE 2ADCh
rom_ld32_xferlen         CODE 2B20h
rom_ld32_dptr            CODE 2B23h
rom_st32_residue         CODE 2B45h
rom_ide_wait_args        CODE 3707h
rom_ld32b_dptr           CODE 3B1Fh
; ROM entry points used by the CHS code (some are tails of larger functions)
rom_pata_rw_store_len    CODE 0F7Bh     ; pata_rw_lba28: store length v63..v6A, set DMA count
rom_pata_rw_set_count    CODE 0FAFh     ; pata_rw_lba28: DMA count R4..R7, direction
rom_pata_set_xfer_mode   CODE 1FCCh
rom_sense_send_v56       CODE 5256h     ; its tail: send v56 bytes of 800h, halt bulk-in if the CBW wants more
rom_ld32_dptr_a          CODE 2A58h     ; R4..R6,A = BE32 at @DPTR
rom_zero3                CODE 2B2Fh     ; A = 0, @DPTR..+2 = 0, DPTR -> +3
rom_pata_identify_cmd    CODE 4E66h
rom_pata_bus_init_probe  CODE 59A9h     ; pata_bus_init from the bus probe on
rom_pata_issue_taskfile  CODE 5B75h
rom_pata_set_multiple_all CODE 5D41h    ; pata_set_xfer_modes after the timing setup
rom_pata_dma_wait        CODE 539Ch     ; wait up to 3 s for 8022h.0 to clear (ends on bus reset; 1706h.5 set: abort)
rom_pata_dma_off         CODE 668Bh     ; pata_dma_abort tail: 8028h.0 = 0
rom_ide_select_device    CODE 67EAh

; Fragments of ROM functions that end in RET, called for their few
; instructions (the comment is the whole fragment)
rom_delay_r7             CODE 4FD2h     ; R6 = 0, delay_ms
rom_delay_1ms            CODE 5332h     ; R7 = 1, R6 = 0, delay_ms
rom_ide_wait             CODE 5DB6h     ; ide_wait_args, ide_wait_not_busy
rom_sense_9              CODE 1CB0h     ; [1701h] = 9
rom_clr_bit5_sense_9     CODE 1CACh     ; @DPTR &= DFh, [1701h] = 9
rom_sense_clear          CODE 1CB7h     ; A = 0, [1701h] = 0
rom_set_1706_bit5        CODE 41EEh     ; [1706h] |= 20h
rom_det_state_4          CODE 2791h     ; [179Dh] = 4
rom_det_state_5          CODE 26EAh     ; [179Dh] = 5
rom_cmd_state_2          CODE 2A13h     ; [179Eh] = 2
rom_movx_nop8_ret        CODE 4AC6h     ; MOVX @DPTR,A, 8 NOPs
rom_nop4_ret             CODE 4ACBh     ; 4 NOPs
rom_sata_enable_irqs     CODE 2814h     ; 713h &= F7h, &= BFh; 717h |= 08h, |= 40h
rom_set_732_bit0         CODE 28CBh     ; [732h] |= 1
rom_clr_v62_v66          CODE 2808h     ; A = 0, v62..v66 = 0
rom_dev_flags_r7         CODE 3B8Dh     ; DPTR = 1707h + 15 * R7, A = @DPTR (uses B)
rom_dev_select_r7        CODE 3BD5h     ; DPTR = 1725h + R7, A = @DPTR
rom_ld32b_residue        CODE 3B1Ch     ; R0..R3 = [17A1h], big endian
rom_sysctl_set5          CODE 5C9Ah     ; [100h] |= 20h
rom_h2d_fis_header       CODE 3D69h     ; [9058h] = 27h, [9059h] = 80h, DPTR = 9059h
rom_pio_flags_clear      CODE 2ABFh     ; [1706h] &= FEh, &= DFh; R4..R7 = CBW length
rom_cbw_len_r4r7         CODE 2ACAh     ; R4..R7 = CBW length
rom_ep_base              CODE 2B3Eh     ; R0 = 8Eh, R6 = [8Dh], A = [8Eh]
rom_residue_zero         CODE 5B1Ch     ; [17A1h] = 0 (32 bit), A = 0
rom_anl7f_pulse_402      CODE 2AF6h     ; @DPTR &= 7Fh, [402h] = 5 then 0
rom_sense_set_a          CODE 1CB8h     ; [1701h] = A
rom_cmd_state_a          CODE 038Ch     ; [179Eh] = A
rom_power_active         CODE 50B9h     ; R7 = 8, power_mode_set
rom_ide_wait_bsy         CODE 603Dh     ; R7 = 80h, ide_wait_not_busy
rom_anl_df               CODE 3E44h     ; @DPTR &= DFh
rom_orl_10               CODE 1E3Bh     ; @DPTR |= 10h
rom_st32_last_lba        CODE 0DFDh     ; [17ADh] = R4..R7, big endian
rom_ld_r2r3              CODE 3B25h     ; R2, R3 = @DPTR, @DPTR+1
rom_ld_r6_next           CODE 27D7h     ; R6 = @DPTR, DPTR+1, A = @DPTR
rom_next_ld_r6           CODE 27D6h     ; DPTR+1, R6 = @DPTR, DPTR+1, A = @DPTR
rom_or32                 CODE 283Ah     ; A = R4 or R5 or R6 or R7
rom_orl_01               CODE 28CEh     ; @DPTR |= 01h
rom_orl_02               CODE 0BF9h     ; @DPTR |= 02h
rom_orl_08               CODE 6465h     ; @DPTR |= 08h
rom_orl_80               CODE 392Dh     ; @DPTR |= 80h
rom_anl_fe               CODE 0B75h     ; @DPTR &= FEh
rom_anl_fb               CODE 472Bh     ; @DPTR &= FBh
rom_anl_fd               CODE 0C06h     ; @DPTR &= FDh
rom_anl_bf               CODE 4706h     ; @DPTR &= BFh
rom_anl_7f               CODE 4A16h     ; @DPTR &= 7Fh
rom_anl_7f_a             CODE 4A17h     ; @DPTR = A and 7Fh
rom_ide_control          CODE 653Fh     ; DPTR = 8000h, A = [8000h]

; IRAM. Bits named where the code shows what they do.
usb_evt                  DATA 20h       ; 0 setup packet, 1 bus reset, 3 suspend (USB 2),
                                        ; 4 bulk-out data (CBW), 5 suspend (USB 3)
sys_flags                DATA 21h       ; 0 configured, 3 invalid CBW
dev_flags                DATA 22h       ; 0 drive present, 3 active power mode, 4 SATA ATAPI,
                                        ; 5 SATA command error, 6 spun down by the idle timer
hw_flags                 DATA 23h
opt_flags                DATA 2Ch       ; 1 SATA drive identified, 4 resumed from suspend
cbw_len_b3               DATA 31h
cbw_len_b2               DATA 32h
cbw_len_b1               DATA 33h
cbw_len_b0               DATA 34h
cbw_flags                DATA 35h
cur_dev                  DATA 36h
cdb0                     DATA 38h
cdb1                     DATA 39h
cdb2                     DATA 3Ah
cdb3                     DATA 3Bh
cdb4                     DATA 3Ch
cdb5                     DATA 3Dh
cdb6                     DATA 3Eh
cdb7                     DATA 3Fh
cdb8                     DATA 40h
cdb9                     DATA 41h
cdb10                    DATA 42h
cdb11                    DATA 43h
cdb12                    DATA 44h
cdb13                    DATA 45h
cdb14                    DATA 46h
cdb15                    DATA 47h
cbw_tag0                 DATA 48h
cbw_tag1                 DATA 49h
cbw_tag2                 DATA 4Ah
cbw_tag3                 DATA 4Bh
csw_status               DATA 4Ch
num_devices              DATA 4Eh
dev_type0                DATA 4Fh

; IRAM scratch (Keil overlay locals and CBW copies)
v2D                      DATA 2Dh
v2E                      DATA 2Eh
v2F                      DATA 2Fh
v30                      DATA 30h
v53                      DATA 53h
v54                      DATA 54h
v55                      DATA 55h
v56                      DATA 56h
v57                      DATA 57h
v58                      DATA 58h
v59                      DATA 59h
v5A                      DATA 5Ah
v5B                      DATA 5Bh
v5C                      DATA 5Ch
v5D                      DATA 5Dh
v5F                      DATA 5Fh
v62                      DATA 62h
v63                      DATA 63h
v64                      DATA 64h
v65                      DATA 65h
v66                      DATA 66h
v67                      DATA 67h
v6A                      DATA 6Ah
v6B                      DATA 6Bh

; Indirect only: 92h bit 2 4K sector emulation; 93h bit 2 connected at USB 3;
; 94h bit 4 data phase running, bit 0 SATA, bits 1..2 IDE.
; XDATA 1705h bit 7 ATA pass-through; 1706h bit 0 PIO pending, bit 5 PIO error.
ata_ret                  DATA 76h       ; free in ROM and patch
wait_cnt                 DATA 77h       ; free in ROM and patch

; IS611 SFRs (DMA engine; names are guesses)
SFR_F1                   DATA 0F1h
DMA_CTRL                 DATA 0F3h
DMA_LEN0                 DATA 0F4h
DMA_LEN1                 DATA 0F5h
DMA_LEN2                 DATA 0F6h
DMA_LEN3                 DATA 0F7h
DMA_STAT                 DATA 0F9h
DMA_CH                   DATA 0FBh

; XDATA registers and firmware variables
X_SYSCTL                 EQU  0100h
X_SATA_PHY               EQU  0718h
X_SATA_SIG               EQU  0725h
X_SATA_SSTATUS           EQU  0728h
X_SATA_SCTL              EQU  072Ch
X_BUF                    EQU  0800h
X_IDENTIFY               EQU  0A00h     ; copy of the SATA drive's IDENTIFY data (build_inquiry_strings)
X_CBW_FLAGS              EQU  080Ch
X_CBW_LUN                EQU  080Dh
X_CBW_CDB                EQU  080Fh
X_SATA_BUSY              EQU  1113h
X_SENSE_CODE             EQU  1701h
X_XFER_DONE              EQU  172Eh
X_XFER_LEN               EQU  1732h
X_GEN1_LATCH0            EQU  1736h
X_GEN1_LATCH             EQU  1737h
X_DET_STATE              EQU  179Dh
X_CMD_STATE              EQU  179Eh
X_RESIDUE                EQU  17A1h
X_IDLE_LIMIT             EQU  17B5h
X_IDLE_COUNT             EQU  17B9h
X_H2D_FIS                EQU  9058h
