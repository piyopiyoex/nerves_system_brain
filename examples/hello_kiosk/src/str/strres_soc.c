// SPDX-License-Identifier: GPL-2.0-only
/*
 * 段階 2: SoC の基本部分(POWER の VDDD・CLKCTRL・PINCTRL・ICOLL・TIMROT)の退避と復元。
 * 電源断の直前に strsoc_save()、Linux の続きへ戻った直後に strsoc_restore() を呼ぶ(どちらも IRQ 禁止の中)。
 * 復帰直後はタイマーが止まっているので、待ちはすべて回数で打ち切る空回し。
 *
 * 触らないもの: EMI(DRAM)のクロック(HW_CLKCTRL_EMI、FRAC0 の EMI の 1 バイト、CLKSEQ の BYPASS_EMI)、
 * DRAM のピン(PINCTRL バンク 5・6、EMI_*)。xldr が DRAM を起こした設定のまま使う。
 */
#include <linux/kernel.h>
#include <linux/io.h>
#include "strres_soc.h"

#define SET 4
#define CLR 8
#define SFTRST BIT(31)
#define CLKGATE BIT(30)

static void __iomem *icoll, *pinctrl, *clkctrl, *power, *timrot;
static void __iomem *ssp0, *ssp1, *apbh, *lradc, *saif0, *saif1;	/* SAIF0 = 音声 I2S(コーデックへの MCLK 512fs もここから) */	/* SSP0 = eMMC(mmcblk0、ブートローダーの置き場)、SSP1 = SD(mmcblk1、ルート FS) */	/* SD(mmcblk1)のコントローラーと、その DMA */
/* SSP1: 0x000 CTRL0, 0x040 BLOCK_SIZE, 0x070 TIMING, 0x080 CTRL1, 0x0E0 DDR_CTRL, 0x0F0 DLL_CTRL
 * APBH: 0x000 CTRL0, 0x010 CTRL1, 0x020 CTRL2, 0x030 CHANNEL_CTRL, 0x040 DEVSEL, 0x050 BURST_SIZE */
static u32 s_ssp[6], s_ssp0[6], s_apbh[6];
/* LRADC(タッチ・電池測定): 0x00 CTRL0, 0x10 CTRL1, 0x20 CTRL2, 0x30 CTRL3, 0x50+0x10n CHn(設定ビットのみ), 0xD0+0x10n DELAYn, 0x140 CTRL4 */
static u32 s_lradc_ctrl[4], s_lradc_ch[8], s_lradc_delay[4], s_lradc_ctrl4;
static u32 s_saif_ctrl[2];
static const u16 ssp_off[6] = { 0x000, 0x040, 0x070, 0x080, 0x0E0, 0x0F0 };

/* 退避した値 */
static u32 s_vddd;
static u32 s_pll[3][2];			/* PLL0CTRL0/1, PLL1CTRL0/1, PLL2CTRL0 */
static u32 s_cpu, s_hbus, s_xbus, s_xtal, s_frac0, s_frac1, s_clkseq;
static u32 s_div[12];			/* 0x90〜0x160(EMI 0xF0 は使わない) */
static u32 s_pctrl;
static u32 s_mux[10], s_drive[20], s_pull[5], s_dout[5], s_doe[5];
static u32 s_p2i[5], s_irqen[5], s_irqlev[5], s_irqpol[5];
static u32 s_ictrl, s_vbase, s_intr[128];
static u32 s_rot, s_tim[4], s_fix[4], s_run1;

u32 strsoc_diag;			/* 復元中に見つけた異常(ビット) */

static int spin_until_clear(void __iomem *reg, u32 mask)
{
	int i;

	for (i = 0; i < 2000000; i++)
		if (!(readl(reg) & mask))
			return 0;
	return -1;
}

static int spin_until_set(void __iomem *reg, u32 mask)
{
	int i;

	for (i = 0; i < 2000000; i++)
		if (readl(reg) & mask)
			return 0;
	return -1;
}

static void spin(int n)
{
	volatile int i;

	for (i = 0; i < n; i++)
		;
}

/* stmp_reset_block と同じ手順(udelay の代わりに空回し) */
static int block_reset(void __iomem *reg)
{
	writel(SFTRST, reg + CLR);
	if (spin_until_clear(reg, SFTRST))
		return -1;
	writel(CLKGATE, reg + CLR);
	writel(SFTRST, reg + SET);
	if (spin_until_set(reg, CLKGATE))
		return -1;
	writel(SFTRST, reg + CLR);
	if (spin_until_clear(reg, SFTRST))
		return -1;
	writel(CLKGATE, reg + CLR);
	return spin_until_clear(reg, CLKGATE);
}

