// SPDX-License-Identifier: GPL-2.0-only
/*
 * STR から Linux カーネルの続きへ戻る試験。
 * stage=1: 戻ったら印を書いてリセット(周辺回路は戻さない)。
 * stage=2: さらに SoC の基本部分(VDDD・CLKCTRL・PINCTRL・ICOLL・TIMROT)を戻し、割り込みとタイマーが
 *          動くこと(RTC で 4 秒の間に jiffies が進むこと)を確かめてから印を書いてリセット。
 */
#include <linux/module.h>
#include <linux/gfp.h>
#include <linux/mm.h>
#include <linux/io.h>
#include <linux/delay.h>
#include <asm/cacheflush.h>
#include <asm/irqflags.h>
#include <linux/jiffies.h>
#include <linux/preempt.h>
#include <linux/suspend.h>
#include <linux/console.h>
#include <linux/of.h>
#include <linux/of_platform.h>
#include <linux/platform_device.h>
#include <linux/notifier.h>
#include <drm/drm_modeset_helper.h>
#include <drm/drm_device.h>
#include "strres_soc.h"

static int dry_run = 1;
module_param(dry_run, int, 0);
static int stage = 2;
module_param(stage, int, 0);

extern char strres_blob_start[], strres_blob_end[];
extern u32 strres_tramp_off;

#define REC_SIZE 0x184
#define LO 0x41000000UL
#define HI 0x48000000UL
#define NCHUNK 16	/* 16 x 128KB = 2MB */
#define CHUNK_ORDER 5

static void __iomem *rtc, *clk;

static void rtc_wait_spin(void)
{
	int i;
	for (i = 0; i < 10000000 && (readl(rtc + 0x10) & 0xFF00); i++)
		cpu_relax();
}

static void rtc_put(u32 off, u32 v)
{
	rtc_wait_spin();
	writel(v, rtc + off);
	rtc_wait_spin();
}

static struct page *alloc_in_range(unsigned int order)
{
	static struct page *rej[512];
	struct page *p, *ok = NULL;
	int n = 0, i;

	while (n < 512) {
		phys_addr_t pa;
		p = alloc_pages(GFP_KERNEL, order);
		if (!p)
			break;
		pa = page_to_phys(p);
		if (pa >= LO && pa + (PAGE_SIZE << order) <= HI) {
			ok = p;
			break;
		}
		rej[n++] = p;
	}
	for (i = 0; i < n; i++)
		__free_pages(rej[i], order);
	return ok;
}

/*
 * 段階 2: SoC の基本部分を戻す。PERSISTENT5 に進み具合 0x57A2C001〜C006、
 * 最後に 0x57A2D000 | (jiffies の進み(4 秒で約 400)を 0xFFF まで)。PERSISTENT2 = 異常のビット << 24 | jiffies の進み。
 */
/*
 * plog=1: POWER のレジスタを読んで pstore へ書くだけ(書き込みはしない)。
 * T0 = 電源を落とす前、T0b = 割り込みを止めた後で落とす直前、T1 = 復帰直後(戻す前)、
 * T2 = 4 秒の確認の間 0.1 秒ごと(主な 10 個)、T3 = 確認の終わり。
 */
/* alarm=N: 電源を落とす前に RTC のアラームを N 秒後に設定し、電源ボタンの代わりにアラームで起こす */
static int alarm;
module_param(alarm, int, 0);
static u32 p0_resume;
/* wdog=N: 復帰した直後に RTC ウォッチドッグを N 秒で有効にする(止まっても自動でチップがリセットされる) */
static int wdog;
module_param(wdog, int, 0);
/* ssp=1: SD のコントローラー(SSP1)と APBH DMA のレジスターも戻す(段階 3 の最初の 1 歩。カードの再初期化はまだ) */
static int ssp;
module_param(ssp, int, 0);
/* lradc=1: LRADC(タッチ・電池測定)のレジスターも戻す */
static int lradc;
module_param(lradc, int, 0);
/* saif=1: SAIF0/1(音声 I2S、コーデックへの MCLK)の CTRL も戻す */
static int saif;
module_param(saif, int, 0);
/* pmops=1: 電源断の処理を実行せず、カーネルの suspend の enter に登録して戻る。`echo mem > /sys/power/state` で
 * ユーザー空間の凍結 → 全ドライバーの suspend → enter(STR) → 全ドライバーの resume(mmc がカードを再初期化)が走る */
