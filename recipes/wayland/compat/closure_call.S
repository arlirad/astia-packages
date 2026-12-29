    .text
    .globl astia_closure_call
    .type astia_closure_call, @function
astia_closure_call:
    push %rbp
    mov %rsp, %rbp
    push %rbx
    push %r12
    mov %rdi, %r12
    mov %rsi, %rbx
    mov %edx, %eax
    cmp $6, %eax
    jle .Lload_regs
    sub $6, %eax
    lea 15(,%rax,8), %rcx
    and $-16, %rcx
    sub %rcx, %rsp
    mov %rsp, %rdi
    lea 48(%rbx), %rsi
    mov %eax, %ecx
    rep movsq
.Lload_regs:
    mov 0(%rbx), %rdi
    mov 8(%rbx), %rsi
    mov 16(%rbx), %rdx
    mov 24(%rbx), %rcx
    mov 32(%rbx), %r8
    mov 40(%rbx), %r9
    call *%r12
    lea -16(%rbp), %rsp
    pop %r12
    pop %rbx
    pop %rbp
    ret
    .size astia_closure_call, .-astia_closure_call
    .section .note.GNU-stack,"",@progbits
