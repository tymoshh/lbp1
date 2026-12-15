        .section .text
        .globl _start
        .type _start,@function
_start:
        li      3, 42
        blr
        .size _start, .-_start

        .globl add
        .type add,@function
add:
        add     3, 3, 4
        blr
        .size add, .-add