static int pmops;
module_param(pmops, int, 0);
static u8 *g_code;
static u32 g_cp_pa;
/* drm=1: 画面(brain.c、PM ops が無い)を PM 通知で止めて戻す。resume で brain_enable(LCDIF とパネルの初期化)と全面の再描画が走る */
static int drm;
module_param(drm, int, 0);
static struct drm_device *brain_drm;

static int str_pm_notify(struct notifier_block *nb, unsigned long action, void *data)
{
	int r;

	if (!brain_drm)
		return NOTIFY_DONE;
	switch (action) {
	case PM_SUSPEND_PREPARE:
		r = drm_mode_config_helper_suspend(brain_drm);
		pr_emerg("strres: drm suspend r=%d\n", r);
		break;
	case PM_POST_SUSPEND:
		r = drm_mode_config_helper_resume(brain_drm);
		pr_emerg("strres: drm resume r=%d\n", r);
		break;
	}
	return NOTIFY_DONE;
}
static struct notifier_block str_pm_nb = { .notifier_call = str_pm_notify };

static void str_find_brain_drm(void)
{
	struct device_node *np = of_find_compatible_node(NULL, NULL, "sharp,brainlcd");
	struct platform_device *pdev;

	if (!np) {
		pr_emerg("strres: brainlcd node not found\n");
		return;
	}
	pdev = of_find_device_by_node(np);
	of_node_put(np);
	if (!pdev) {
		pr_emerg("strres: brainlcd device not found\n");
		return;
	}
	brain_drm = platform_get_drvdata(pdev);
	pr_emerg("strres: brainlcd %s drm=%px\n", dev_name(&pdev->dev), brain_drm);
}
#define P0_ALARM_WAKE_EN BIT(1)
#define P0_ALARM_EN BIT(2)
#define P0_ALARM_WAKE BIT(7)

static int plog;
module_param(plog, int, 0);
static void __iomem *pwr;
#define NPWR 24				/* 0x000〜0x170 */
static u32 pv_t0b[NPWR], pv_t1[NPWR];
static const u8 pmain[] = { 0x00, 0x10, 0x40, 0x50, 0x60, 0x80, 0xA0, 0xB0, 0xC0, 0xE0 };
static char pbuf[NPWR * 9 + 64];

static void pwr_read(u32 *v)
{
	int i;
	for (i = 0; i < NPWR; i++)
		v[i] = readl(pwr + i * 0x10);
}

static void pwr_dump(const char *tag, u32 ms, const u32 *v)
{
	int i, n = 0;
	for (i = 0; i < NPWR; i++)
		n += scnprintf(pbuf + n, sizeof(pbuf) - n, " %08x", v[i]);
	pr_emerg("strres: P %s ms=%u%s\n", tag, ms, pbuf);
}

static void stage2_restore_regs(void)
{
	rtc_put(0xB0, 0x57A2C001);
	strsoc_restore_power_up();
	rtc_put(0xB0, 0x57A2C002);
	strsoc_restore_clk();
	strsoc_restore_power_down();
	rtc_put(0xB0, 0x57A2C003);
	strsoc_restore_pinctrl();
	if (ssp && strsoc_restore_ssp())
		strsoc_diag |= BIT(6);
	if (lradc && strsoc_restore_lradc())
		strsoc_diag |= BIT(7);
	if (saif && strsoc_restore_saif())
		strsoc_diag |= BIT(8);
	rtc_put(0xB0, 0x57A2C004);
	if (strsoc_restore_icoll())
		strsoc_diag |= BIT(4);
	rtc_put(0xB0, 0x57A2C005);
	if (strsoc_restore_timrot())
		strsoc_diag |= BIT(5);
	rtc_put(0xB0, 0x57A2C006);
}

