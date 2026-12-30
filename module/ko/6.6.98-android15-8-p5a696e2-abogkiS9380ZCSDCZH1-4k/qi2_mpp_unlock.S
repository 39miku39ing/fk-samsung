// Zero-partition-flash, RAM-only Qi2 MPP unlock module for Samsung Galaxy S25 Ultra (SM-S9380)
// Target kernel: 6.6.98-android15-8-p5a696e2-abogkiS9380ZCSDCZH1-4k (aarch64, PAC, SCS, KCFI, MODVERSIONS)
// Target driver: stwlc89-charger.ko (pdata = drvdata + 0x10)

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
    .asciz "mfc-charger"
str_err_psy:
    .asciz "\0013qi2_mpp_unlock: mfc-charger not found\n"
str_err_ptr:
    .asciz "\0013qi2_mpp_unlock: null charger/pdata\n"
str_err_val:
    .asciz "\0013qi2_mpp_unlock: unexpected mpp_disable=%u, aborting write\n"
str_ok_basic:
    .asciz "\0016qi2_mpp_unlock: pdata->mpp_disable %u -> %u\n"
str_ok_load:
    .asciz "\0016qi2_mpp_unlock: mpp_disable %u->%u max_cnt %u->%u\n"
str_ok_epp:
    .asciz "\0016qi2_mpp_unlock: epp_time %u/%u/%u/%u -> 0/0/0/500\n"
str_warn_epp:
    .asciz "\0014qi2_mpp_unlock: epp params out of range (max_cnt=%u), skipped\n"
str_ok_restore:
    .asciz "\0016qi2_mpp_unlock: restored mpp_disable %u->%u max_cnt=%u\n"
str_ok_restore_epp:
    .asciz "\0016qi2_mpp_unlock: restored epp_time=%u/%u/%u/%u\n"

.section .bss, "aw", @nobits
.p2align 3
saved_epp_valid:
    .zero 4
orig_max_cnt:
    .zero 4
orig_epp_t:
    .zero 16