int strsoc_map(void)
{
	icoll = ioremap(0x80000000, 0x2000);
	pinctrl = ioremap(0x80018000, 0x2000);
	clkctrl = ioremap(0x80040000, 0x400);
	power = ioremap(0x80044000, 0x200);
	timrot = ioremap(0x80068000, 0x200);
	ssp0 = ioremap(0x80010000, 0x200);
	ssp1 = ioremap(0x80012000, 0x200);
	apbh = ioremap(0x80004000, 0x200);
	lradc = ioremap(0x80050000, 0x200);
	saif0 = ioremap(0x80042000, 0x100);
	saif1 = ioremap(0x80046000, 0x100);
	if (!icoll || !pinctrl || !clkctrl || !power || !timrot || !ssp0 || !ssp1 || !apbh || !lradc || !saif0 || !saif1) {
		strsoc_unmap();
		return -ENOMEM;
	}
	return 0;
}

void strsoc_unmap(void)
{
	if (icoll) iounmap(icoll);
	if (pinctrl) iounmap(pinctrl);
	if (clkctrl) iounmap(clkctrl);
	if (power) iounmap(power);
	if (timrot) iounmap(timrot);
	icoll = pinctrl = clkctrl = power = timrot = NULL;
	if (ssp1) iounmap(ssp1);
	if (ssp0) iounmap(ssp0);
	if (apbh) iounmap(apbh);
	if (lradc) iounmap(lradc);
	if (saif0) iounmap(saif0);
	if (saif1) iounmap(saif1);
}

void strsoc_save(void)
{
	int i;

	s_vddd = readl(power + 0x40);

	s_pll[0][0] = readl(clkctrl + 0x00);
	s_pll[0][1] = readl(clkctrl + 0x10);
	s_pll[1][0] = readl(clkctrl + 0x20);
	s_pll[1][1] = readl(clkctrl + 0x30);
	s_pll[2][0] = readl(clkctrl + 0x40);
	s_cpu = readl(clkctrl + 0x50);
	s_hbus = readl(clkctrl + 0x60);
	s_xbus = readl(clkctrl + 0x70);
	s_xtal = readl(clkctrl + 0x80);
	for (i = 0; i < 12; i++)
		s_div[i] = readl(clkctrl + 0x90 + i * 0x10);
	s_frac0 = readl(clkctrl + 0x1B0);
	s_frac1 = readl(clkctrl + 0x1C0);
	s_clkseq = readl(clkctrl + 0x1D0);

	s_pctrl = readl(pinctrl + 0x0);
	for (i = 0; i < 10; i++)
		s_mux[i] = readl(pinctrl + 0x100 + i * 0x10);
	for (i = 0; i < 20; i++)
		s_drive[i] = readl(pinctrl + 0x300 + i * 0x10);
	for (i = 0; i < 5; i++) {
		s_pull[i] = readl(pinctrl + 0x600 + i * 0x10);
		s_dout[i] = readl(pinctrl + 0x700 + i * 0x10);
		s_doe[i] = readl(pinctrl + 0xB00 + i * 0x10);
		s_p2i[i] = readl(pinctrl + 0x1000 + i * 0x10);
		s_irqen[i] = readl(pinctrl + 0x1100 + i * 0x10);
		s_irqlev[i] = readl(pinctrl + 0x1200 + i * 0x10);
		s_irqpol[i] = readl(pinctrl + 0x1300 + i * 0x10);
	}

	s_ictrl = readl(icoll + 0x20);
	s_vbase = readl(icoll + 0x40);
	for (i = 0; i < 128; i++)
		s_intr[i] = readl(icoll + 0x120 + i * 0x10);

	s_rot = readl(timrot + 0x0);
	for (i = 0; i < 4; i++) {
		s_tim[i] = readl(timrot + 0x20 + i * 0x40);
		s_fix[i] = readl(timrot + 0x40 + i * 0x40);
	}
	/* クロックソース(timer1 の残り)は最後に。電源断までの時間は止まっていたことにする */
	s_run1 = readl(timrot + 0x70);

	for (i = 0; i < 6; i++) {
		s_ssp[i] = readl(ssp1 + ssp_off[i]);
		s_ssp0[i] = readl(ssp0 + ssp_off[i]);
		s_apbh[i] = readl(apbh + i * 0x10);
	}
	for (i = 0; i < 4; i++) {
		s_lradc_ctrl[i] = readl(lradc + i * 0x10);
		s_lradc_delay[i] = readl(lradc + 0xD0 + i * 0x10);
	}
	for (i = 0; i < 8; i++)
		s_lradc_ch[i] = readl(lradc + 0x50 + i * 0x10);
	s_lradc_ctrl4 = readl(lradc + 0x140);
	s_saif_ctrl[0] = readl(saif0);
	s_saif_ctrl[1] = readl(saif1);
}