static void stage2_after_resume(void)
{
	unsigned long j0, dj;
	u32 t0, ms0 = 0, next = 0, n = 0;

	if (plog) {
		ms0 = readl(rtc + 0x20);	/* HW_RTC_MILLISECONDS */
		pwr_read(pv_t1);
	}
	stage2_restore_regs();

	/* 割り込みを入れて、RTC で 4 秒数える間に jiffies が進むか(ほかのタスクへは切り替えない) */
	preempt_disable();
	j0 = jiffies;
	t0 = readl(rtc + 0x30);
	local_fiq_enable();
	local_irq_enable();
	if (plog) {
		pwr_dump("T0b", 0, pv_t0b);
		pwr_dump("T1", 0, pv_t1);
	}
	while (readl(rtc + 0x30) - t0 < 4) {
		if (plog) {
			u32 ms = readl(rtc + 0x20) - ms0;

			if (ms >= next) {
				int i, k = 0;

				rtc_put(0xB0, 0x57A2A000 | (++n & 0xFF));
				for (i = 0; i < ARRAY_SIZE(pmain); i++)
					k += scnprintf(pbuf + k, sizeof(pbuf) - k, " %02x=%08x",
						       pmain[i], readl(pwr + pmain[i]));
				pr_emerg("strres: P T2 ms=%u%s\n", ms, pbuf);
				next = ms + 100;
			}
		}
		cpu_relax();
	}
	if (plog) {
		u32 v[NPWR];

		pwr_read(v);
		pwr_dump("T3", readl(rtc + 0x20) - ms0, v);
	}
	local_irq_disable();
	local_fiq_disable();
	dj = jiffies - j0;
	/* この後すぐリセットするので preempt は戻さない */

	rtc_put(0x80, (strsoc_diag << 24) | (dj & 0xFFFFFF));
	rtc_put(0xB0, 0x57A2D000 | min_t(unsigned long, dj, 0xFFF));

	/* 復帰後の printk が pstore に残るか(前後の印で、printk の中で止まったか分かる) */
	rtc_put(0xB0, 0x57A2E001);
	pr_emerg("strres: resumed diag=%02x dj=%lu\n", strsoc_diag, dj);
	rtc_put(0xB0, 0x57A2E002);
}

/* 段階 3b: 読み込みを終えた後もカーネルが動くかを 5 秒ごとに記録する(タイマー = 割り込み、workqueue = スケジューラー) */
#include <linux/timer.h>
#include <linux/workqueue.h>
#include <linux/sched.h>
#include <linux/sched/debug.h>
#include <linux/sched/task.h>
static struct timer_list hb_timer;
static struct delayed_work hb_work;
static u32 hb_tn, hb_wn;
static struct task_struct *ld_task;	/* 読み込みを呼んだタスク(ldmod)。戻れているか、どこで待っているかを見る */

static void hb_timer_fn(struct timer_list *t)
{
	hb_tn++;
	rtc_put(0xB0, 0x57A2F500 | (hb_tn & 0xFF));
	pr_emerg("strres: 3b hb-timer %u j=%lu rtc=%u\n", hb_tn, jiffies, readl(rtc + 0x30));
	if (hb_tn < 60)
		mod_timer(&hb_timer, jiffies + 5 * HZ);
}

static void hb_work_fn(struct work_struct *w)
{
	hb_wn++;
	pr_emerg("strres: 3b hb-work %u j=%lu\n", hb_wn, jiffies);
	if (ld_task) {
		pr_emerg("strres: 3b ldmod pid=%d comm=%s state=%#x exit=%#x nvcsw=%lu nivcsw=%lu\n",
			 ld_task->pid, ld_task->comm, READ_ONCE(ld_task->__state), ld_task->exit_state,
			 ld_task->nvcsw, ld_task->nivcsw);
		if (hb_wn == 3 || hb_wn == 10)
			sched_show_task(ld_task);
	}
	if (hb_wn == 2 || hb_wn == 10)
		strsoc_print_ssp("T2");
	if (hb_wn == 3) {
		/* 全タスクの一覧。D 状態(I/O 待ち)のものは呼び出しの履歴も出す */
		struct task_struct *g, *t;
		int n = 0, nd = 0;

		rcu_read_lock();
		for_each_process_thread(g, t) {
			unsigned int st = READ_ONCE(t->__state);

			n++;
			if (st == TASK_RUNNING && t->nvcsw + t->nivcsw == 0)
				continue;
			pr_emerg("strres: T pid=%d tgid=%d %s st=%#x ex=%#x vc=%lu ivc=%lu\n",
				 t->pid, t->tgid, t->comm, st, t->exit_state, t->nvcsw, t->nivcsw);
			if ((st & TASK_UNINTERRUPTIBLE) && !(st & TASK_NOLOAD) && nd++ < 12)	/* I 状態(待機中の kthread)は除く */
				sched_show_task(t);
		}
		rcu_read_unlock();
		pr_emerg("strres: T total=%d dstate=%d\n", n, nd);
	}
	if (hb_wn < 60)
		schedule_delayed_work(&hb_work, 5 * HZ);
}

