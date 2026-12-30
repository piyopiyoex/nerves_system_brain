/* SPDX-FileCopyrightText: 2026 nerves_system_brain contributors
 * SPDX-License-Identifier: Apache-2.0
 *
 * vplay: MJPEG(JPEG を連結した 1 ファイル)を /dev/fb0 に再生する(動画再生 提案書 docs/20261123_動画再生_提案書.md)。
   usage: vplay <file.mjpeg> <file.idx> <fps> [noscale]
     idx = 各コマの先頭位置(uint32 LE)をコマ数 + 1 個(最後はファイルの長さ)。母艦の変換スクリプトで作る。
   開始からの経過時間でコマ番号を決め、遅れたコマは飛ばす(音とずらさない)。2 倍が画面に収まる(左右 1 画素までのはみ出しは切る)なら 2 倍に拡大して中央、
   noscale なら原寸で中央。標準入力が閉じたら止まる(Kiosk の Port から止められる)。最後に統計を 1 行出す。
   JPEG のデコードは LovyanGFX 同梱の tjpgd(lgfx_tjpgd.c)。 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <math.h>
#include <limits.h>
#include <fcntl.h>
#include <poll.h>
#include <unistd.h>
#include <time.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include "lgfx_tjpgd.h"

#ifndef FB_PATH
#define FB_PATH "/dev/fb0"
#endif
#define FB_W 854
#define FB_H 480

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }

typedef struct { const uint8_t *p; uint32_t n, pos; uint16_t *out; int w; } Src;

static uint32_t infn(void *dev, uint8_t *buf, uint32_t len) {
    Src *s = dev; uint32_t r = s->n - s->pos; if (len < r) r = len;
    if (buf) memcpy(buf, s->p + s->pos, r);
    s->pos += r; return r;
}

/* tjpgd は RGB888 で出す → RGB565 に詰める */
static uint32_t outfn(void *dev, void *bm, JRECT *rc) {
    Src *s = dev; uint8_t *c = bm;
    for (uint32_t y = rc->top; y <= rc->bottom; y++) {
        uint16_t *o = s->out + y * s->w + rc->left;
        for (uint32_t x = rc->left; x <= rc->right; x++) { *o++ = ((c[0] & 0xF8) << 8) | ((c[1] & 0xFC) << 3) | (c[2] >> 3); c += 3; }
    }
    return 1;
}

static int stdin_closed(void) {
    struct pollfd p = { .fd = 0, .events = POLLIN };
    if (poll(&p, 1, 0) > 0) { char b[64]; if ((p.revents & (POLLHUP | POLLERR)) || read(0, b, sizeof b) <= 0) return 1; }
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 4) { fprintf(stderr, "usage: vplay file.mjpeg file.idx fps [noscale]\n"); return 2; }
    char *fps_end = NULL;
    double fps = strtod(argv[3], &fps_end); int noscale = argc > 4 && !strcmp(argv[4], "noscale");
    if (fps_end == argv[3] || *fps_end || fps != fps || fps < 1 || fps > 30) {
        fprintf(stderr, "fps must be between 1 and 30\n"); return 2;
    }
    int vf = open(argv[1], O_RDONLY); FILE *ix = fopen(argv[2], "rb");
    if (vf < 0 || !ix) { perror("open"); return 1; }
    struct stat st, video_st;
    if (fstat(fileno(ix), &st) || fstat(vf, &video_st)) { perror("fstat"); return 1; }
    size_t offset_count = (size_t)st.st_size / 4;
    if (st.st_size < 8 || st.st_size % 4 || offset_count - 1 > INT_MAX) {
        fprintf(stderr, "invalid idx size\n"); return 2;
    }
    int n = (int)(offset_count - 1); uint32_t *off = malloc((size_t)st.st_size);
    if (!off) { perror("malloc offsets"); return 1; }
    if (fread(off, 4, offset_count, ix) != offset_count) { fprintf(stderr, "idx read\n"); return 1; }
    fclose(ix);
    for (int i = 0; i < n; i++) {
        if (off[i] >= off[i + 1] || off[i + 1] > (uint64_t)video_st.st_size) {
            fprintf(stderr, "invalid idx frame range\n"); return 2;
        }
    }
    int fd = open(FB_PATH, O_RDWR); if (fd < 0) { perror("fb0"); return 1; }
    uint16_t *fb = mmap(0, FB_W * FB_H * 2, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (fb == MAP_FAILED) { perror("mmap fb0"); return 1; }
    memset(fb, 0, FB_W * FB_H * 2);
    /* TJpgDec は作業領域を int32_t 単位でも読む。ARM926 では非整列アクセスで画像が崩れる。 */
    _Alignas(int32_t) static uint8_t work[4096 * 4];
    uint8_t *jbuf = malloc(256 * 1024); uint16_t *out = malloc(FB_W * FB_H * 2);
    if (!jbuf || !out) { perror("malloc frame"); return 1; }
    int shown = 0, dropped = 0, last = -1; double dec_sum = 0, t0 = now();
    for (;;) {
        if (stdin_closed()) break;
        int i = (int)((now() - t0) * fps);
        if (i >= n) break;
        if (i == last) { usleep((useconds_t)(((last + 1) / fps - (now() - t0)) * 1e6) + 500); continue; }
        if (last >= 0) dropped += i - last - 1;
        last = i;
        uint32_t len = off[i + 1] - off[i]; if (len > 256 * 1024) continue;
        if (pread(vf, jbuf, len, off[i]) != (ssize_t)len) break;
        double d0 = now();
        lgfxJdec jd; Src s = { jbuf, len, 0, out, 0 };
        if (lgfx_jd_prepare(&jd, infn, work, sizeof work, &s) != JDR_OK) continue;
        if (!jd.width || !jd.height || jd.width > FB_W || jd.height > FB_H) continue;
        s.w = jd.width;
        if (lgfx_jd_decomp(&jd, outfn, 0) != JDR_OK) continue;
        if (noscale || 2 * jd.width > FB_W + 2 || 2 * jd.height > FB_H) {
            int w = jd.width < FB_W ? jd.width : FB_W, h = jd.height < FB_H ? jd.height : FB_H;
            int ox = (FB_W - w) / 2, oy = (FB_H - h) / 2;
            for (int y = 0; y < h; y++) memcpy(fb + (y + oy) * FB_W + ox, out + y * jd.width, w * 2);
        } else {
            /* 2 倍が画面幅をわずかに超える(428 → 856)ときは左右を切り落とす */
            int ow = 2 * jd.width < FB_W ? 2 * jd.width : FB_W, crop = (2 * jd.width - ow) / 2;
            int ox = (FB_W - ow) / 2, oy = (FB_H - 2 * jd.height) / 2;
            for (int y = 0; y < 2 * jd.height; y++) {
                uint16_t *sr = out + (y / 2) * jd.width, *d = fb + (y + oy) * FB_W + ox;
                for (int x = 0; x < ow; x++) d[x] = sr[(x + crop) / 2];
            }
        }
        dec_sum += now() - d0; shown++;
    }
    double t = now() - t0;
    printf("vplay frames=%d shown=%d dropped=%d sec=%.1f shown_fps=%.1f avg_frame_ms=%.1f\n",
           n, shown, dropped, t, shown / t, shown ? dec_sum * 1000 / shown : 0);
    return shown ? 0 : 1;
}
