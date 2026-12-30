// Zero-partition-flash, RAM-only Dual-Cell Wired PPS DC Step Charging Unlock for Samsung Galaxy Z Fold6 (SM-F9560)
// Target kernel: 6.1.145-android14-11-3254009-abF9560ZCS4DZG3 (aarch64, PAC, SCS, KCFI, MODVERSIONS)
// Target driver: sec-battery.ko (dynamic dc_step_chg_step in [2, 8], dynamic step_chg_step_num in [2, 4], guarded dual-cell cond_vol_sub & step_chg_cond_sub)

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
    .asciz "\0013dc_step_unlock: validation failed (dc_step=%u age_len=%u iout0=%u vf_last=%u), aborting\n"
str_err_row:
    .asciz "\0013dc_step_unlock: invalid array/row pointer, aborting\n"
str_ok_dc1:
    .asciz "\0016dc_step_unlock: patched age_len=%u dc_step=%u iout=%u..%u->%u\n"
str_ok_dc2:
    .asciz "\0016dc_step_unlock: dc_vfloat %u->%u sc_step=%u sc_ok=%u sub_ok=%u\n"
str_ok_sc:
    .asciz "\0016dc_step_unlock: sc_curr %u..%u->%u sc_vf %u->%u\n"
str_restored:
    .asciz "\0016dc_step_unlock: restored dc_step=%u iout0=%u/%u vf0=%u/%u\n"

// Helper macro: branch to label if reg is NULL or IS_ERR (>= -4095)
.macro CHECK_PTR reg, label
    cbz \reg, \label
    cmn \reg, #0xfff
    b.hs \label
.endm