/* VDDD の TRG(bit4:0)を 1 段ずつ動かし、DC_OK(HW_POWER_STS bit9)を待つ */
static void vddd_to(u32 trg)
{
	u32 v = readl(power + 0x40);
	u32 cur = v & 0x1F;

	while (cur != trg) {
		cur += cur < trg ? 1 : -1;
		v = (v & ~0x1Fu) | cur;
		writel(v, power + 0x40);
		spin(20000);
		if (spin_until_set(power + 0xC0, BIT(9)))
			strsoc_diag |= BIT(0);
	}
}

void strsoc_restore_power_up(void)
{
	u32 want = s_vddd & 0x1F, cur = readl(power + 0x40) & 0x1F;

	if (want > cur)
		vddd_to(want);
}

void strsoc_restore_power_down(void)
{
	vddd_to(s_vddd & 0x1F);
}

/* 分周器: 止めた(CLKGATE)状態では DIV が入らないので、いったん動かして DIV を入れ、BUSY を待ってから止める */
static void div_restore(u32 off, u32 v, u32 busy)
{
	u32 gate = BIT(31);

	writel(v & ~gate & ~busy, clkctrl + off);
	if (busy && spin_until_clear(clkctrl + off, busy))
		strsoc_diag |= BIT(2);
	if (v & gate)
		writel(v & ~busy, clkctrl + off);
}

void strsoc_restore_clk(void)
{
	int i;
	u32 seq;

	/* PLL: 電源を入れて LOCK を待つ */
	writel(s_pll[0][0], clkctrl + 0x00);
	writel(s_pll[1][0], clkctrl + 0x20);
	writel(s_pll[2][0], clkctrl + 0x40);
	spin(50000);
	if ((s_pll[0][0] & BIT(17)) && spin_until_set(clkctrl + 0x10, BIT(31)))
		strsoc_diag |= BIT(1);
	if ((s_pll[1][0] & BIT(17)) && spin_until_set(clkctrl + 0x30, BIT(31)))
		strsoc_diag |= BIT(1);

	/* CPU を水晶へ逃がしてから CPU の分数分周・分周・HBUS・XBUS を入れる */
	writel(BIT(18), clkctrl + 0x1D4);
	spin(1000);
	writeb(s_frac0 & 0xFF, clkctrl + 0x1B0);		/* CPU */
	writeb((s_frac0 >> 16) & 0xFF, clkctrl + 0x1B2);	/* IO1 */
	writeb((s_frac0 >> 24) & 0xFF, clkctrl + 0x1B3);	/* IO0 */
	/* FRAC0 の +1(EMI)は触らない */
	/* FRAC1 はバイト 0 = PIX、1 = HSADC、2 = GPMI(clk-imx28.c の mxs_clk_ref の番号) */
	writeb(s_frac1 & 0xFF, clkctrl + 0x1C0);		/* PIX */
	writeb((s_frac1 >> 8) & 0xFF, clkctrl + 0x1C1);	/* HSADC */
	writeb((s_frac1 >> 16) & 0xFF, clkctrl + 0x1C2);	/* GPMI */

	writel(s_cpu & ~(BIT(28) | BIT(29)), clkctrl + 0x50);
	if (spin_until_clear(clkctrl + 0x50, BIT(28) | BIT(29)))
		strsoc_diag |= BIT(3);
	writel(s_hbus & ~BIT(31), clkctrl + 0x60);
	if (spin_until_clear(clkctrl + 0x60, BIT(31)))
		strsoc_diag |= BIT(3);
	writel(s_xbus & ~BIT(31), clkctrl + 0x70);
	if (spin_until_clear(clkctrl + 0x70, BIT(31)))
		strsoc_diag |= BIT(3);
	writel(s_xtal, clkctrl + 0x80);

	for (i = 0; i < 12; i++) {
		u32 off = 0x90 + i * 0x10;

		switch (off) {
		case 0x90: case 0xA0: case 0xB0: case 0xC0:	/* SSP0-3 */
		case 0xD0:					/* GPMI */
		case 0x100: case 0x110:				/* SAIF0/1 */
		case 0x120:					/* DIS_LCDIF */
			div_restore(off, s_div[i], BIT(29));
			break;
		case 0xE0:					/* SPDIF */
			writel(s_div[i], clkctrl + off);
			break;
		default:	/* 0xF0 EMI は触らない。0x130 ETM 以降は Linux では使っていない */
			break;
		}
	}

	/* 最後に切替(BYPASS)。EMI の切替は今のまま */
	seq = (s_clkseq & ~BIT(7)) | (readl(clkctrl + 0x1D0) & BIT(7));
	writel(seq, clkctrl + 0x1D0);
	spin(1000);
}

