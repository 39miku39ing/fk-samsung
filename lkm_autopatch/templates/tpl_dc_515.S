// Data-driven RAM-only Wired PPS DC Step Charging Unlock template (Clang CFI + SCS + PAC, Linux 5.15)
// Offsets are populated dynamically into .rodata `dc_cfg` by lkm_autopatch.

.section .plt, "ax", @progbits
.p2align 4
    .byte 0

.section .init.plt, "ax", @progbits
.p2align 0
    .byte 0

.section .text.ftrace_trampoline, "ax", @progbits
.p2align 0
    .byte 0

.section .rodata, "a", @progbits
.p2align 3
.globl dc_cfg
.type dc_cfg, %object
dc_cfg:
    .word 0x464B4443            // +0x00 magic 'FKDC'
    .word 0                     // +0x04 off_cable_type
    .word 0                     // +0x08 off_step_chg_step
    .word 0                     // +0x0c off_step_chg_step_num
    .word 0                     // +0x10 off_dc_step_chg_step
    .word 0                     // +0x14 off_dc_vfloat_chg
    .word 0                     // +0x18 off_dc_iin_cnt
    .word 0                     // +0x1c off_age_data_len
    .word 0                     // +0x20 off_dc_iout (mandatory)
    .word 0                     // +0x24 off_dc_vf
    .word 0                     // +0x28 off_dc_cvol
    .word 0                     // +0x2c off_dc_cvol_sub
    .word 0                     // +0x30 off_dc_csoc
    .word 0                     // +0x34 off_sc_curr
    .word 0                     // +0x38 off_sc_vf
    .word 0                     // +0x3c off_sc_cond
    .word 0                     // +0x40 off_sc_cond_sub
    .word 0                     // +0x44 off_sc_csoc
.size dc_cfg, 72

.section .rodata.str1.1, "aMS", @progbits, 1
str_psy:
    .asciz "battery"
str_err_psy:
    .asciz "\0013dc_step_unlock: battery psy not found\n"
str_err_ptr:
    .asciz "\0013dc_step_unlock: null battery/pdata\n"
str_err_val:
    .asciz "\0013dc_step_unlock: validation failed (dc_step=%u age_len=%u iout0=%u), aborting\n"
str_err_row:
    .asciz "\0013dc_step_unlock: invalid iout array/row pointer, aborting\n"
str_ok_dc1:
    .asciz "\0016dc_step_unlock: patched age_len=%u dc_step=%u iout=%u..%u->%u\n"
str_ok_dc2:
    .asciz "\0016dc_step_unlock: mask=0x%x sc_step=%u\n"
str_restored:
    .asciz "\0016dc_step_unlock: restored dc_step=%u mask=0x%x iout0=%u/%u\n"

// Helper macro: branch to label if reg is NULL or IS_ERR (>= -4095)
.macro CHECK_PTR reg, label
    cbz \reg, \label
    cmn \reg, #0xfff
    b.hs \label
.endm

