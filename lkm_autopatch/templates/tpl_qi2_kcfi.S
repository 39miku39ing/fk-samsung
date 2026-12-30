// Data-driven RAM-only Qi2 MPP Unlock template (KCFI + PAC, Linux 6.1/6.6/6.12+)
// Offsets are populated dynamically into .rodata `qi2_cfg` by lkm_autopatch.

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
.globl qi2_cfg
.type qi2_cfg, %object
qi2_cfg:
    .word 0x464B5132            // +0x00 magic 'FKQ2'
    .word 0                     // +0x04 off_pdata
    .word 0                     // +0x08 off_mpp_disable
    .word 0                     // +0x0c off_max_cnt
    .word 0                     // +0x10 off_epp_init
    .word 0                     // +0x14 off_epp_mid1
    .word 0                     // +0x18 off_epp_mid2
    .word 0                     // +0x1c off_epp_final
.size qi2_cfg, 32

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
saved_mpp_valid:
    .zero 4
orig_mpp_disable:
    .zero 4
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
    stp x27, x28, [sp, #0x50]
    mov x29, sp

    adrp x28, qi2_cfg
    add x28, x28, :lo12:qi2_cfg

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
    ldr w9, [x28, #0x04]        // off_pdata
    ldr x21, [x0, x9]           // drvdata->pdata
    cbz x21, .Lnull_ptr
    cmn x21, #0xfff
    b.hs .Lnull_ptr

    ldr w9, [x28, #0x08]        // off_mpp_disable
    cbz w9, .Lnull_ptr
    ldrb w22, [x21, x9]         // pdata->mpp_disable
    cmp w22, #1
    b.hi .Lbad_val

    cbnz w19, .Lrestore_mpp

    // Save original mpp_disable in .bss before clearing it to 0
    adrp x14, orig_mpp_disable
    add x14, x14, :lo12:orig_mpp_disable
    str w22, [x14]
    adrp x14, saved_mpp_valid
    add x14, x14, :lo12:saved_mpp_valid
    mov w8, #1
    str w8, [x14]

    strb wzr, [x21, x9]

    // Check if all 5 EPP offsets are configured
    ldr w9, [x28, #0x0c]
    cbz w9, .Lno_epp_cfg
    ldr w10, [x28, #0x10]
    cbz w10, .Lno_epp_cfg
    ldr w11, [x28, #0x14]
    cbz w11, .Lno_epp_cfg
    ldr w12, [x28, #0x18]
    cbz w12, .Lno_epp_cfg
    ldr w13, [x28, #0x1c]
    cbz w13, .Lno_epp_cfg

    ldr w23, [x21, x9]
    ldr w24, [x21, x10]
    ldr w25, [x21, x11]
    ldr w26, [x21, x12]
    ldr w27, [x21, x13]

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
    adrp x14, orig_max_cnt
    add x14, x14, :lo12:orig_max_cnt
    str w23, [x14]
    adrp x14, orig_epp_t
    add x14, x14, :lo12:orig_epp_t
    stp w24, w25, [x14]
    stp w26, w27, [x14, #8]
    adrp x14, saved_epp_valid
    add x14, x14, :lo12:saved_epp_valid
    mov w8, #1
    str w8, [x14]

    // Relax retry limit (-> 15) and cooldown delays (-> 0/0/0/500 ms)
    mov w8, #15
    str w8, [x21, x9]
    str wzr, [x21, x10]
    str wzr, [x21, x11]
    str wzr, [x21, x12]
    mov w8, #500
    str w8, [x21, x13]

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

.Lno_epp_cfg:
    adrp x9, saved_epp_valid
    add x9, x9, :lo12:saved_epp_valid
    str wzr, [x9]
    adrp x0, str_ok_basic
    add x0, x0, :lo12:str_ok_basic
    mov w1, w22
    mov w2, w19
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

.Lrestore_mpp:
    adrp x14, saved_mpp_valid
    add x14, x14, :lo12:saved_mpp_valid
    ldr w8, [x14]
    cmp w8, #1
    b.ne .Lskip_mpp_restore
    adrp x15, orig_mpp_disable
    add x15, x15, :lo12:orig_mpp_disable
    ldr w19, [x15]
    strb w19, [x21, x9]
    str wzr, [x14]
    b .Ldo_restore

.Lskip_mpp_restore:
    mov w19, w22

.Ldo_restore:
    adrp x9, saved_epp_valid
    add x9, x9, :lo12:saved_epp_valid
    ldr w8, [x9]
    cmp w8, #1
    b.ne .Lrestore_basic

    adrp x14, orig_max_cnt
    add x14, x14, :lo12:orig_max_cnt
    ldr w23, [x14]
    adrp x14, orig_epp_t
    add x14, x14, :lo12:orig_epp_t
    ldp w24, w25, [x14]
    ldp w26, w27, [x14, #8]

    ldr w10, [x28, #0x0c]
    str w23, [x21, x10]
    ldr w10, [x28, #0x10]
    str w24, [x21, x10]
    ldr w10, [x28, #0x14]
    str w25, [x21, x10]
    ldr w10, [x28, #0x18]
    str w26, [x21, x10]
    ldr w10, [x28, #0x1c]
    str w27, [x21, x10]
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
    ldp x27, x28, [sp, #0x50]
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
    mov w0, #0                  // mode 0: save original & unlock (mpp_disable=0)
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
    mov w0, #1                  // mode 1: restore saved orig_mpp_disable & EPP params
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
    .asciz "description=Universal One UI Qi2 MPP Live Unlock"
    .asciz "name=qi2_mpp_unlock"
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