// Helper macro: trigger live step re-evaluation if wired cable_type is active
// Expects x20 = battery
.macro TRIGGER_WIRED_REEVAL lbl_skip
    ldr w8, [x20, #0x820]        // battery->cable_type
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
    str w8, [x20, #0x1208]      // step_chg_step = -1
    mov w9, #0x1234
    strb wzr, [x20, x9]         // dc_step_chg_vfloat_change = 0
    str wzr, [x20, #0x1238]     // dc_step_chg_iin_cnt = 0
.endm

.section .bss, "aw", @nobits
.p2align 3
saved_valid:
    .zero 4
saved_sc_valid:
    .zero 4
saved_sub_valid:
    .zero 4
saved_sc_sub_valid:
    .zero 4
saved_age_len:
    .zero 4
saved_dc_step:
    .zero 4
saved_sc_step:
    .zero 4
    .zero 4
orig_dc_iout:
    .zero 256                   // [8][8] * 4
orig_dc_vfloat:
    .zero 256
orig_dc_cvol:
    .zero 256
orig_dc_cvol_sub:
    .zero 256
orig_dc_csoc:
    .zero 256
orig_sc_curr:
    .zero 128                   // [8][4] * 4
orig_sc_vfloat:
    .zero 128
orig_sc_cond:
    .zero 128
orig_sc_cond_sub:
    .zero 128
orig_sc_csoc:
    .zero 128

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

    // Validate dc_step_chg_step in [2, 8] and age_data_length in [1, 8]
    ldr w23, [x20, #0x1220]     // dc_step_chg_step
    ldr w22, [x21, #0x988]      // pdata->age_data_length
    cmp w23, #2
    b.lo .Lbad_meta
    cmp w23, #8
    b.hi .Lbad_meta
    cbz w22, .Lbad_meta
    cmp w22, #8
    b.hi .Lbad_meta

    // Load 4 DC 2D array pointers and validate top-level pointers
    ldr x24, [x21, #0x488]      // dc_step_chg_val_iout
    ldr x25, [x21, #0x490]      // dc_step_chg_val_vfloat
    ldr x26, [x21, #0x460]      // dc_step_chg_cond_vol
    ldr x27, [x21, #0x468]      // dc_step_chg_cond_soc
    CHECK_PTR x24, .Lbad_row
    CHECK_PTR x25, .Lbad_row
    CHECK_PTR x26, .Lbad_row
    CHECK_PTR x27, .Lbad_row

    // Validate every row pointer for 0..age_len-1 before touching any memory
    mov w8, #0
.Lchk_dc_rows:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, .Lbad_row
    ldr x9, [x25, x8, lsl #3]
    CHECK_PTR x9, .Lbad_row
    ldr x9, [x26, x8, lsl #3]
    CHECK_PTR x9, .Lbad_row
    ldr x9, [x27, x8, lsl #3]
    CHECK_PTR x9, .Lbad_row
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lchk_dc_rows

    // Row-0 value sanity checks: iout[0][0] in [2000, 16000], vfloat[0][N-1] in [4200, 4600]
    sub w16, w23, #1            // x16 = N - 1 (last index)
    ldr x9, [x24]
    ldr w10, [x9]               // iout[0][0]
    cmp w10, #2000
    b.lo .Lbad_val_loaded
    mov w12, #16000
    cmp w10, w12
    b.hi .Lbad_val_loaded

    ldr x9, [x25]
    ldr w11, [x9, x16, lsl #2]  // vfloat[0][N-1]
    mov w12, #4200
    cmp w11, w12
    b.lo .Lbad_val_loaded
    mov w12, #4600
    cmp w11, w12
    b.hi .Lbad_val_loaded

    // Save & patch DC tables across all rows 0..age_len-1 and cols 0..N-1
    mov w8, #0
    adrp x12, orig_dc_iout
    add x12, x12, :lo12:orig_dc_iout
    adrp x13, orig_dc_vfloat
    add x13, x13, :lo12:orig_dc_vfloat
    adrp x14, orig_dc_cvol
    add x14, x14, :lo12:orig_dc_cvol
    adrp x15, orig_dc_csoc
    add x15, x15, :lo12:orig_dc_csoc
.Lpatch_dc_rows:
    lsl x9, x8, #5              // row stride = 8 * 4 = 32 bytes

    // 1. dc_step_chg_val_iout[r][0..N-1] -> fill with row[0]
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

    // 2. dc_step_chg_val_vfloat[r][0..N-1] -> fill with row[N-1]
    ldr x0, [x25, x8, lsl #3]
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

    // 3. dc_step_chg_cond_vol[r][0..N-1] -> fill with row[N-1]
    ldr x0, [x26, x8, lsl #3]
    ldr w2, [x0, x16, lsl #2]
    add x4, x14, x9
    mov w1, #0
.Ldc_cvol_cols:
    ldr w3, [x0, x1, lsl #2]
    str w3, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w23
    b.lo .Ldc_cvol_cols

    // 4. dc_step_chg_cond_soc[r][0..N-1] -> {80, 82, ..., 90} (last = 90)
    ldr x0, [x27, x8, lsl #3]
    add x4, x15, x9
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
    b.lo .Lpatch_dc_rows

    // Guarded Dual-Cell Sub-Battery Cond Voltage (pdata + 0x438: dc_step_chg_cond_vol_sub)
    adrp x8, saved_sub_valid
    add x8, x8, :lo12:saved_sub_valid
    str wzr, [x8]

    ldr x24, [x21, #0x438]      // dc_step_chg_cond_vol_sub
    CHECK_PTR x24, .Lskip_sub

    mov w8, #0
.Lchk_sub_rows:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, .Lskip_sub
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lchk_sub_rows

    sub w16, w23, #1
    ldr x9, [x24]
    ldr w11, [x9, x16, lsl #2]
    mov w12, #4000
    cmp w11, w12
    b.lo .Lskip_sub
    mov w12, #4600
    cmp w11, w12
    b.hi .Lskip_sub

    mov w8, #0
    adrp x13, orig_dc_cvol_sub
    add x13, x13, :lo12:orig_dc_cvol_sub
.Lpatch_sub_rows:
    lsl x9, x8, #5
    ldr x0, [x24, x8, lsl #3]
    ldr w2, [x0, x16, lsl #2]
    add x4, x13, x9
    mov w1, #0
.Lsub_cvol_cols:
    ldr w3, [x0, x1, lsl #2]
    str w3, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w23
    b.lo .Lsub_cvol_cols
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lpatch_sub_rows

    adrp x8, saved_sub_valid
    add x8, x8, :lo12:saved_sub_valid
    mov w9, #1
    str w9, [x8]

.Lskip_sub:
    // Guarded switching-charger step_chg_* unlock (step_chg_step_num in [2, 4])
    mov w28, #0                 // w28 = saved_sc_valid
    adrp x8, saved_sc_step
    add x8, x8, :lo12:saved_sc_step
    str wzr, [x8]
    adrp x8, saved_sc_sub_valid
    add x8, x8, :lo12:saved_sc_sub_valid
    str wzr, [x8]
    ldr w17, [x20, #0x120c]     // step_chg_step_num
    cmp w17, #2
    b.lo .Lskip_sc
    cmp w17, #4
    b.hi .Lskip_sc

    ldr x24, [x21, #0x410]      // step_chg_curr
    ldr x25, [x21, #0x418]      // step_chg_vfloat
    ldr x26, [x21, #0x3e8]      // step_chg_cond
    ldr x27, [x21, #0x3f8]      // step_chg_cond_soc
    CHECK_PTR x24, .Lskip_sc
    CHECK_PTR x25, .Lskip_sc
    CHECK_PTR x26, .Lskip_sc
    CHECK_PTR x27, .Lskip_sc

    mov w8, #0
.Lchk_sc_rows:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, .Lskip_sc
    ldr x9, [x25, x8, lsl #3]
    CHECK_PTR x9, .Lskip_sc
    ldr x9, [x26, x8, lsl #3]
    CHECK_PTR x9, .Lskip_sc
    ldr x9, [x27, x8, lsl #3]
    CHECK_PTR x9, .Lskip_sc
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lchk_sc_rows

    // Sanity check SC row 0: sc_curr[0][0] in [1500, 8000], sc_vfloat[0][M-1] in [4200, 4600]
    sub w16, w17, #1            // x16 = M - 1
    ldr x9, [x24]
    ldr w10, [x9]
    cmp w10, #1500
    b.lo .Lskip_sc
    mov w12, #8000
    cmp w10, w12
    b.hi .Lskip_sc

    ldr x9, [x25]
    ldr w11, [x9, x16, lsl #2]
    mov w12, #4200
    cmp w11, w12
    b.lo .Lskip_sc
    mov w12, #4600
    cmp w11, w12
    b.hi .Lskip_sc

    mov w8, #0
    adrp x12, orig_sc_curr
    add x12, x12, :lo12:orig_sc_curr
    adrp x13, orig_sc_vfloat
    add x13, x13, :lo12:orig_sc_vfloat
    adrp x14, orig_sc_cond
    add x14, x14, :lo12:orig_sc_cond
    adrp x15, orig_sc_csoc
    add x15, x15, :lo12:orig_sc_csoc
.Lpatch_sc_rows:
    lsl x9, x8, #4              // row stride = 4 * 4 = 16 bytes

    // step_chg_curr[r][0..M-1] -> fill with row[0]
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

    // step_chg_vfloat[r][0..M-1] -> fill with row[M-1]
    ldr x0, [x25, x8, lsl #3]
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

    // step_chg_cond[r][0..M-1] -> fill with row[M-1]
    ldr x0, [x26, x8, lsl #3]
    ldr w2, [x0, x16, lsl #2]
    add x4, x14, x9
    mov w1, #0
.Lsc_cond_cols:
    ldr w3, [x0, x1, lsl #2]
    str w3, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w17
    b.lo .Lsc_cond_cols

    // step_chg_cond_soc[r][0..M-1] -> {80, ..., 90}
    ldr x0, [x27, x8, lsl #3]
    add x4, x15, x9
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
    b.lo .Lpatch_sc_rows

    adrp x8, saved_sc_step
    add x8, x8, :lo12:saved_sc_step
    str w17, [x8]
    mov w28, #1

    // Guarded Dual-Cell Sub-Battery SC Cond (pdata + 0x400: step_chg_cond_sub)
    ldr x24, [x21, #0x400]
    CHECK_PTR x24, .Lskip_sc

    mov w8, #0
.Lchk_sc_sub_rows:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, .Lskip_sc
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lchk_sc_sub_rows

    ldr x9, [x24]
    ldr w11, [x9, x16, lsl #2]
    mov w12, #4000
    cmp w11, w12
    b.lo .Lskip_sc
    mov w12, #4600
    cmp w11, w12
    b.hi .Lskip_sc

    mov w8, #0
    adrp x14, orig_sc_cond_sub
    add x14, x14, :lo12:orig_sc_cond_sub
.Lpatch_sc_sub_rows:
    lsl x9, x8, #4
    ldr x0, [x24, x8, lsl #3]
    ldr w2, [x0, x16, lsl #2]
    add x4, x14, x9
    mov w1, #0
.Lsc_sub_cols:
    ldr w3, [x0, x1, lsl #2]
    str w3, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w17
    b.lo .Lsc_sub_cols
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lpatch_sc_sub_rows

    adrp x8, saved_sc_sub_valid
    add x8, x8, :lo12:saved_sc_sub_valid
    mov w9, #1
    str w9, [x8]

.Lskip_sc:
    // Commit metadata flags
    adrp x8, saved_age_len
    add x8, x8, :lo12:saved_age_len
    str w22, [x8]
    adrp x8, saved_dc_step
    add x8, x8, :lo12:saved_dc_step
    str w23, [x8]
    adrp x8, saved_sc_valid
    add x8, x8, :lo12:saved_sc_valid
    str w28, [x8]
    adrp x8, saved_valid
    add x8, x8, :lo12:saved_valid
    mov w9, #1
    str w9, [x8]

    TRIGGER_WIRED_REEVAL .Lskip_reeval_init
.Lskip_reeval_init:

    // Print summaries (<= 5 value args per _printk call, recomputing x16/x17 after calls)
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

    sub w16, w23, #1            // recompute N - 1
    adrp x13, orig_dc_vfloat
    add x13, x13, :lo12:orig_dc_vfloat
    adrp x8, saved_sc_step
    add x8, x8, :lo12:saved_sc_step
    ldr w3, [x8]                // sc_step
    adrp x8, saved_sub_valid
    add x8, x8, :lo12:saved_sub_valid
    ldr w5, [x8]                // sub_ok
    adrp x0, str_ok_dc2
    add x0, x0, :lo12:str_ok_dc2
    ldr w1, [x13]               // orig vf[0][0]
    ldr w2, [x13, x16, lsl #2]  // orig vf[0][N-1]
    mov w4, w28                 // sc_ok
    bl _printk

    cbz w28, .Ldone_print_sc
    adrp x8, saved_sc_step
    add x8, x8, :lo12:saved_sc_step
    ldr w17, [x8]
    sub w16, w17, #1            // M - 1
    adrp x12, orig_sc_curr
    add x12, x12, :lo12:orig_sc_curr
    adrp x13, orig_sc_vfloat
    add x13, x13, :lo12:orig_sc_vfloat
    adrp x0, str_ok_sc
    add x0, x0, :lo12:str_ok_sc
    ldr w1, [x12]
    ldr w2, [x12, x16, lsl #2]
    mov w3, w1
    ldr w4, [x13]
    ldr w5, [x13, x16, lsl #2]
    bl _printk

.Ldone_print_sc:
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
    mov w11, #0
.Lbad_val_loaded:
    adrp x0, str_err_val
    add x0, x0, :lo12:str_err_val
    mov w1, w23
    mov w2, w22
    mov w3, w10
    mov w4, w11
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
    cmp w22, #8
    b.hi .Lret_rest_nodrv

    adrp x8, saved_dc_step
    add x8, x8, :lo12:saved_dc_step
    ldr w23, [x8]
    cmp w23, #2
    b.lo .Lret_rest_nodrv
    cmp w23, #8
    b.hi .Lret_rest_nodrv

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

    ldr x24, [x21, #0x488]
    ldr x25, [x21, #0x490]
    ldr x26, [x21, #0x460]
    ldr x27, [x21, #0x468]
    CHECK_PTR x24, .Lret_rest_put
    CHECK_PTR x25, .Lret_rest_put
    CHECK_PTR x26, .Lret_rest_put
    CHECK_PTR x27, .Lret_rest_put

    mov w8, #0
.Lchk_rest_dc_rows:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, .Lret_rest_put
    ldr x9, [x25, x8, lsl #3]
    CHECK_PTR x9, .Lret_rest_put
    ldr x9, [x26, x8, lsl #3]
    CHECK_PTR x9, .Lret_rest_put
    ldr x9, [x27, x8, lsl #3]
    CHECK_PTR x9, .Lret_rest_put
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lchk_rest_dc_rows

    mov w8, #0
    adrp x12, orig_dc_iout
    add x12, x12, :lo12:orig_dc_iout
    adrp x13, orig_dc_vfloat
    add x13, x13, :lo12:orig_dc_vfloat
    adrp x14, orig_dc_cvol
    add x14, x14, :lo12:orig_dc_cvol
    adrp x15, orig_dc_csoc
    add x15, x15, :lo12:orig_dc_csoc
.Lrest_dc_rows:
    lsl x9, x8, #5

    ldr x0, [x24, x8, lsl #3]
    add x4, x12, x9
    mov w1, #0
.Lrest_dc_iout_c:
    ldr w2, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w23
    b.lo .Lrest_dc_iout_c

    ldr x0, [x25, x8, lsl #3]
    add x4, x13, x9
    mov w1, #0
.Lrest_dc_vf_c:
    ldr w2, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w23
    b.lo .Lrest_dc_vf_c

    ldr x0, [x26, x8, lsl #3]
    add x4, x14, x9
    mov w1, #0
.Lrest_dc_cvol_c:
    ldr w2, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w23
    b.lo .Lrest_dc_cvol_c

    ldr x0, [x27, x8, lsl #3]
    add x4, x15, x9
    mov w1, #0
.Lrest_dc_csoc_c:
    ldr w2, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w23
    b.lo .Lrest_dc_csoc_c

    add w8, w8, #1
    cmp w8, w22
    b.lo .Lrest_dc_rows

    // Restore guarded Dual-Cell Sub-Battery Cond Voltage (pdata + 0x438)
    adrp x8, saved_sub_valid
    add x8, x8, :lo12:saved_sub_valid
    ldr w9, [x8]
    cbz w9, .Lskip_rest_sub

    ldr x24, [x21, #0x438]
    CHECK_PTR x24, .Lskip_rest_sub
    mov w8, #0
.Lchk_rest_sub_rows:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, .Lskip_rest_sub
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lchk_rest_sub_rows

    mov w8, #0
    adrp x13, orig_dc_cvol_sub
    add x13, x13, :lo12:orig_dc_cvol_sub
.Lrest_sub_rows:
    lsl x9, x8, #5
    ldr x0, [x24, x8, lsl #3]
    add x4, x13, x9
    mov w1, #0
.Lrest_sub_cvol_c:
    ldr w2, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w23
    b.lo .Lrest_sub_cvol_c
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lrest_sub_rows

.Lskip_rest_sub:
    adrp x8, saved_sc_valid
    add x8, x8, :lo12:saved_sc_valid
    ldr w28, [x8]
    cbz w28, .Lskip_rest_sc

    adrp x8, saved_sc_step
    add x8, x8, :lo12:saved_sc_step
    ldr w17, [x8]
    cmp w17, #2
    b.lo .Lskip_rest_sc
    cmp w17, #4
    b.hi .Lskip_rest_sc

    ldr x24, [x21, #0x410]
    ldr x25, [x21, #0x418]
    ldr x26, [x21, #0x3e8]
    ldr x27, [x21, #0x3f8]
    CHECK_PTR x24, .Lskip_rest_sc
    CHECK_PTR x25, .Lskip_rest_sc
    CHECK_PTR x26, .Lskip_rest_sc
    CHECK_PTR x27, .Lskip_rest_sc

    mov w8, #0
.Lchk_rest_sc_rows:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, .Lskip_rest_sc
    ldr x9, [x25, x8, lsl #3]
    CHECK_PTR x9, .Lskip_rest_sc
    ldr x9, [x26, x8, lsl #3]
    CHECK_PTR x9, .Lskip_rest_sc
    ldr x9, [x27, x8, lsl #3]
    CHECK_PTR x9, .Lskip_rest_sc
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lchk_rest_sc_rows

    mov w8, #0
    adrp x12, orig_sc_curr
    add x12, x12, :lo12:orig_sc_curr
    adrp x13, orig_sc_vfloat
    add x13, x13, :lo12:orig_sc_vfloat
    adrp x14, orig_sc_cond
    add x14, x14, :lo12:orig_sc_cond
    adrp x15, orig_sc_csoc
    add x15, x15, :lo12:orig_sc_csoc
.Lrest_sc_rows:
    lsl x9, x8, #4

    ldr x0, [x24, x8, lsl #3]
    add x4, x12, x9
    mov w1, #0
.Lrest_sc_curr_c:
    ldr w2, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w17
    b.lo .Lrest_sc_curr_c

    ldr x0, [x25, x8, lsl #3]
    add x4, x13, x9
    mov w1, #0
.Lrest_sc_vf_c:
    ldr w2, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w17
    b.lo .Lrest_sc_vf_c

    ldr x0, [x26, x8, lsl #3]
    add x4, x14, x9
    mov w1, #0
.Lrest_sc_cond_c:
    ldr w2, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w17
    b.lo .Lrest_sc_cond_c

    ldr x0, [x27, x8, lsl #3]
    add x4, x15, x9
    mov w1, #0
.Lrest_sc_csoc_c:
    ldr w2, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w17
    b.lo .Lrest_sc_csoc_c

    add w8, w8, #1
    cmp w8, w22
    b.lo .Lrest_sc_rows

    // Restore guarded Dual-Cell Sub-Battery SC Cond (pdata + 0x400)
    adrp x8, saved_sc_sub_valid
    add x8, x8, :lo12:saved_sc_sub_valid
    ldr w9, [x8]
    cbz w9, .Lskip_rest_sc

    ldr x24, [x21, #0x400]
    CHECK_PTR x24, .Lskip_rest_sc
    mov w8, #0
.Lchk_rest_sc_sub_rows:
    ldr x9, [x24, x8, lsl #3]
    CHECK_PTR x9, .Lskip_rest_sc
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lchk_rest_sc_sub_rows

    mov w8, #0
    adrp x14, orig_sc_cond_sub
    add x14, x14, :lo12:orig_sc_cond_sub
.Lrest_sc_sub_rows:
    lsl x9, x8, #4
    ldr x0, [x24, x8, lsl #3]
    add x4, x14, x9
    mov w1, #0
.Lrest_sc_sub_c:
    ldr w2, [x4, x1, lsl #2]
    str w2, [x0, x1, lsl #2]
    add w1, w1, #1
    cmp w1, w17
    b.lo .Lrest_sc_sub_c
    add w8, w8, #1
    cmp w8, w22
    b.lo .Lrest_sc_sub_rows

.Lskip_rest_sc:
    adrp x8, saved_valid
    add x8, x8, :lo12:saved_valid
    str wzr, [x8]
    adrp x8, saved_sub_valid
    add x8, x8, :lo12:saved_sub_valid
    str wzr, [x8]
    adrp x8, saved_sc_valid
    add x8, x8, :lo12:saved_sc_valid
    str wzr, [x8]
    adrp x8, saved_sc_sub_valid
    add x8, x8, :lo12:saved_sc_sub_valid
    str wzr, [x8]

    TRIGGER_WIRED_REEVAL .Lskip_reeval_exit
.Lskip_reeval_exit:

    sub w16, w23, #1
    adrp x12, orig_dc_iout
    add x12, x12, :lo12:orig_dc_iout
    adrp x13, orig_dc_vfloat
    add x13, x13, :lo12:orig_dc_vfloat
    adrp x0, str_restored
    add x0, x0, :lo12:str_restored
    mov w1, w23
    ldr w2, [x12]
    ldr w3, [x12, x16, lsl #2]
    ldr w4, [x13]
    ldr w5, [x13, x16, lsl #2]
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
    .space (0x170 - 0x18 - (. - 1b)), 0
    .quad init_module
    .space (0x3d8 - 0x170 - 8), 0
    .quad cleanup_module
    .space (0x440 - 0x3d8 - 8), 0
.size __this_module, 0x440

.section __versions, "a", @progbits
.p2align 3
.macro VER_ENTRY crc, name
    .quad \crc
99:
    .asciz "\name"
    .space (56 - (. - 99b)), 0
.endm
    VER_ENTRY 0xea759d7f, module_layout
    VER_ENTRY 0x92997ed8, _printk
    VER_ENTRY 0x60e98d99, power_supply_get_by_name
    VER_ENTRY 0xcf81c81f, power_supply_get_drvdata
    VER_ENTRY 0x5d2d21f4, power_supply_put

.section .modinfo, "a", @progbits
.p2align 0
    .asciz "license=GPL"
    .asciz "author=@爱丽数码"
    .asciz "description=Z Fold6 (SM-F9560) Dual-Cell Wired PPS DC Step Charging Live Unlock"
    .asciz "name=dc_step_unlock"
    .asciz "vermagic=6.1.145-android14-11-3254009-abF9560ZCS4DZG3 SMP preempt mod_unload modversions aarch64"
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