/* suspend の enter(割り込みは止まっている)。印は PERSISTENT5 = 0x57A2B00x */
static int str_pm_enter(suspend_state_t state)
{
	int r;

	if (state != PM_SUSPEND_MEM)
		return -EINVAL;
	rtc_put(0x80, readl(rtc + 0x30));
	rtc_put(0xA0, 0);
	rtc_put(0xB0, 0x57A2B001);
	strsoc_print_ssp("PM T0");
	strsoc_print_lradc("PM T0");
	pr_emerg("strres: pm enter, going down\n");
	strsoc_save();
	flush_cache_all();
	r = ((int (*)(u32))g_code)(g_cp_pa);
	/* ここに来たら復帰。タイマーは止まっているので udelay は使わない */
	rtc_put(0xA0, readl(rtc + 0x30));
	rtc_put(0xB0, 0x57A2B002);
	stage2_restore_regs();
	rtc_put(0xB0, 0x57A2B003);
	if (wdog > 0) {
		rtc_put(0x50, wdog * 1000);
		rtc_put(0x04, BIT(4));
	}
	pr_emerg("strres: pm resumed r=%d diag=%02x\n", r, strsoc_diag);
	strsoc_print_ssp("PM T1");
	strsoc_print_lradc("PM T1");
	strsoc_print_saif("PM T1");
	rtc_put(0xB0, 0x57A2B004);
	return 0;
}

static const struct platform_suspend_ops str_pm_ops = {
	.enter = str_pm_enter,
	.valid = suspend_valid_only_mem,
};

