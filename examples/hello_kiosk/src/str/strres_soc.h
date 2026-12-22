/* SPDX-License-Identifier: GPL-2.0-only */
#ifndef STRRES_SOC_H
#define STRRES_SOC_H
#include <linux/types.h>

extern u32 strsoc_diag;
int strsoc_map(void);
void strsoc_unmap(void);
void strsoc_save(void);
void strsoc_print(void);
void strsoc_restore_power_up(void);
void strsoc_restore_clk(void);
void strsoc_restore_power_down(void);
void strsoc_restore_pinctrl(void);
int strsoc_restore_icoll(void);
int strsoc_restore_timrot(void);
int strsoc_restore_ssp(void);
void strsoc_print_ssp(const char *tag);
int strsoc_restore_lradc(void);
void strsoc_print_lradc(const char *tag);
int strsoc_restore_saif(void);
void strsoc_print_saif(const char *tag);
u32 strsoc_timer1(void);
#endif
