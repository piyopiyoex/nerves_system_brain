/*
 * 段階 1: Linux のカーネルの続きへ戻る。
 * ページ(物理 PA)の配置: +0x000 コード / +0x800 記録の雛形(0x184) / +0xC00 パラメーター
 * パラメーター: 0x00 sp, 0x04 SCTLR, 0x08 TTBR, 0x0C DACR, 0x10 自作の表, 0x14 断片数, 0x18〜 断片の物理アドレス(各 128KB)
 *   0x60 IRQ sp/lr/spsr, 0x6C ABT, 0x78 UND, 0x84 FIQ sp/lr/spsr, 0x90 FIQ r8-r12
 */
#include <linux/linkage.h>

#define CHUNK	0x20000

	.text
	.arm
	.align	5
	.globl	strres_blob_start
	.globl	strres_blob_end
	.globl	strres_tramp_off

strres_blob_start:
/* int str_enter(u32 page_pa) — 線形写像の VA から呼ぶ。IRQ/FIQ 禁止済み */
	stmfd	sp!, {r4-r12, lr}
	adr	r1, strres_blob_start
	add	r3, r1, #0xC00
	str	sp, [r3, #0x00]
	mrc	p15, 0, r2, c1, c0, 0
	str	r2, [r3, #0x04]
	mrc	p15, 0, r2, c2, c0, 0
	str	r2, [r3, #0x08]
	mrc	p15, 0, r2, c3, c0, 0
	str	r2, [r3, #0x0C]
	mrs	r5, cpsr
	msr	cpsr_c, #0xD2			@ IRQ
	str	sp, [r3, #0x60]
	str	lr, [r3, #0x64]
	mrs	r2, spsr
	str	r2, [r3, #0x68]
	msr	cpsr_c, #0xD7			@ ABT
	str	sp, [r3, #0x6C]
	str	lr, [r3, #0x70]
	mrs	r2, spsr
	str	r2, [r3, #0x74]
	msr	cpsr_c, #0xDB			@ UND
	str	sp, [r3, #0x78]
	str	lr, [r3, #0x7C]
	mrs	r2, spsr
	str	r2, [r3, #0x80]
	msr	cpsr_c, #0xD1			@ FIQ
	str	sp, [r3, #0x84]
	str	lr, [r3, #0x88]
	mrs	r2, spsr
	str	r2, [r3, #0x8C]
	add	r2, r3, #0x90
	stmia	r2, {r8-r12}
	msr	cpsr_c, r5

	mov	r4, r0
1:	mrc	p15, 0, r15, c7, c14, 3
	bne	1b
	mov	r1, #0
	mcr	p15, 0, r1, c7, c10, 4
	mcr	p15, 0, r1, c7, c5, 0
	adr	r2, phys_cont
	adr	r3, strres_blob_start
	sub	r2, r2, r3
	add	r2, r2, r4
	mrc	p15, 0, r1, c1, c0, 0
	bic	r1, r1, #0x1000
	bic	r1, r1, #0x5
	mcr	p15, 0, r1, c1, c0, 0
	mov	pc, r2
	nop
	nop
phys_cont:
	mov	r1, #0
	mcr	p15, 0, r1, c8, c7, 0

	@ 物理 0x40000000〜0x40200000 を断片へ退避
	add	r10, r4, #0xC00
	ldr	r11, [r10, #0x14]
	add	r12, r10, #0x18
	mov	r6, #0x40000000
2:	ldr	r7, [r12], #4
	mov	r8, #CHUNK
3:	ldmia	r6!, {r0-r3}
	stmia	r7!, {r0-r3}
	subs	r8, r8, #16
	bne	3b
	subs	r11, r11, #1
	bne	2b

	@ 記録を 0x400E8400 へ
	add	r5, r4, #0x800
	ldr	r6, =0x400E8400
	mov	r7, #0x184
4:	ldr	r1, [r5], #4
	str	r1, [r6], #4
	subs	r7, r7, #4
	bne	4b

	@ 10MB のバイト和
	ldr	r6, =0x40200000
	ldr	r7, =0x00A00000
	mov	r8, #0
	mov	r9, #0xFF
5:	ldr	r1, [r6], #4
	and	r2, r1, r9
	add	r8, r8, r2
	and	r2, r9, r1, lsr #8
	add	r8, r8, r2
	and	r2, r9, r1, lsr #16
	add	r8, r8, r2
	add	r8, r8, r1, lsr #24
	subs	r7, r7, #4
	bne	5b
	ldr	r6, =0x400E8400
	str	r8, [r6, #0x170]
	mvn	r2, r8
	str	r2, [r6, #0x174]
	mov	r3, r6
	mov	r7, #0x178
	mov	r8, #0
6:	ldrb	r1, [r3], #1
	add	r8, r8, r1
	subs	r7, r7, #1
	bne	6b
	str	r8, [r6, #0x178]
	mvn	r2, r8
	str	r2, [r6, #0x17C]

	adr	r5, ocram_tail
	adr	r7, ocram_tail_end
	mov	r6, #0x8000
7:	ldr	r1, [r5], #4
	str	r1, [r6], #4
	cmp	r5, r7
	blo	7b
	mov	pc, #0x8000
	.ltorg

ocram_tail:
	ldr	r1, =0x800E0044
	ldr	r0, [r1]
	orr	r0, r0, #1
	str	r0, [r1]
	nop
	nop
	nop
	nop
	nop
	nop
	ldr	r0, [r1]
	orr	r0, r0, #0x1000000
	str	r0, [r1]
	nop
	nop
	nop
	nop
	ldr	r1, =0x80044100
	ldr	r0, =0xFFFF0000
	str	r0, [r1, #8]
	ldr	r0, =0x3E770000
	str	r0, [r1, #4]
	mov	r0, #2
	str	r0, [r1, #8]
	mov	r0, #1
	str	r0, [r1, #4]
	ldr	r2, =0x10000000
8:	subs	r2, r2, #1
	bne	8b
	ldr	r5, =0x80056000
9:	ldr	r0, [r5, #0x10]
	tst	r0, #0xFF00
	bne	9b
	ldr	r0, =0x57A2FA11
	str	r0, [r5, #0xB0]
10:	ldr	r0, [r5, #0x10]
	tst	r0, #0xFF00
	bne	10b
	ldr	r1, =0x800401E4
	mov	r0, #2
	str	r0, [r1]
11:	b	11b
	.ltorg
ocram_tail_end:

/* EBOOT からここへ(MMU on・自作の表・恒等写像・SVC・IRQ/FIQ 禁止) */
resume_tramp:
	mrc	p15, 0, r1, c1, c0, 0
	bic	r1, r1, #0x1000
	bic	r1, r1, #0x5
	mcr	p15, 0, r1, c1, c0, 0
	nop
	nop
	nop
	mov	r0, #0
	mcr	p15, 0, r0, c7, c7, 0		@ I/D キャッシュ無効化(EBOOT の汚れを捨てる)
	mcr	p15, 0, r0, c8, c7, 0
	ldr	r5, =0x80056000
20:	ldr	r0, [r5, #0x10]
	tst	r0, #0xFF00
	bne	20b
	ldr	r0, =0x57A2600D
	str	r0, [r5, #0xB0]			@ PERSISTENT5 = 入口に来た
21:	ldr	r0, [r5, #0x10]
	tst	r0, #0xFF00
	bne	21b

	adr	r4, strres_blob_start		@ ここでは物理アドレス
	add	r10, r4, #0xC00
	ldr	r11, [r10, #0x14]
	add	r12, r10, #0x18
	mov	r6, #0x40000000
22:	ldr	r7, [r12], #4
	mov	r8, #CHUNK
23:	ldmia	r7!, {r0-r3}
	stmia	r6!, {r0-r3}
	subs	r8, r8, #16
	bne	23b
	subs	r11, r11, #1
	bne	22b

	ldr	r0, [r10, #0x10]
	mcr	p15, 0, r0, c2, c0, 0		@ 自作の表
	mvn	r0, #0
	mcr	p15, 0, r0, c3, c0, 0
	mov	r0, #0
	mcr	p15, 0, r0, c8, c7, 0
	ldr	r0, [r10, #0x04]
	mcr	p15, 0, r0, c1, c0, 0		@ Linux の SCTLR(MMU・キャッシュ on)
	nop
	nop
	adr	r1, va_cont
	add	r1, r1, #0x80000000		@ 線形写像の VA へ
	mov	pc, r1
va_cont:
	add	r10, r10, #0x80000000
	ldr	r0, [r10, #0x08]
	mcr	p15, 0, r0, c2, c0, 0		@ Linux の表
	ldr	r0, [r10, #0x0C]
	mcr	p15, 0, r0, c3, c0, 0
	mov	r0, #0
	mcr	p15, 0, r0, c8, c7, 0
	mcr	p15, 0, r0, c7, c5, 0
	msr	cpsr_c, #0xD2
	ldr	sp, [r10, #0x60]
	ldr	lr, [r10, #0x64]
	ldr	r0, [r10, #0x68]
	msr	spsr_cxsf, r0
	msr	cpsr_c, #0xD7
	ldr	sp, [r10, #0x6C]
	ldr	lr, [r10, #0x70]
	ldr	r0, [r10, #0x74]
	msr	spsr_cxsf, r0
	msr	cpsr_c, #0xDB
	ldr	sp, [r10, #0x78]
	ldr	lr, [r10, #0x7C]
	ldr	r0, [r10, #0x80]
	msr	spsr_cxsf, r0
	mov	r7, r10				@ FIQ では r8-r12 が切り替わるので r7 を使う
	msr	cpsr_c, #0xD1
	ldr	sp, [r7, #0x84]
	ldr	lr, [r7, #0x88]
	ldr	r0, [r7, #0x8C]
	msr	spsr_cxsf, r0
	add	r0, r7, #0x90
	ldmia	r0, {r8-r12}
	msr	cpsr_c, #0xD3
	ldr	sp, [r10, #0x00]
	mov	r0, #1
	ldmfd	sp!, {r4-r12, pc}
	.ltorg
strres_blob_end:

	.data
	.align	2
strres_tramp_off:
	.word	resume_tramp - strres_blob_start