static int __init strres_init(void)
{
	struct page *pt, *cp, *ch[NCHUNK] = { NULL };
	u32 *tbl, *rec, *prm, pt_pa, cp_pa, i, sctlr, c9a, c9b, c10, c15, blob_len;
	u8 *code;
	int ret = -ENOMEM;

	blob_len = strres_blob_end - strres_blob_start;
	if (blob_len > 0x800) {
		pr_err("strres: blob too large %u\n", blob_len);
		return -EINVAL;
	}
	pt = alloc_in_range(2);
	cp = alloc_in_range(0);
	for (i = 0; i < NCHUNK; i++)
		ch[i] = alloc_in_range(CHUNK_ORDER);
	if (!pt || !cp)
		goto out;
	for (i = 0; i < NCHUNK; i++)
		if (!ch[i])
			goto out;

	pt_pa = page_to_phys(pt);
	cp_pa = page_to_phys(cp);
	tbl = page_address(pt);
	code = page_address(cp);

	memset(tbl, 0, 0x4000);
	for (i = 0; i < 0x80; i++) {
		u32 d = ((0x400 + i) << 20) | 0xC12;
		tbl[0x400 + i] = d;
		tbl[0x800 + i] = d;
		tbl[0xA00 + i] = d;
		tbl[0xC00 + i] = d;	/* 線形写像の別名(Linux の表へ切り替える足場) */
	}

	memset(code, 0, PAGE_SIZE);
	memcpy(code, strres_blob_start, blob_len);

	asm volatile("mrc p15, 0, %0, c1, c0, 0" : "=r"(sctlr));
	asm volatile("mrc p15, 0, %0, c9, c1, 0" : "=r"(c9a));
	asm volatile("mrc p15, 0, %0, c9, c1, 1" : "=r"(c9b));
	asm volatile("mrc p15, 0, %0, c10, c0, 0" : "=r"(c10));
	asm volatile("mrc p15, 0, %0, c15, c1, 0" : "=r"(c15));

	rec = (u32 *)(code + 0x800);
	rec[0x00 / 4] = 0x180;
	rec[0x34 / 4] = cp_pa + 0x7F0;
	rec[0x38 / 4] = cp_pa + strres_tramp_off;
	rec[0x40 / 4] = 0xD3;
	rec[0x44 / 4] = 0xD3;
	rec[0x48 / 4] = (sctlr & ~0x1004u) | 1;
	rec[0x4C / 4] = pt_pa;
	rec[0x50 / 4] = 0xFFFFFFFF;
	rec[0x60 / 4] = c9a;
	rec[0x64 / 4] = c9b;
	rec[0x68 / 4] = c10;
	rec[0x6C / 4] = c15;
	rec[0x78 / 4] = 0xD3;
	rec[0x98 / 4] = 0xD3;
	rec[0xB8 / 4] = 0xD3;
	rec[0xCC / 4] = 0xD3;

	prm = (u32 *)(code + 0xC00);
	prm[0x10 / 4] = pt_pa;
	prm[0x14 / 4] = NCHUNK;
	for (i = 0; i < NCHUNK; i++)
		prm[0x18 / 4 + i] = page_to_phys(ch[i]);

	rtc = ioremap(0x80056000, 0x100);
	clk = ioremap(0x80040000, 0x200);
	pwr = ioremap(0x80044000, 0x200);
	if (!rtc || !clk || !pwr)
		goto out;
	if (stage >= 2 && strsoc_map())
		goto out;

	pr_info("strres: pt=%08x code=%08x tramp=%08x blob=%u chunk0=%08x chunk15=%08x\n",
		pt_pa, cp_pa, rec[0x38 / 4], blob_len, prm[0x18 / 4], prm[0x18 / 4 + 15]);

	if (stage >= 2) {
		strsoc_save();
		strsoc_print();
		pr_info("strres: stage=%d RTC CTRL=%08x WATCHDOG=%08x\n", stage,
			readl(rtc + 0x0), readl(rtc + 0x50));
	}

	if (dry_run) {
		ret = -EAGAIN;
		goto out;
	}
	if (pmops) {
		g_code = code;
		g_cp_pa = cp_pa;
		console_suspend_enabled = 0;	/* suspend 中の記録も pstore へ */
		suspend_set_ops(&str_pm_ops);
		if (drm) {
			str_find_brain_drm();
			if (brain_drm)
				register_pm_notifier(&str_pm_nb);
		}
		pr_emerg("strres: pm ops registered (stage=%d ssp=%d wdog=%d)\n", stage, ssp, wdog);
		return 0;	/* 確保したページ・写像は enter で使うので残す */
	}

	rtc_put(0x80, readl(rtc + 0x30));
	rtc_put(0xA0, 0);
	rtc_put(0xB0, 0x57A20FF0);
	if (plog) {
		u32 v[NPWR];

		pwr_read(v);
		pwr_dump("T0", 0, v);
	}
	if (alarm > 0) {
		rtc_put(0x68, P0_ALARM_WAKE);			/* PERSISTENT0 CLR: 前の起床の印を消す */
		rtc_put(0x40, readl(rtc + 0x30) + alarm);	/* HW_RTC_ALARM */
		rtc_put(0x64, P0_ALARM_EN | P0_ALARM_WAKE_EN);	/* PERSISTENT0 SET */
		pr_emerg("strres: alarm in %d s: sec=%u alarm=%u p0=%08x\n", alarm,
			 readl(rtc + 0x30), readl(rtc + 0x40), readl(rtc + 0x60));
	}
	if (stage >= 2)
		strsoc_print_ssp("T0");
	pr_emerg("strres: going down\n");
	mdelay(200);

	local_irq_disable();
	local_fiq_disable();
	if (stage >= 2)
		strsoc_save();			/* タイマーの残りは電源断の直前の値を使う */
	if (plog)
		pwr_read(pv_t0b);
	flush_cache_all();
	ret = ((int (*)(u32))code)(cp_pa);

	/* ここに来たら Linux のカーネルの続きへ戻れている。タイマーは止まっているので udelay は使わない */
	rtc_put(0xA0, readl(rtc + 0x30));	/* PERSISTENT4 = 戻った時刻 */
	rtc_put(0xB0, 0x57A2CAFE);		/* PERSISTENT5 = Linux へ戻った */
	if (alarm > 0) {
		p0_resume = readl(rtc + 0x60);		/* 何で起きたか(ALARM_WAKE = bit7) */
		rtc_put(0x68, P0_ALARM_EN | P0_ALARM_WAKE_EN | P0_ALARM_WAKE);
	}
	if (wdog > 0) {
		rtc_put(0x50, wdog * 1000);		/* HW_RTC_WATCHDOG(ミリ秒) */
		rtc_put(0x04, BIT(4));			/* HW_RTC_CTRL SET WATCHDOGEN */
	}
	if (stage >= 2)
		stage2_after_resume();
	if (stage == 3 || stage == 5) {
		/* 段階 3a(stage=5 は 3b: 最後にリセットせず Linux を続ける): ドライバーは何も戻さず、Linux を 30 秒続けて、1 秒ごとに記録する */
		u32 t0 = readl(rtc + 0x30);

		local_fiq_enable();
		rtc_put(0xB0, 0x57A2F0A1);
		pr_emerg("strres: 3a fiq on\n");
		if (alarm > 0)
			pr_emerg("strres: resume p0=%08x (alarm_wake=%u)\n", p0_resume, !!(p0_resume & P0_ALARM_WAKE));
		if (wdog > 0)
			pr_emerg("strres: wdog %d s armed: ctrl=%08x wd=%u\n", wdog, readl(rtc + 0x0), readl(rtc + 0x50));
		preempt_enable();
		rtc_put(0xB0, 0x57A2F0A2);
		pr_emerg("strres: 3a preempt on\n");
		local_irq_enable();
		rtc_put(0xB0, 0x57A2F0A3);
		pr_emerg("strres: 3a irq on\n");
		strsoc_print_ssp(ssp ? "T1 restored" : "T1 raw");
		for (i = 1; i <= 30; i++) {
			rtc_put(0xB0, 0x57A2F0B0 | i);
			pr_emerg("strres: 3a msleep %u\n", i);
			msleep(1000);
			rtc_put(0xB0, 0x57A2F000 | i);
			pr_emerg("strres: alive %u rtc=%u\n", i, readl(rtc + 0x30) - t0);
		}
		rtc_put(0xB0, 0x57A2F0FF);
		if (stage == 5) {
			pr_emerg("strres: 3b alive done, continue linux\n");
			ld_task = get_task_struct(current);
			pr_emerg("strres: 3b current pid=%d comm=%s preempt=%#x irqs=%d\n",
				 current->pid, current->comm, preempt_count(), irqs_disabled());
			timer_setup(&hb_timer, hb_timer_fn, 0);
			mod_timer(&hb_timer, jiffies + 5 * HZ);
			INIT_DELAYED_WORK(&hb_work, hb_work_fn);
			schedule_delayed_work(&hb_work, 5 * HZ + HZ / 2);
			return 0;	/* 確保したページと写像はそのまま残す(この後は再起動する前提) */
		}
		pr_emerg("strres: alive done, reset\n");
		mdelay(200);
	}
	if (stage == 4) {
		/* 段階 4: 何も有効にせず(割り込みは止めたまま)、RTC の秒で 30 秒待つ。1 秒ごとに印 */
		u32 t0 = readl(rtc + 0x30), s = 0, now;

		while (s < 30) {
			now = readl(rtc + 0x30) - t0;
			if (now != s) {
				s = now;
				rtc_put(0xB0, 0x57A2F100 | (s & 0xFF));
			}
			cpu_relax();
		}
		rtc_put(0xB0, 0x57A2F1FF);
	}
	writel(2, clk + 0x1E4);			/* チップをリセット */
	for (;;)
		cpu_relax();

out:
	if (rtc) iounmap(rtc);
	if (clk) iounmap(clk);
	if (pwr) iounmap(pwr);
	strsoc_unmap();
	if (pt) __free_pages(pt, 2);
	if (cp) __free_pages(cp, 0);
	for (i = 0; i < NCHUNK; i++)
		if (ch[i])
			__free_pages(ch[i], CHUNK_ORDER);
	return ret;
}

module_init(strres_init);
MODULE_LICENSE("GPL");