void strsoc_restore_pinctrl(void)
{
	int i;

	writel(SFTRST | CLKGATE, pinctrl + CLR);
	writel(s_pctrl & ~(SFTRST | CLKGATE), pinctrl + 0x0);
	for (i = 0; i < 5; i++)
		writel(s_dout[i], pinctrl + 0x700 + i * 0x10);
	for (i = 0; i < 20; i++)
		writel(s_drive[i], pinctrl + 0x300 + i * 0x10);
	for (i = 0; i < 5; i++)
		writel(s_pull[i], pinctrl + 0x600 + i * 0x10);
	for (i = 0; i < 5; i++)
		writel(s_doe[i], pinctrl + 0xB00 + i * 0x10);
	for (i = 0; i < 10; i++)
		writel(s_mux[i], pinctrl + 0x100 + i * 0x10);
	for (i = 0; i < 5; i++) {
		writel(0, pinctrl + 0x1100 + i * 0x10);
		writel(s_p2i[i], pinctrl + 0x1000 + i * 0x10);
		writel(s_irqlev[i], pinctrl + 0x1200 + i * 0x10);
		writel(s_irqpol[i], pinctrl + 0x1300 + i * 0x10);
		writel(0xFFFFFFFF, pinctrl + 0x1400 + i * 0x10 + CLR);
		writel(s_irqen[i], pinctrl + 0x1100 + i * 0x10);
	}
}

int strsoc_restore_icoll(void)
{
	int i;

	if (block_reset(icoll + 0x20))
		return -1;
	for (i = 0; i < 128; i++)
		writel(s_intr[i] & ~BIT(3), icoll + 0x120 + i * 0x10);	/* SOFTIRQ は落とす */
	writel(s_vbase, icoll + 0x40);
	writel(s_ictrl & ~(SFTRST | CLKGATE), icoll + 0x20);
	return 0;
}

int strsoc_restore_timrot(void)
{
	if (block_reset(timrot + 0x0))
		return -1;
	writel(s_rot & ~(SFTRST | CLKGATE), timrot + 0x0);

	/* timer1(クロックソース・sched_clock): 残りを電源断の直前の値に戻してから、満了後の再装填値を戻す */
	writel((s_tim[1] | BIT(7)) & ~BIT(15), timrot + 0x60);
	writel(s_run1, timrot + 0x80);
	writel(s_tim[1] & ~(BIT(7) | BIT(15)), timrot + 0x60);
	writel(s_fix[1], timrot + 0x80);

	/* timer0(クロックイベント、UPDATE 付きの単発): 1 ms ほど後に一度鳴らして、tick に次を入れ直させる */
	writel(s_tim[0] & ~BIT(15), timrot + 0x20);
	writel(32, timrot + 0x40);
	return 0;
}

u32 strsoc_timer1(void)
{
	return readl(timrot + 0x70);
}