.section .text, "ax", @progbits
.p2align 2
.type set_mpp_disable, %function
set_mpp_disable:
    paciasp
    stp x29, x30, [sp, #-0x60]!
    stp x19, x20, [sp, #0x10]
    stp x21, x22, [sp, #0x20]
    stp x23, x24, [sp, #0x30]
    stp x25, x26, [sp, #0x40]
    str x27, [sp, #0x50]
    mov x29, sp

    mov w19, w0
    adrp x0, str_psy
    add x0, x0, :lo12:str_psy
    bl power_supply_get_by_name
    cbz x0, .Lno_psy
    mov x20, x0

    bl power_supply_get_drvdata
    cbz x0, .Lnull_ptr
    cmn x0, #0xfff
    b.hs .Lnull_ptr
    ldr x21, [x0, #0x10]         // stwlc89_charger_data->pdata
    cbz x21, .Lnull_ptr
    cmn x21, #0xfff
    b.hs .Lnull_ptr

    ldrb w22, [x21, #0x17c]      // pdata->mpp_disable
    cmp w22, #1
    b.hi .Lbad_val

    strb w19, [x21, #0x17c]

    cbnz w19, .Ldo_restore

    // Load original mpp_epp_max_count (0x14c) and epp_time_{init,mid_1,mid_2,final} (0x168..0x174)
    ldr w23, [x21, #0x14c]
    ldr w24, [x21, #0x168]
    ldr w25, [x21, #0x16c]
    ldr w26, [x21, #0x170]
    ldr w27, [x21, #0x174]

    cbz w23, .Lepp_bad
    cmp w23, #30
    b.hi .Lepp_bad
    mov w8, #10000
    cmp w24, w8
    b.hi .Lepp_bad
    cmp w25, w8
    b.hi .Lepp_bad
    cmp w26, w8
    b.hi .Lepp_bad
    cmp w27, w8
    b.hi .Lepp_bad

    // Save originals in .bss before patching
    adrp x9, orig_max_cnt
    add x9, x9, :lo12:orig_max_cnt
    str w23, [x9]
    adrp x9, orig_epp_t
    add x9, x9, :lo12:orig_epp_t
    stp w24, w25, [x9]
    stp w26, w27, [x9, #8]
    adrp x9, saved_epp_valid
    add x9, x9, :lo12:saved_epp_valid
    mov w8, #1
    str w8, [x9]

    // Relax retry limit (-> 15) and cooldown delays (-> 0/0/0/500 ms)
    mov w8, #15
    str w8, [x21, #0x14c]
    str wzr, [x21, #0x168]
    str wzr, [x21, #0x16c]
    str wzr, [x21, #0x170]
    mov w8, #500
    str w8, [x21, #0x174]

    adrp x0, str_ok_load
    add x0, x0, :lo12:str_ok_load
    mov w1, w22
    mov w2, w19
    mov w3, w23
    mov w4, #15
    bl _printk

    adrp x0, str_ok_epp
    add x0, x0, :lo12:str_ok_epp
    mov w1, w24
    mov w2, w25
    mov w3, w26
    mov w4, w27
    bl _printk
    b .Lput_ok

.Lepp_bad:
    adrp x9, saved_epp_valid
    add x9, x9, :lo12:saved_epp_valid
    str wzr, [x9]

    adrp x0, str_ok_basic
    add x0, x0, :lo12:str_ok_basic
    mov w1, w22
    mov w2, w19
    bl _printk

    adrp x0, str_warn_epp
    add x0, x0, :lo12:str_warn_epp
    mov w1, w23
    bl _printk
    b .Lput_ok

.Ldo_restore:
    adrp x9, saved_epp_valid
    add x9, x9, :lo12:saved_epp_valid
    ldr w8, [x9]
    cmp w8, #1
    b.ne .Lrestore_basic

    adrp x10, orig_max_cnt
    add x10, x10, :lo12:orig_max_cnt
    ldr w23, [x10]
    adrp x10, orig_epp_t
    add x10, x10, :lo12:orig_epp_t
    ldp w24, w25, [x10]
    ldp w26, w27, [x10, #8]

    str w23, [x21, #0x14c]
    str w24, [x21, #0x168]
    str w25, [x21, #0x16c]
    str w26, [x21, #0x170]
    str w27, [x21, #0x174]
    str wzr, [x9]

    adrp x0, str_ok_restore
    add x0, x0, :lo12:str_ok_restore
    mov w1, w22
    mov w2, w19
    mov w3, w23
    bl _printk

    adrp x0, str_ok_restore_epp
    add x0, x0, :lo12:str_ok_restore_epp
    mov w1, w24
    mov w2, w25
    mov w3, w26
    mov w4, w27
    bl _printk
    b .Lput_ok

.Lrestore_basic:
    adrp x0, str_ok_basic
    add x0, x0, :lo12:str_ok_basic
    mov w1, w22
    mov w2, w19
    bl _printk

.Lput_ok:
    mov x0, x20
    bl power_supply_put
    mov w0, #0
    b .Lret

.Lno_psy:
    adrp x0, str_err_psy
    add x0, x0, :lo12:str_err_psy
    bl _printk
    mov w0, #-19
    b .Lret

.Lnull_ptr:
    adrp x0, str_err_ptr
    add x0, x0, :lo12:str_err_ptr
    bl _printk
    mov x0, x20
    bl power_supply_put
    mov w0, #-19
    b .Lret

.Lbad_val:
    adrp x0, str_err_val
    add x0, x0, :lo12:str_err_val
    mov w1, w22
    bl _printk
    mov x0, x20
    bl power_supply_put
    mov w0, #-22

.Lret:
    ldr x27, [sp, #0x50]
    ldp x25, x26, [sp, #0x40]
    ldp x23, x24, [sp, #0x30]
    ldp x21, x22, [sp, #0x20]
    ldp x19, x20, [sp, #0x10]
    ldp x29, x30, [sp], #0x60
    autiasp
    ret
.size set_mpp_disable, . - set_mpp_disable

.section .init.text, "ax", @progbits
.p2align 2
    .word 0x36b1c5a6
.globl init_module
.type init_module, %function
init_module:
    paciasp
    stp x29, x30, [sp, #-0x10]!
    mov x29, sp
    mov w0, #0
    bl set_mpp_disable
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
    mov w0, #1
    bl set_mpp_disable
    ldp x29, x30, [sp], #0x10
    autiasp
    ret
.size cleanup_module, . - cleanup_module

.section .gnu.linkonce.this_module, "aw", @progbits
.p2align 6
.globl __this_module
__this_module:
    .space 0x18, 0
    .asciz "qi2_mpp_unlock"
    .space (0x188 - 0x18 - 15), 0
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
    .asciz "description=S25 Ultra (SM-S9380) STWLC89 Qi2 MPP Live Unlock"
    .asciz "name=qi2_mpp_unlock"
    .asciz "vermagic=6.6.98-android15-8-p5a696e2-abogkiS9380ZCSDCZH1-4k SMP preempt mod_unload modversions aarch64"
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
