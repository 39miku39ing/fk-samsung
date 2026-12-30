// Zero-partition-flash, RAM-only Wired 45W PPS DC Step Charging Unlock for Samsung Galaxy S25 Ultra (SM-S9380)
// Target kernel: 6.6.127-android15-8-pe50fe77-abogkiS9380ZHSFDZK4-4k (aarch64, PAC, SCS, KCFI, MODVERSIONS)
// Target driver: sec-battery.ko (dynamic dc_step_chg_step in [2, 8], dynamic step_chg_step_num in [2, 4], age_data_length in [1, 16])

.section .plt, "ax", @progbits
.p2align 4
    .byte 0

.section .init.plt, "ax", @progbits
.p2align 0
    .byte 0

.section .text.ftrace_trampoline, "ax", @progbits
.p2align 0
    .byte 0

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
// Expects x20 = battery
.macro TRIGGER_WIRED_REEVAL lbl_skip
    ldr w8, [x20, #0x850]        // battery->cable_type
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
    mov w8, #-1
    str w8, [x20, #0x1238]      // step_chg_step = -1
    mov w9, #0x1264
    strb wzr, [x20, x9]         // dc_step_chg_vfloat_change = 0
    str wzr, [x20, #0x1268]     // dc_step_chg_iin_cnt = 0
.endm

// Helper macro: restore a [age_len][cols] 2D table if mask bit is set
.macro RESTORE_2D mask_bit, pdata_off, orig_sym, stride_shift, cols_reg, lbl_skip
    tbz w28, #\mask_bit, \lbl_skip
    ldr x24, [x21, #\pdata_off]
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
    .zero 4                     // bit0=dc_vf, 1=dc_cvol, 2=dc_csoc, 3=sc_curr, 4=sc_vf, 5=sc_cond, 6=sc_csoc
    .zero 4
orig_dc_iout:
    .zero 512                   // [16][8] * 4
orig_dc_vfloat:
    .zero 512
orig_dc_cvol:
    .zero 512
orig_dc_csoc:
    .zero 512
orig_sc_curr:
    .zero 256                   // [16][4] * 4
orig_sc_vfloat:
    .zero 256
orig_sc_cond:
    .zero 256
orig_sc_csoc:
    .zero 256

.section .text, "ax", @progbits
.p2align 2
.type do_patch, %function
do_patch:
    paciasp
    stp x29, x30, [sp, #-0x60]!
    stp x19, x20, [sp, #0x10]
    stp x21, x22, [sp, #0x20]
    stp x23, x24, [sp, #0x30]
    stp x25, x26, [sp, #0x40]
    stp x27, x28, [sp, #0x50]
    mov x29, sp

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
    ldr w23, [x20, #0x1250]     // dc_step_chg_step
    ldr w22, [x21, #0x7a8]      // pdata->age_data_length
    cmp w23, #2
    b.lo .Lbad_meta
    cmp w23, #8
    b.hi .Lbad_meta
    cbz w22, .Lbad_meta
    cmp w22, #16
    b.hi .Lbad_meta

    // Mandatory table: dc_step_chg_val_iout (pdata + 0x2f8)
    ldr x24, [x21, #0x2f8]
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

    // Optional DC bit0: dc_step_chg_val_vfloat (pdata + 0x300)
    ldr x24, [x21, #0x300]
    CHECK_PTR x24, .Lskip_dc_vf
    mov w8, #0
.Lchk_dc_vf_rows:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, .Lskip_dc_vf
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lchk_dc_vf_rows
    ldr x9, [x24]
    ldr w11, [x9, x16, lsl #2]
    mov w12, #4000
    cmp w11, w12
    b.lo .Lskip_dc_vf
    mov w12, #4600
    cmp w11, w12
    b.hi .Lskip_dc_vf
    mov w8, #0
    adrp x13, orig_dc_vfloat
    add x13, x13, :lo12:orig_dc_vfloat
.Lpatch_dc_vf_rows:
    lsl x9, x8, #5
    ldr x0, [x24, x8, lsl #3]
    ldr w2, [x0, x16, lsl #2]
    add x4, x13, x9
    mov w1, #0
.Ldc_vf_cols:
    ldr w3, [x0, x1, lsl #2]
    str w3, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w23
    b.lo .Ldc_vf_cols
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lpatch_dc_vf_rows
    orr w28, w28, #(1 << 0)

.Lskip_dc_vf:
    // Optional DC bit1: dc_step_chg_cond_vol (pdata + 0x2d0)
    ldr x24, [x21, #0x2d0]
    CHECK_PTR x24, .Lskip_dc_cvol
    mov w8, #0
.Lchk_dc_cvol_rows:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, .Lskip_dc_cvol
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lchk_dc_cvol_rows
    ldr x9, [x24]
    ldr w11, [x9, x16, lsl #2]
    mov w12, #4000
    cmp w11, w12
    b.lo .Lskip_dc_cvol
    mov w12, #4600
    cmp w11, w12
    b.hi .Lskip_dc_cvol
    mov w8, #0
    adrp x13, orig_dc_cvol
    add x13, x13, :lo12:orig_dc_cvol
.Lpatch_dc_cvol_rows:
    lsl x9, x8, #5
    ldr x0, [x24, x8, lsl #3]
    ldr w2, [x0, x16, lsl #2]
    add x4, x13, x9
    mov w1, #0
.Ldc_cvol_cols:
    ldr w3, [x0, x1, lsl #2]
    str w3, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w23
    b.lo .Ldc_cvol_cols
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lpatch_dc_cvol_rows
    orr w28, w28, #(1 << 1)

.Lskip_dc_cvol:
    // Optional DC bit2: dc_step_chg_cond_soc (pdata + 0x2d8)
    ldr x24, [x21, #0x2d8]
    CHECK_PTR x24, .Lskip_dc_csoc
    mov w8, #0
.Lchk_dc_csoc_rows:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, .Lskip_dc_csoc
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lchk_dc_csoc_rows
    mov w8, #0
    adrp x13, orig_dc_csoc
    add x13, x13, :lo12:orig_dc_csoc
.Lpatch_dc_csoc_rows:
    lsl x9, x8, #5
    ldr x0, [x24, x8, lsl #3]
    add x4, x13, x9
    mov w1, #0
.Ldc_csoc_cols:
    ldr w3, [x0, x1, lsl #2]
    str w3, [x4, x1, lsl #2]
    cmp w1, w16
    b.eq .Ldc_soc_last
    lsl w2, w1, #1
    add w2, w2, #80
    cmp w2, #88
    b.ls .Ldc_soc_store
    mov w2, #88
    b .Ldc_soc_store
.Ldc_soc_last:
    mov w2, #90
.Ldc_soc_store:
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w23
    b.lo .Ldc_csoc_cols
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lpatch_dc_csoc_rows
    orr w28, w28, #(1 << 2)

.Lskip_dc_csoc:
    // Guarded switching-charger step_chg_* unlock (step_chg_step_num in [2, 4])
    ldr w17, [x20, #0x123c]     // step_chg_step_num
    cmp w17, #2
    b.lo .Lskip_sc
    cmp w17, #4
    b.hi .Lskip_sc
    sub w16, w17, #1            // w16 = M - 1

    // Optional SC bit3: step_chg_curr (pdata + 0x2a0)
    ldr x24, [x21, #0x2a0]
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
    orr w28, w28, #(1 << 3)

    // Optional SC bit4: step_chg_vfloat (pdata + 0x2a8)
    ldr x24, [x21, #0x2a8]
    CHECK_PTR x24, .Lskip_sc_vf
    mov w8, #0
.Lchk_sc_vf_rows:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, .Lskip_sc_vf
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lchk_sc_vf_rows
    ldr x9, [x24]
    ldr w11, [x9, x16, lsl #2]
    mov w12, #4000
    cmp w11, w12
    b.lo .Lskip_sc_vf
    mov w12, #4600
    cmp w11, w12
    b.hi .Lskip_sc_vf
    mov w8, #0
    adrp x13, orig_sc_vfloat
    add x13, x13, :lo12:orig_sc_vfloat
.Lpatch_sc_vf_rows:
    lsl x9, x8, #4
    ldr x0, [x24, x8, lsl #3]
    ldr w2, [x0, x16, lsl #2]
    add x4, x13, x9
    mov w1, #0
.Lsc_vf_cols:
    ldr w3, [x0, x1, lsl #2]
    str w3, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w17
    b.lo .Lsc_vf_cols
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lpatch_sc_vf_rows
    orr w28, w28, #(1 << 4)

.Lskip_sc_vf:
    // Optional SC bit5: step_chg_cond (pdata + 0x280)
    ldr x24, [x21, #0x280]
    CHECK_PTR x24, .Lskip_sc_cond
    mov w8, #0
.Lchk_sc_cond_rows:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, .Lskip_sc_cond
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lchk_sc_cond_rows
    ldr x9, [x24]
    ldr w11, [x9, x16, lsl #2]
    mov w12, #4000
    cmp w11, w12
    b.lo .Lskip_sc_cond
    mov w12, #4600
    cmp w11, w12
    b.hi .Lskip_sc_cond
    mov w8, #0
    adrp x13, orig_sc_cond
    add x13, x13, :lo12:orig_sc_cond
.Lpatch_sc_cond_rows:
    lsl x9, x8, #4
    ldr x0, [x24, x8, lsl #3]
    ldr w2, [x0, x16, lsl #2]
    add x4, x13, x9
    mov w1, #0
.Lsc_cond_cols:
    ldr w3, [x0, x1, lsl #2]
    str w3, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w17
    b.lo .Lsc_cond_cols
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lpatch_sc_cond_rows
    orr w28, w28, #(1 << 5)

.Lskip_sc_cond:
    // Optional SC bit6: step_chg_cond_soc (pdata + 0x290)
    ldr x24, [x21, #0x290]
    CHECK_PTR x24, .Lskip_sc
    mov w8, #0
.Lchk_sc_csoc_rows:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, .Lskip_sc
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lchk_sc_csoc_rows
    mov w8, #0
    adrp x13, orig_sc_csoc
    add x13, x13, :lo12:orig_sc_csoc
.Lpatch_sc_csoc_rows:
    lsl x9, x8, #4
    ldr x0, [x24, x8, lsl #3]
    add x4, x13, x9
    mov w1, #0
.Lsc_csoc_cols:
    ldr w3, [x0, x1, lsl #2]
    str w3, [x4, x1, lsl #2]
    cmp w1, w16
    b.eq .Lsc_soc_last
    lsl w2, w1, #1
    add w2, w2, #80
    b .Lsc_soc_store
.Lsc_soc_last:
    mov w2, #90
.Lsc_soc_store:
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w17
    b.lo .Lsc_csoc_cols
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lpatch_sc_csoc_rows
    orr w28, w28, #(1 << 6)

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

    // Print summaries (<= 5 value args per _printk call, recomputing x16/x12 after calls)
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
    autiasp
    ret
.size do_patch, . - do_patch

.p2align 2
.type do_restore, %function
do_restore:
    paciasp
    stp x29, x30, [sp, #-0x60]!
    stp x19, x20, [sp, #0x10]
    stp x21, x22, [sp, #0x20]
    stp x23, x24, [sp, #0x30]
    stp x25, x26, [sp, #0x40]
    stp x27, x28, [sp, #0x50]
    mov x29, sp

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

    // Always restore mandatory dc_step_chg_val_iout (pdata + 0x2f8)
    ldr x24, [x21, #0x2f8]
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

    RESTORE_2D 0, 0x300, orig_dc_vfloat, 5, w23, .Lrest_skip_dc_vf
    RESTORE_2D 1, 0x2d0, orig_dc_cvol, 5, w23, .Lrest_skip_dc_cvol
    RESTORE_2D 2, 0x2d8, orig_dc_csoc, 5, w23, .Lrest_skip_dc_csoc

    adrp x8, saved_sc_step
    add x8, x8, :lo12:saved_sc_step
    ldr w17, [x8]
    cmp w17, #2
    b.lo .Lskip_rest_sc
    cmp w17, #4
    b.hi .Lskip_rest_sc

    RESTORE_2D 3, 0x2a0, orig_sc_curr, 4, w17, .Lrest_skip_sc_curr
    RESTORE_2D 4, 0x2a8, orig_sc_vfloat, 4, w17, .Lrest_skip_sc_vf
    RESTORE_2D 5, 0x280, orig_sc_cond, 4, w17, .Lrest_skip_sc_cond
    RESTORE_2D 6, 0x290, orig_sc_csoc, 4, w17, .Lrest_skip_sc_csoc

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
    autiasp
    ret
.size do_restore, . - do_restore

.section .init.text, "ax", @progbits
.p2align 2
    .word 0x36b1c5a6
.globl init_module
.type init_module, %function
init_module:
    paciasp
    stp x29, x30, [sp, #-0x10]!
    mov x29, sp
    bl do_patch
    ldp x29, x30, [sp], #0x10
    autiasp
    ret
.size init_module, . - init_module

.section .exit.text, "ax", @progbits
.p2align 2
    .word 0xa540670c
.globl cleanup_module
.type cleanup_module, %function
cleanup_module:
    paciasp
    stp x29, x30, [sp, #-0x10]!
    mov x29, sp
    bl do_restore
    ldp x29, x30, [sp], #0x10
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
    .asciz "description=S25 Ultra (SM-S9380 One UI 9.0) Wired 45W PPS DC Step Charging Live Unlock"
    .asciz "name=dc_step_unlock"
    .asciz "vermagic=6.6.127-android15-8-pe50fe77-abogkiS9380ZHSFDZK4-4k SMP preempt mod_unload modversions aarch64"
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