void strsoc_print(void)
{
	pr_info("strres: VDDD=%08x CPU=%08x HBUS=%08x XBUS=%08x XTAL=%08x FRAC0=%08x FRAC1=%08x SEQ=%08x\n",
		s_vddd, s_cpu, s_hbus, s_xbus, s_xtal, s_frac0, s_frac1, s_clkseq);
	pr_info("strres: PLL0=%08x PLL1=%08x PLL2=%08x SSP0=%08x SSP2=%08x LCDIF=%08x SAIF0=%08x\n",
		s_pll[0][0], s_pll[1][0], s_pll[2][0], s_div[0], s_div[2], s_div[9], s_div[7]);
	pr_info("strres: ICOLL ctrl=%08x vbase=%08x TIMROT rot=%08x tim0=%08x tim1=%08x fix1=%08x run1=%08x\n",
		s_ictrl, s_vbase, s_rot, s_tim[0], s_tim[1], s_fix[1], s_run1);
	pr_info("strres: PINCTRL ctrl=%08x irqen=%08x %08x %08x %08x %08x\n",
		s_pctrl, s_irqen[0], s_irqen[1], s_irqen[2], s_irqen[3], s_irqen[4]);
}

/* ブロックを reset default から使える状態にする(SFTRST → CLKGATE を落とす)。電源断の後は default なので、この 2 段だけでよい */
static int block_unreset(void __iomem *base)
{
	int r = 0;

	writel(BIT(31), base + 0x8);
	r |= spin_until_clear(base, BIT(31));
	writel(BIT(30), base + 0x8);
	r |= spin_until_clear(base, BIT(30));
	return r;
}

static int ssp_restore_one(void __iomem *base, const u32 *v)
{
	int r = block_unreset(base);

	writel(v[2], base + 0x070);				/* TIMING */
	writel(v[3] & 0x55557FFF, base + 0x080);		/* CTRL1: bit15 以上の奇数ビットは IRQ 状態なので 0。bit14 以下(MODE・WORD_LENGTH・POLARITY・DMA_ENABLE など)は設定 */
	writel(v[1], base + 0x040);				/* BLOCK_SIZE */
	writel(v[4], base + 0x0E0);				/* DDR_CTRL */
	writel(v[5], base + 0x0F0);				/* DLL_CTRL */
	writel(v[0] & ~(BIT(31) | BIT(30) | BIT(29)), base + 0x000);	/* CTRL0: RUN は立てない */
	return r;
}

/* SD(SSP1)・eMMC(SSP0)のコントローラーと APBH DMA の制御レジスターを戻す。カード自体の再初期化は mmc core(PM の経路)がする */
int strsoc_restore_ssp(void)
{
	int r = 0;

	r |= block_unreset(apbh);
	writel(s_apbh[0] & ~(BIT(31) | BIT(30)), apbh + 0x00);	/* CTRL0: burst 設定など */
	writel(s_apbh[1] & 0xFFFF0000, apbh + 0x10);		/* CTRL1: 上 16 ビットが IRQ 許可。下は状態なので書かない */
	writel(s_apbh[2] & 0xFFFF0000, apbh + 0x20);		/* CTRL2: 同上 */
	writel(s_apbh[3], apbh + 0x30);				/* CHANNEL_CTRL */
	writel(s_apbh[4], apbh + 0x40);				/* DEVSEL */
	writel(s_apbh[5], apbh + 0x50);				/* BURST_SIZE */

	r |= ssp_restore_one(ssp1, s_ssp);
	r |= ssp_restore_one(ssp0, s_ssp0);
	return r;
}

void strsoc_print_ssp(const char *tag)
{
	/* APBH チャネル 1(SSP1): 0x100 CURCMDAR, 0x110 NXTCMDAR, 0x120 CMD, 0x130 BAR, 0x140 SEMA, 0x150 DEBUG1, 0x160 DEBUG2(各 +0x70×n) */
	u32 ch = 0x70;

	pr_emerg("strres: %s SSP0 ctrl0=%08x ctrl1=%08x timing=%08x status=%08x | APBH ch0 sema=%08x dbg1=%08x\n",
		 tag, readl(ssp0), readl(ssp0 + 0x80), readl(ssp0 + 0x70), readl(ssp0 + 0x100), readl(apbh + 0x140), readl(apbh + 0x150));

	pr_emerg("strres: %s SSP1 ctrl0=%08x cmd0=%08x cmd1=%08x ctrl1=%08x timing=%08x status=%08x debug=%08x\n",
		 tag, readl(ssp1), readl(ssp1 + 0x10), readl(ssp1 + 0x20), readl(ssp1 + 0x80), readl(ssp1 + 0x70),
		 readl(ssp1 + 0x100), readl(ssp1 + 0x120));
	pr_emerg("strres: %s APBH ctrl0=%08x ctrl1=%08x ctrl2=%08x chctl=%08x | ch1 cur=%08x nxt=%08x cmd=%08x bar=%08x sema=%08x dbg1=%08x dbg2=%08x\n",
		 tag, readl(apbh), readl(apbh + 0x10), readl(apbh + 0x20), readl(apbh + 0x30),
		 readl(apbh + 0x100 + ch), readl(apbh + 0x110 + ch), readl(apbh + 0x120 + ch), readl(apbh + 0x130 + ch),
		 readl(apbh + 0x140 + ch), readl(apbh + 0x150 + ch), readl(apbh + 0x160 + ch));
	/* ICOLL: STAT(0x70)、RAW2(0xC0: irq 64-95)、RAW3(0xD0: 96-127)、INTERRUPT83(0x120+83*0x10)、INTERRUPT97 */
	pr_emerg("strres: %s CLK ssp1=%08x seq=%08x | ICOLL stat=%08x raw2=%08x raw3=%08x int83=%08x int97=%08x\n",
		 tag, readl(clkctrl + 0xA0), readl(clkctrl + 0x1D0), readl(icoll + 0x70), readl(icoll + 0xC0), readl(icoll + 0xD0),
		 readl(icoll + 0x120 + 83 * 0x10), readl(icoll + 0x120 + 97 * 0x10));
}