// Helper macro: trigger live step re-evaluation if wired cable_type is active
// Expects x20 = battery, x25 = &dc_cfg
.macro TRIGGER_WIRED_REEVAL lbl_skip
    ldr w9, [x25, #0x04]        // off_cable_type
    cbz w9, \lbl_skip
    ldr w8, [x20, x9]           // battery->cable_type
    cmp w8, #0x26               // PDIC_APDO
    b.eq 91f
    cmp w8, #0x29               // FPDO_DC
    b.eq 91f
    cmp w8, #0x13               // PDIC
    b.eq 91f
    cmp w8, #0x03               // TA
    b.eq 91f
    cmp w8, #0x16               // PDIC_HIGH_POWER / HV_TA
    b.ne \lbl_skip
91:
    ldr w9, [x25, #0x08]        // off_step_chg_step
    cbz w9, 92f
    mov w8, #-1
    str w8, [x20, x9]           // step_chg_step = -1
92:
    ldr w9, [x25, #0x14]        // off_dc_vfloat_chg
    cbz w9, 93f
    strb wzr, [x20, x9]         // dc_step_chg_vfloat_change = 0
93:
    ldr w9, [x25, #0x18]        // off_dc_iin_cnt
    cbz w9, \lbl_skip
    str wzr, [x20, x9]          // dc_step_chg_iin_cnt = 0
.endm

// Helper macro: patch an optional voltage-like 2D table (all cols -> last col), checking [4000, 4600]
// Uses x21=pdata, x22=age_len, x25=&dc_cfg, x28=saved_mask, x16=cols-1
.macro PATCH_VOL_2D mask_bit, cfg_off, orig_sym, stride_shift, cols_reg, lbl_skip
    ldr w9, [x25, #\cfg_off]
    cbz w9, \lbl_skip
    ldr x24, [x21, x9]
    CHECK_PTR x24, \lbl_skip
    mov w8, #0
1:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, \lbl_skip
    add w8, w8, #1
    cmp w8, w22
    b.lo 1b
    ldr x9, [x24]
    ldr w11, [x9, x16, lsl #2]
    mov w12, #4000
    cmp w11, w12
    b.lo \lbl_skip
    mov w12, #4600
    cmp w11, w12
    b.hi \lbl_skip
    mov w8, #0
    adrp x13, \orig_sym
    add x13, x13, :lo12:\orig_sym
2:
    lsl x9, x8, #\stride_shift
    ldr x0, [x24, x8, lsl #3]
    ldr w2, [x0, x16, lsl #2]
    add x4, x13, x9
    mov w1, #0
3:
    ldr w3, [x0, x1, lsl #2]
    str w3, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, \cols_reg
    b.lo 3b
    add w8, w8, #1
    cmp w8, w22
    b.lo 2b
    orr w28, w28, #(1 << \mask_bit)
\lbl_skip:
.endm

// Helper macro: patch an optional SOC 2D table (80, 82, ..., last=90)
.macro PATCH_SOC_2D mask_bit, cfg_off, orig_sym, stride_shift, cols_reg, lbl_skip
    ldr w9, [x25, #\cfg_off]
    cbz w9, \lbl_skip
    ldr x24, [x21, x9]
    CHECK_PTR x24, \lbl_skip
    mov w8, #0
1:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, \lbl_skip
    add w8, w8, #1
    cmp w8, w22
    b.lo 1b
    mov w8, #0
    adrp x13, \orig_sym
    add x13, x13, :lo12:\orig_sym
2:
    lsl x9, x8, #\stride_shift
    ldr x0, [x24, x8, lsl #3]
    add x4, x13, x9
    mov w1, #0
3:
    ldr w3, [x0, x1, lsl #2]
    str w3, [x4, x1, lsl #2]
    cmp w1, w16
    b.eq 4f
    lsl w2, w1, #1
    add w2, w2, #80
    cmp w2, #88
    b.ls 5f
    mov w2, #88
    b 5f
4:
    mov w2, #90
5:
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, \cols_reg
    b.lo 3b
    add w8, w8, #1
    cmp w8, w22
    b.lo 2b
    orr w28, w28, #(1 << \mask_bit)
\lbl_skip:
.endm

// Helper macro: restore a [age_len][cols] 2D table if mask bit is set
.macro RESTORE_2D mask_bit, cfg_off, orig_sym, stride_shift, cols_reg, lbl_skip
    tbz w28, #\mask_bit, \lbl_skip
    ldr w9, [x25, #\cfg_off]
    cbz w9, \lbl_skip
    ldr x24, [x21, x9]
    CHECK_PTR x24, \lbl_skip
    mov w8, #0
1:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, \lbl_skip
    add w8, w8, #1
    cmp w8, w22
    b.lo 1b
    mov w8, #0
    adrp x12, \orig_sym
    add x12, x12, :lo12:\orig_sym
2:
    lsl x9, x8, #\stride_shift
    ldr x0, [x24, x8, lsl #3]
    add x4, x12, x9
    mov w1, #0
3:
    ldr w2, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, \cols_reg
    b.lo 3b
    add w8, w8, #1
    cmp w8, w22
    b.lo 2b
\lbl_skip:
.endm

.section .bss, "aw", @nobits
.p2align 3
saved_valid:
    .zero 4
saved_age_len:
    .zero 4
saved_dc_step:
    .zero 4
saved_sc_step:
    .zero 4
saved_mask:
    .zero 4                     // bit0=dc_vf, 1=dc_cvol, 2=dc_cvol_sub, 3=dc_csoc, 4=sc_curr, 5=sc_vf, 6=sc_cond, 7=sc_cond_sub, 8=sc_csoc
    .zero 4
orig_dc_iout:
    .zero 512                   // [16][8] * 4
orig_dc_vfloat:
    .zero 512
orig_dc_cvol:
    .zero 512
orig_dc_cvol_sub:
    .zero 512
orig_dc_csoc:
    .zero 512
orig_sc_curr:
    .zero 256                   // [16][4] * 4
orig_sc_vfloat:
    .zero 256
orig_sc_cond:
    .zero 256
orig_sc_cond_sub:
    .zero 256
orig_sc_csoc:
    .zero 256

.section .text, "ax", @progbits
.p2align 12
.globl __cfi_check
.type __cfi_check, %function
__cfi_check:
    paciasp
    autiasp
    ret
.size __cfi_check, . - __cfi_check

.p2align 2
.type do_patch, %function
do_patch:
    paciasp
    str x30, [x18], #8
    stp x29, x30, [sp, #-0x60]!
    stp x19, x20, [sp, #0x10]
    stp x21, x22, [sp, #0x20]
    stp x23, x24, [sp, #0x30]
    stp x25, x26, [sp, #0x40]
    stp x27, x28, [sp, #0x50]
    mov x29, sp

    adrp x25, dc_cfg
    add x25, x25, :lo12:dc_cfg

    adrp x0, str_psy
    add x0, x0, :lo12:str_psy
    bl power_supply_get_by_name
    cbz x0, .Lno_psy
    mov x19, x0                 // x19 = psy

    bl power_supply_get_drvdata
    CHECK_PTR x0, .Lnull_ptr
    mov x20, x0                 // x20 = battery
    ldr x21, [x20, #0x8]        // x21 = pdata
    CHECK_PTR x21, .Lnull_ptr

    // Validate dc_step_chg_step in [2, 8] and age_data_length in [1, 16]
    ldr w9, [x25, #0x10]        // off_dc_step_chg_step
    cbz w9, .Lbad_meta_zero
    ldr w23, [x20, x9]          // dc_step_chg_step
    ldr w9, [x25, #0x1c]        // off_age_data_len
    cbz w9, .Lbad_meta_zero
    ldr w22, [x21, x9]          // pdata->age_data_length
    cmp w23, #2
    b.lo .Lbad_meta
    cmp w23, #8
    b.hi .Lbad_meta
    cbz w22, .Lbad_meta
    cmp w22, #16
    b.hi .Lbad_meta

    // Mandatory table: dc_step_chg_val_iout
    ldr w9, [x25, #0x20]        // off_dc_iout
    cbz w9, .Lbad_row
    ldr x24, [x21, x9]
    CHECK_PTR x24, .Lbad_row
    mov w8, #0
.Lchk_iout_rows:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, .Lbad_row
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lchk_iout_rows

    // Sanity check iout[0][0] in [1000, 16000]
    sub w16, w23, #1            // w16 = N - 1
    ldr x9, [x24]
    ldr w10, [x9]
    cmp w10, #1000
    b.lo .Lbad_val_loaded
    mov w12, #16000
    cmp w10, w12
    b.hi .Lbad_val_loaded

    // Save & patch dc_step_chg_val_iout[r][0..N-1] -> row[0]
    mov w8, #0
    adrp x12, orig_dc_iout
    add x12, x12, :lo12:orig_dc_iout
.Lpatch_iout_rows:
    lsl x9, x8, #5
    ldr x0, [x24, x8, lsl #3]
    ldr w2, [x0]
    add x4, x12, x9
    mov w1, #0
.Ldc_iout_cols:
    ldr w3, [x0, x1, lsl #2]
    str w3, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w23
    b.lo .Ldc_iout_cols
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lpatch_iout_rows

    mov w28, #0                 // w28 = saved_mask
    adrp x8, saved_sc_step
    add x8, x8, :lo12:saved_sc_step
    str wzr, [x8]

    PATCH_VOL_2D 0, 0x24, orig_dc_vfloat, 5, w23, .Lskip_dc_vf
    PATCH_VOL_2D 1, 0x28, orig_dc_cvol, 5, w23, .Lskip_dc_cvol
    PATCH_VOL_2D 2, 0x2c, orig_dc_cvol_sub, 5, w23, .Lskip_dc_cvol_sub
    PATCH_SOC_2D 3, 0x30, orig_dc_csoc, 5, w23, .Lskip_dc_csoc

    // Guarded switching-charger step_chg_* unlock (step_chg_step_num in [2, 4])
    ldr w9, [x25, #0x0c]        // off_step_chg_step_num
    cbz w9, .Lskip_sc
    ldr w17, [x20, x9]          // step_chg_step_num
    cmp w17, #2
    b.lo .Lskip_sc
    cmp w17, #4
    b.hi .Lskip_sc
    sub w16, w17, #1            // w16 = M - 1

    // Optional SC bit4: step_chg_curr
    ldr w9, [x25, #0x34]        // off_sc_curr
    cbz w9, .Lskip_sc
    ldr x24, [x21, x9]
    CHECK_PTR x24, .Lskip_sc
    mov w8, #0
.Lchk_sc_curr_rows:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, .Lskip_sc
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lchk_sc_curr_rows
    ldr x9, [x24]
    ldr w10, [x9]
    cmp w10, #1000
    b.lo .Lskip_sc
    mov w12, #8000
    cmp w10, w12
    b.hi .Lskip_sc
    mov w8, #0
    adrp x12, orig_sc_curr
    add x12, x12, :lo12:orig_sc_curr
.Lpatch_sc_curr_rows:
    lsl x9, x8, #4
    ldr x0, [x24, x8, lsl #3]
    ldr w2, [x0]
    add x4, x12, x9
    mov w1, #0
.Lsc_curr_cols:
    ldr w3, [x0, x1, lsl #2]
    str w3, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w17
    b.lo .Lsc_curr_cols
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lpatch_sc_curr_rows

    adrp x8, saved_sc_step
    add x8, x8, :lo12:saved_sc_step
    str w17, [x8]
    orr w28, w28, #(1 << 4)

    PATCH_VOL_2D 5, 0x38, orig_sc_vfloat, 4, w17, .Lskip_sc_vf
    PATCH_VOL_2D 6, 0x3c, orig_sc_cond, 4, w17, .Lskip_sc_cond
    PATCH_VOL_2D 7, 0x40, orig_sc_cond_sub, 4, w17, .Lskip_sc_cond_sub
    PATCH_SOC_2D 8, 0x44, orig_sc_csoc, 4, w17, .Lskip_sc_csoc

.Lskip_sc:
    // Commit metadata flags
    adrp x8, saved_age_len
    add x8, x8, :lo12:saved_age_len
    str w22, [x8]
    adrp x8, saved_dc_step
    add x8, x8, :lo12:saved_dc_step
    str w23, [x8]
    adrp x8, saved_mask
    add x8, x8, :lo12:saved_mask
    str w28, [x8]
    adrp x8, saved_valid
    add x8, x8, :lo12:saved_valid
    mov w9, #1
    str w9, [x8]

    TRIGGER_WIRED_REEVAL .Lskip_reeval_init
.Lskip_reeval_init:

    sub w16, w23, #1            // N - 1
    adrp x12, orig_dc_iout
    add x12, x12, :lo12:orig_dc_iout
    adrp x0, str_ok_dc1
    add x0, x0, :lo12:str_ok_dc1
    mov w1, w22                 // age_len
    mov w2, w23                 // dc_step
    ldr w3, [x12]               // orig iout[0][0]
    ldr w4, [x12, x16, lsl #2]  // orig iout[0][N-1]
    mov w5, w3                  // new iout
    bl _printk

    adrp x8, saved_sc_step
    add x8, x8, :lo12:saved_sc_step
    ldr w2, [x8]                // sc_step
    adrp x0, str_ok_dc2
    add x0, x0, :lo12:str_ok_dc2
    mov w1, w28                 // mask
    bl _printk

    mov x0, x19
    bl power_supply_put
    mov w0, #0
    b .Lret_patch

.Lno_psy:
    adrp x0, str_err_psy
    add x0, x0, :lo12:str_err_psy
    bl _printk
    mov w0, #-19
    b .Lret_patch

.Lnull_ptr:
    adrp x0, str_err_ptr
    add x0, x0, :lo12:str_err_ptr
    bl _printk
    mov x0, x19
    bl power_supply_put
    mov w0, #-19
    b .Lret_patch

.Lbad_meta_zero:
    mov w23, #0
    mov w22, #0
.Lbad_meta:
    mov w10, #0
.Lbad_val_loaded:
    adrp x0, str_err_val
    add x0, x0, :lo12:str_err_val
    mov w1, w23
    mov w2, w22
    mov w3, w10
    bl _printk
    mov x0, x19
    bl power_supply_put
    mov w0, #-22
    b .Lret_patch

.Lbad_row:
    adrp x0, str_err_row
    add x0, x0, :lo12:str_err_row
    bl _printk
    mov x0, x19
    bl power_supply_put
    mov w0, #-22

.Lret_patch:
    ldp x27, x28, [sp, #0x50]
    ldp x25, x26, [sp, #0x40]
    ldp x23, x24, [sp, #0x30]
    ldp x21, x22, [sp, #0x20]
    ldp x19, x20, [sp, #0x10]
    ldp x29, x30, [sp], #0x60
    ldr x30, [x18, #-8]!
    autiasp
    ret
.size do_patch, . - do_patch

.p2align 2
.type do_restore, %function
do_restore:
    paciasp
    str x30, [x18], #8
    stp x29, x30, [sp, #-0x60]!
    stp x19, x20, [sp, #0x10]
    stp x21, x22, [sp, #0x20]
    stp x23, x24, [sp, #0x30]
    stp x25, x26, [sp, #0x40]
    stp x27, x28, [sp, #0x50]
    mov x29, sp

    adrp x25, dc_cfg
    add x25, x25, :lo12:dc_cfg

    adrp x8, saved_valid
    add x8, x8, :lo12:saved_valid
    ldr w8, [x8]
    cbz w8, .Lret_rest_nodrv

    adrp x8, saved_age_len
    add x8, x8, :lo12:saved_age_len
    ldr w22, [x8]
    cbz w22, .Lret_rest_nodrv
    cmp w22, #16
    b.hi .Lret_rest_nodrv

    adrp x8, saved_dc_step
    add x8, x8, :lo12:saved_dc_step
    ldr w23, [x8]
    cmp w23, #2
    b.lo .Lret_rest_nodrv
    cmp w23, #8
    b.hi .Lret_rest_nodrv

    adrp x8, saved_mask
    add x8, x8, :lo12:saved_mask
    ldr w28, [x8]

    adrp x0, str_psy
    add x0, x0, :lo12:str_psy
    bl power_supply_get_by_name
    cbz x0, .Lret_rest_nodrv
    mov x19, x0

    bl power_supply_get_drvdata
    CHECK_PTR x0, .Lret_rest_put
    mov x20, x0
    ldr x21, [x20, #0x8]
    CHECK_PTR x21, .Lret_rest_put

    // Always restore mandatory dc_step_chg_val_iout
    ldr w9, [x25, #0x20]
    cbz w9, .Lskip_rest_iout
    ldr x24, [x21, x9]
    CHECK_PTR x24, .Lskip_rest_iout
    mov w8, #0
.Lchk_rest_iout_rows:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, .Lskip_rest_iout
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lchk_rest_iout_rows
    mov w8, #0
    adrp x12, orig_dc_iout
    add x12, x12, :lo12:orig_dc_iout
.Lrest_iout_rows:
    lsl x9, x8, #5
    ldr x0, [x24, x8, lsl #3]
    add x4, x12, x9
    mov w1, #0
.Lrest_iout_cols:
    ldr w2, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w23
    b.lo .Lrest_iout_cols
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lrest_iout_rows
.Lskip_rest_iout:

    RESTORE_2D 0, 0x24, orig_dc_vfloat, 5, w23, .Lrest_skip_dc_vf
    RESTORE_2D 1, 0x28, orig_dc_cvol, 5, w23, .Lrest_skip_dc_cvol
    RESTORE_2D 2, 0x2c, orig_dc_cvol_sub, 5, w23, .Lrest_skip_dc_cvol_sub
    RESTORE_2D 3, 0x30, orig_dc_csoc, 5, w23, .Lrest_skip_dc_csoc

    adrp x8, saved_sc_step
    add x8, x8, :lo12:saved_sc_step
    ldr w17, [x8]
    cmp w17, #2
    b.lo .Lskip_rest_sc
    cmp w17, #4
    b.hi .Lskip_rest_sc

    RESTORE_2D 4, 0x34, orig_sc_curr, 4, w17, .Lrest_skip_sc_curr
    RESTORE_2D 5, 0x38, orig_sc_vfloat, 4, w17, .Lrest_skip_sc_vf
    RESTORE_2D 6, 0x3c, orig_sc_cond, 4, w17, .Lrest_skip_sc_cond
    RESTORE_2D 7, 0x40, orig_sc_cond_sub, 4, w17, .Lrest_skip_sc_cond_sub
    RESTORE_2D 8, 0x44, orig_sc_csoc, 4, w17, .Lrest_skip_sc_csoc

.Lskip_rest_sc:
    adrp x8, saved_valid
    add x8, x8, :lo12:saved_valid
    str wzr, [x8]
    adrp x8, saved_mask
    add x8, x8, :lo12:saved_mask
    str wzr, [x8]
    adrp x8, saved_sc_step
    add x8, x8, :lo12:saved_sc_step
    str wzr, [x8]

    TRIGGER_WIRED_REEVAL .Lskip_reeval_exit
.Lskip_reeval_exit:

    sub w16, w23, #1
    adrp x12, orig_dc_iout
    add x12, x12, :lo12:orig_dc_iout
    adrp x0, str_restored
    add x0, x0, :lo12:str_restored
    mov w1, w23
    mov w2, w28
    ldr w3, [x12]
    ldr w4, [x12, x16, lsl #2]
    bl _printk

.Lret_rest_put:
    mov x0, x19
    bl power_supply_put

.Lret_rest_nodrv:
    ldp x27, x28, [sp, #0x50]
    ldp x25, x26, [sp, #0x40]
    ldp x23, x24, [sp, #0x30]
    ldp x21, x22, [sp, #0x20]
    ldp x19, x20, [sp, #0x10]
    ldp x29, x30, [sp], #0x60
    ldr x30, [x18, #-8]!
    autiasp
    ret
.size do_restore, . - do_restore

.section .init.text, "ax", @progbits
.p2align 2
.globl init_module
.type init_module, %function
init_module:
    paciasp
    str x30, [x18], #8
    stp x29, x30, [sp, #-0x10]!
    mov x29, sp
    bl do_patch
    ldp x29, x30, [sp], #0x10
    ldr x30, [x18, #-8]!
    autiasp
    ret
.size init_module, . - init_module

.section .exit.text, "ax", @progbits
.p2align 2
.globl cleanup_module
.type cleanup_module, %function
cleanup_module:
    paciasp
    str x30, [x18], #8
    stp x29, x30, [sp, #-0x10]!
    mov x29, sp
    bl do_restore
    ldp x29, x30, [sp], #0x10
    ldr x30, [x18, #-8]!
    autiasp
    ret
.size cleanup_module, . - cleanup_module

.section .gnu.linkonce.this_module, "aw", @progbits
.p2align 6
.globl __this_module
__this_module:
    .space 0x18, 0
1:
    .asciz "dc_step_unlock"
    .space (0x188 - 0x18 - (. - 1b)), 0
    .quad init_module
    .space (0x5b8 - 0x188 - 8), 0
    .quad cleanup_module
    .space (0x600 - 0x5b8 - 8), 0
.size __this_module, 0x600

.section __versions, "a", @progbits
.p2align 3
.macro VER_ENTRY crc, name
    .quad \crc
99:
    .asciz "\name"
    .space (56 - (. - 99b)), 0
.endm
    VER_ENTRY 0x81972209, module_layout
    VER_ENTRY 0x92997ed8, _printk
    VER_ENTRY 0x5502a439, power_supply_get_by_name
    VER_ENTRY 0xdb6af4d2, power_supply_get_drvdata
    VER_ENTRY 0x52057b39, power_supply_put

.section .modinfo, "a", @progbits
.p2align 0
    .asciz "license=GPL"
    .asciz "author=@爱丽数码"
    .asciz "description=Universal One UI Wired PPS DC Step Charging Live Unlock"
    .asciz "name=dc_step_unlock"
    .asciz "vermagic=6.6.98 SMP preempt mod_unload modversions aarch64"
    .asciz "intree=Y"
    .asciz "depends="

.section .note.gnu.property, "a", @note
.p2align 3
    .long 4
    .long 16
    .long 5
    .asciz "GNU"
    .long 0xc0000000
    .long 4
    .long 2
    .long 0

.section .note.Linux, "a", @note
.p2align 2
    .long 6
    .long 1
    .long 0x100
    .asciz "Linux"
    .balign 4
    .byte 0
    .balign 4
    .long 6
    .long 4
    .long 0x101
    .asciz "Linux"
    .balign 4
    .long 0

.section .note.GNU-stack, "", @progbits