/* LRADC を戻す。CTRL1 の下 16 ビットは IRQ 状態、CTRL0 の下 8 ビットは SCHEDULE(書くと変換が始まる)なので書かない。CHn は VALUE(下 18 ビット)を除く設定ビットだけ */
int strsoc_restore_lradc(void)
{
	int i, r = block_unreset(lradc);

	writel(s_lradc_ctrl[2], lradc + 0x20);				/* CTRL2 */
	writel(s_lradc_ctrl[3], lradc + 0x30);				/* CTRL3 */
	writel(s_lradc_ctrl4, lradc + 0x140);				/* CTRL4: チャネルの割り付け */
	for (i = 0; i < 8; i++)
		writel(s_lradc_ch[i] & ~0x3FFFF, lradc + 0x50 + i * 0x10);
	for (i = 0; i < 4; i++)
		writel(s_lradc_delay[i], lradc + 0xD0 + i * 0x10);	/* KICK が立っていれば周期変換が再開する */
	writel(s_lradc_ctrl[1] & 0xFFFF0000, lradc + 0x10);		/* CTRL1: IRQ 許可 */
	writel(s_lradc_ctrl[0] & ~(BIT(31) | BIT(30) | 0xFF), lradc + 0x00);	/* CTRL0: タッチ検出の有効化など */
	return r;
}

void strsoc_print_lradc(const char *tag)
{
	pr_emerg("strres: %s LRADC ctrl0=%08x ctrl1=%08x ctrl2=%08x ctrl3=%08x ctrl4=%08x status=%08x delay0=%08x delay1=%08x delay2=%08x delay3=%08x ch6=%08x ch7=%08x\n",
		 tag, readl(lradc), readl(lradc + 0x10), readl(lradc + 0x20), readl(lradc + 0x30), readl(lradc + 0x140), readl(lradc + 0x40),
		 readl(lradc + 0xD0), readl(lradc + 0xE0), readl(lradc + 0xF0), readl(lradc + 0x100), readl(lradc + 0xB0), readl(lradc + 0xC0));
}

/* SAIF0/1 の CTRL を戻す(MCLK の出力は RUN が立っている間だけ出るので、保存値の RUN もそのまま戻す)。
 * mxs-saif には PM が無く、MCLK の設定(mxs_saif_get_mclk)は起動時にしか書かれない */
int strsoc_restore_saif(void)
{
	int r = 0;
	void __iomem *b[2] = { saif0, saif1 };
	int i;

	for (i = 0; i < 2; i++) {
		if (s_saif_ctrl[i] & (BIT(31) | BIT(30)))
			continue;	/* 電源断前からリセット状態(使っていない)ならそのまま */
		r |= block_unreset(b[i]);
		writel(s_saif_ctrl[i] & ~(BIT(31) | BIT(30)), b[i]);
	}
	return r;
}

void strsoc_print_saif(const char *tag)
{
	pr_emerg("strres: %s SAIF0 ctrl=%08x stat=%08x SAIF1 ctrl=%08x (saved %08x %08x)\n", tag,
		 readl(saif0), readl(saif0 + 0x10), readl(saif1), s_saif_ctrl[0], s_saif_ctrl[1]);
}
