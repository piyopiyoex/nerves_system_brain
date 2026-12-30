/* SPDX-FileCopyrightText: 2026 nerves_system_brain contributors
 * SPDX-License-Identifier: Apache-2.0
 *
 * pxplay: ffmpeg がデコードした YUV420(planar)を標準入力から 1 コマずつ読み、i.MX28 の PXP(Pixel Pipeline)で
   RGB565 への色変換と拡大を行い、表示中の画面バッファーに直接書かせる(提案書 docs/20261201_MPEG-4動画再生_提案書.md)。
   CPU の色変換(yplay)は 480×320 で 1 コマ約 28 ms かかり、ffmpeg と合わせて毎秒 15 コマに届かなかったため。

   usage: ffmpeg -i in.mp4 -an -f rawvideo -pix_fmt yuv420p - | pxplay <幅> <高さ> <fps> [倍率%(既定: 画面に収まる最大)]
          pxplay <file.mp4> <幅> <高さ> <fps> [ffmpeg のパス(既定 /root/ffmpeg)] [noaudio] [start=秒]
            … start=秒 は途中から再生(スタンバイからの復帰で使う。映像・音の ffmpeg に -ss を渡す)
            … ffmpeg を自分で起動してデコードさせる(Kiosk の Port から使う形)。標準入力が閉じたら ffmpeg を止めて終わる。
              MP4 に音のトラックがあれば(noaudio でなければ)、名前付きパイプ AUDIO_FIFO を作って 2 つ目の ffmpeg に
              WAV(44.1 kHz・ステレオ)を流させ、標準出力に "audio <パス>" の 1 行を出す。Kiosk はそれを Audio で鳴らす

   しくみ:
   - 入力用の物理的に連続したメモリーは DRM の dumb バッファー(/dev/dri/card0、GEM DMA なので連続)で確保し、
     物理アドレスは debugfs の dri/0/framebuffer で引く。
   - 出力先は、表示中の fbdev(Kiosk)のバッファー(debugfs で "allocated by = [fbcon]" の dma_addr)。PXP の出力は
     行の幅 = OUTSIZE の幅なので、画面全体(854×480)を出力にし、映像の外は S0BACKGROUND(黒)で塗られる。
   - この機体の LCD はコマンド方式(パネル側に画面のメモリー)で、LCDIF は頼まれたときに 1 枚ずつ送る。送りは
     Kiosk と同じ fbdev の経路で起こす: /dev/fb0 の最終行に 2 バイト書くと、fbdev がその 1 行を控え(シャドウ)から
     写したうえで全画面の転送を始める(最終行だけは控えの黒になる)。
   - **SETCRTC・DIRTYFB・DRM マスターとしての操作は使わない。** 2026-12-01 に SETCRTC 方式で試したところ、パネル
     (ILI9805)の状態が崩れ(ネガ表示・鏡像・砂嵐)、brain-dcs で初期化の命令列・36 21・20 を送り直して戻した。
   - PXP のレジスターは /dev/mem で直接触る(Linux 6.1 に i.MX28 の PXP ドライバーは無い)。割り込みは使わず、
     STAT の IRQ ビットを見て完了を待つ。
   - レジスターの値は i.MX28 BSP(2.6.35)の regs-pxp.h / mxs_pxp.c による。位置・大きさは 8 画素単位。 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <math.h>
#include <fcntl.h>
#include <errno.h>
#include <unistd.h>
#include <time.h>
#include <sys/mman.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/wait.h>
#include <poll.h>
#include <signal.h>
#include <sys/stat.h>
#include <drm/drm.h>
#include <drm/drm_mode.h>

#define FB_W 854
#define FB_H 480

#define PXP_PHYS 0x8002A000

#define PXP_CTRL 0x000
#define PXP_CTRL_SET 0x004
#define PXP_CTRL_CLR 0x008
#define PXP_STAT 0x010
#define PXP_STAT_CLR 0x018
#define PXP_OUTBUF 0x020
#define PXP_OUTBUF2 0x030
#define PXP_OUTSIZE 0x040
#define PXP_S0BUF 0x050
#define PXP_S0UBUF 0x060
#define PXP_S0VBUF 0x070
#define PXP_S0PARAM 0x080
#define PXP_S0BACKGROUND 0x090
#define PXP_S0CROP 0x0a0
#define PXP_S0SCALE 0x0b0
#define PXP_S0OFFSET 0x0c0
#define PXP_CSCCOEFF0 0x0d0
#define PXP_CSCCOEFF1 0x0e0
#define PXP_CSCCOEFF2 0x0f0
#define PXP_NEXT 0x100
#define PXP_S0COLORKEYLOW 0x180
#define PXP_S0COLORKEYHIGH 0x190
#define PXP_OL0PARAM 0x220      /* OLnPARAM = 0x220 + n * 0x40 */

#define CTRL_SFTRST 0x80000000u
#define CTRL_CLKGATE 0x40000000u
#define CTRL_CROP 0x00080000u
#define CTRL_SCALE 0x00040000u
#define CTRL_ENABLE 0x00000001u
#define S0_FORMAT_YUV420 0x9
#define OUT_FORMAT_RGB565 0x4
#define STAT_IRQ 0x1u
#define STAT_AXI_ERR 0x6u

static volatile uint32_t *pxp;
#define R(o) pxp[(o) / 4]

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }

static int read_full(int fd, uint8_t *p, size_t n) {
    while (n) { ssize_t r = read(fd, p, n); if (r <= 0) return 0; p += r; n -= r; }
    return 1;
}

/* Port(標準入力)が閉じられたか(vplay と同じ) */
static int stdin_closed(void) {
    struct pollfd p = { .fd = 0, .events = POLLIN };
    if (poll(&p, 1, 0) > 0) { char b[64]; if ((p.revents & (POLLHUP | POLLERR)) || read(0, b, sizeof b) <= 0) return 1; }
    return 0;
}

static char AUDIO_FIFO[64];

/* MP4 に音のトラックがあるか(hdlr の "soun" を先頭と末尾の 2 MB から探す。moov は faststart なら先頭、無ければ末尾) */
static int has_audio(const char *file) {
    int fd = open(file, O_RDONLY); if (fd < 0) return 0;
    off_t len = lseek(fd, 0, SEEK_END); size_t n = 2 << 20; int found = 0;
    uint8_t *b = malloc(n); if (!b) { close(fd); return 0; }
    off_t offs[2] = { 0, len > (off_t)n ? len - (off_t)n : 0 };
    for (int k = 0; k < 2 && !found; k++) {
        ssize_t r = pread(fd, b, n, offs[k]);
        for (ssize_t i = 0; i + 12 <= r; i++)
            if (!memcmp(b + i, "hdlr", 4) && !memcmp(b + i + 12, "soun", 4)) { found = 1; break; }
    }
    free(b); close(fd);
    return found;
}

/* 音の ffmpeg を起動する(MP4 の音 → WAV → 名前付きパイプ。読み手が開くまで ffmpeg は待つ) */
static double start_sec = 0;	/* start=秒: 途中から(ffmpeg の -ss、入力側で飛ばすので速い) */
static char start_arg[32];

static pid_t spawn_audio(const char *ff, const char *file) {
    unlink(AUDIO_FIFO);
    if (mkfifo(AUDIO_FIFO, 0600)) { perror("mkfifo"); return -1; }
    pid_t pid = fork();
    if (pid < 0) { perror("fork"); return -1; }
    if (pid == 0) {
        int nul = open("/dev/null", O_RDWR); if (nul >= 0) { dup2(nul, 0); dup2(nul, 1); close(nul); }
        if (start_sec > 0)
            execl(ff, ff, "-v", "error", "-nostdin", "-y", "-ss", start_arg, "-i", file, "-vn", "-ac", "2", "-ar", "44100",
                  "-fflags", "+bitexact", "-flags:a", "+bitexact", "-f", "wav", AUDIO_FIFO, (char *)NULL);
        else
            execl(ff, ff, "-v", "error", "-nostdin", "-y", "-i", file, "-vn", "-ac", "2", "-ar", "44100",
                  "-fflags", "+bitexact", "-flags:a", "+bitexact", "-f", "wav", AUDIO_FIFO, (char *)NULL);
        _exit(127);
    }
    return pid;
}

/* ffmpeg を起動し、YUV420 を読むパイプを返す */
static int spawn_ffmpeg(const char *ff, const char *file, int w, int h, pid_t *pid) {
    int pp[2]; if (pipe(pp)) { perror("pipe"); return -1; }
    char vf[64]; snprintf(vf, sizeof vf, "scale=%d:%d", w, h);
    *pid = fork();
    if (*pid < 0) { perror("fork"); return -1; }
    if (*pid == 0) {
        dup2(pp[1], 1); close(pp[0]); close(pp[1]);
        int nul = open("/dev/null", O_RDONLY); if (nul >= 0) { dup2(nul, 0); close(nul); }
        if (start_sec > 0)
            execl(ff, ff, "-v", "error", "-nostdin", "-ss", start_arg, "-i", file, "-an", "-vf", vf, "-f", "rawvideo", "-pix_fmt", "yuv420p", "-", (char *)NULL);
        else
            execl(ff, ff, "-v", "error", "-nostdin", "-i", file, "-an", "-vf", vf, "-f", "rawvideo", "-pix_fmt", "yuv420p", "-", (char *)NULL);
        perror("exec ffmpeg"); _exit(127);
    }
    close(pp[1]);
    return pp[0];
}

static int drm = -1;

/* 連続した物理メモリーを DRM の dumb バッファー(GEM DMA なので連続)で確保し、フレームバッファーとして登録する。
   返り値は仮想アドレス、*phys に物理アドレス、*fb_id に DRM のフレームバッファー番号。
   物理アドレスは pagemap では引けない(特殊なページ)ので、debugfs の dri/0/framebuffer に出る自分の分の dma_addr を読む。
   このカーネルはフレームバッファーの大きさを画面と同じ 854×480 に限る(drm_internal_framebuffer_create の min/max)ので、
   入力用も画面 1 枚分(820 KB)を取り、先頭を使う */
static uint8_t *alloc_fb(uint32_t *phys, uint32_t *fb_id) {
    int fd = drm;
    uint32_t fw = FB_W, fh = FB_H;
    struct drm_mode_create_dumb c = { .width = fw, .height = fh, .bpp = 16 };
    if (ioctl(fd, DRM_IOCTL_MODE_CREATE_DUMB, &c)) {
        /* 空きメモリーが細切れで 820 KB の連続が取れないことがある(2026-12-01 .56)。整理してもう一度 */
        int cf = open("/proc/sys/vm/drop_caches", O_WRONLY); if (cf >= 0) { if (write(cf, "1", 1)) {} close(cf); }
        cf = open("/proc/sys/vm/compact_memory", O_WRONLY); if (cf >= 0) { if (write(cf, "1", 1)) {} close(cf); }
        if (ioctl(fd, DRM_IOCTL_MODE_CREATE_DUMB, &c)) { perror("CREATE_DUMB"); return NULL; }
    }
    struct drm_mode_fb_cmd2 f = { .width = fw, .height = fh, .pixel_format = 0x36314752 /* RG16 */ };
    f.handles[0] = c.handle; f.pitches[0] = c.pitch;
    if (ioctl(fd, DRM_IOCTL_MODE_ADDFB2, &f)) { perror("ADDFB2"); return NULL; }
    struct drm_mode_map_dumb m = { .handle = c.handle };
    if (ioctl(fd, DRM_IOCTL_MODE_MAP_DUMB, &m)) { perror("MAP_DUMB"); return NULL; }
    uint8_t *p = mmap(0, c.size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, m.offset);
    if (p == MAP_FAILED) { perror("mmap dumb"); return NULL; }
    memset(p, 0, c.size);
    if (access("/sys/kernel/debug/dri", F_OK)) mount("none", "/sys/kernel/debug", "debugfs", 0, NULL);
    FILE *df = fopen("/sys/kernel/debug/dri/0/framebuffer", "r"); if (!df) { perror("debugfs framebuffer"); return NULL; }
    char line[256]; int mine = 0; char id[32] = ""; uint32_t addr = 0; char want[32];
    snprintf(want, sizeof want, "framebuffer[%u]:", f.fb_id);
    while (fgets(line, sizeof line, df)) {
        if (!strncmp(line, "framebuffer[", 12)) { sscanf(line, "%31s", id); mine = !strcmp(id, want); }
        else if (mine && strstr(line, "dma_addr=0x")) { addr = (uint32_t)strtoul(strstr(line, "0x"), NULL, 16); break; }
    }
    fclose(df);
    if (!addr) { fprintf(stderr, "dma_addr not found for %s\n", want); return NULL; }
    *phys = addr; *fb_id = f.fb_id;
    return p;                                               /* drm の fd は閉じない(閉じるとバッファーが消える) */
}

/* 表示中の fbdev(fbcon)のバッファーの物理アドレス */
static uint32_t fbcon_phys(void) {
    if (access("/sys/kernel/debug/dri", F_OK)) mount("none", "/sys/kernel/debug", "debugfs", 0, NULL);
    FILE *df = fopen("/sys/kernel/debug/dri/0/framebuffer", "r"); if (!df) return 0;
    char line[256]; int in_fb = 0, mine = 0; uint32_t addr = 0;
    while (fgets(line, sizeof line, df)) {
        if (!strncmp(line, "framebuffer[", 12)) { in_fb = 1; mine = 0; }
        else if (in_fb && strstr(line, "allocated by") && strstr(line, "[fbcon]")) mine = 1;
        else if (mine && strstr(line, "dma_addr=0x")) { addr = (uint32_t)strtoul(strstr(line, "0x"), NULL, 16); break; }
    }
    fclose(df);
    return addr;
}

/* PCM の WAV を start 秒の位置から名前付きパイプへそのまま流す(ffmpeg を使わない: 途中再開でも通常の再生と同じ軽さ)。
   ヘッダーは残りの長さで作り直す。PCM 以外や読めない形なら -1 を返し、呼び元が ffmpeg に切り替える */
static int stream_wav_from(const char *path, double start) {
    int fd = open(path, O_RDONLY); if (fd < 0) return -1;
    uint8_t h[12]; if (read(fd, h, 12) != 12 || memcmp(h, "RIFF", 4) || memcmp(h + 8, "WAVE", 4)) { close(fd); return -1; }
    uint16_t fmt = 0, ch = 0, align = 0, bits = 0; uint32_t rate = 0, brate = 0, dsize = 0; off_t doff = -1;
    for (;;) {
        uint8_t c[8]; if (read(fd, c, 8) != 8) break;
        uint32_t sz = c[4] | c[5] << 8 | c[6] << 16 | (uint32_t)c[7] << 24;
        if (!memcmp(c, "fmt ", 4)) {
            uint8_t f[16]; if (sz < 16 || read(fd, f, 16) != 16) break;
            fmt = f[0] | f[1] << 8; ch = f[2] | f[3] << 8; rate = f[4] | f[5] << 8 | f[6] << 16 | (uint32_t)f[7] << 24;
            brate = f[8] | f[9] << 8 | f[10] << 16 | (uint32_t)f[11] << 24; align = f[12] | f[13] << 8; bits = f[14] | f[15] << 8;
            if (sz > 16) lseek(fd, (sz - 16 + (sz & 1)), SEEK_CUR);
        } else if (!memcmp(c, "data", 4)) { doff = lseek(fd, 0, SEEK_CUR); dsize = sz; break; }
        else lseek(fd, sz + (sz & 1), SEEK_CUR);
    }
    if (fmt != 1 || doff < 0 || !brate || !align) { close(fd); return -1; }
    uint64_t off = (uint64_t)(start * brate); off -= off % align; if (off > dsize) off = dsize;
    uint32_t remain = dsize - (uint32_t)off;
    unlink(AUDIO_FIFO);
    if (mkfifo(AUDIO_FIFO, 0600)) { perror("mkfifo"); close(fd); return -1; }
    printf("audio %s\n", AUDIO_FIFO); fflush(stdout);
    /* 読み手が開く前に終了操作を受けても FIFO 待ちのまま残さない。 */
    int out = -1;
    for (int i = 0; i < 300 && !stdin_closed(); ++i) {
        out = open(AUDIO_FIFO, O_WRONLY | O_NONBLOCK);
        if (out >= 0 || errno != ENXIO) break;
        usleep(10000);
    }
    if (out >= 0 && fcntl(out, F_SETFL, 0) < 0) { close(out); out = -1; }
    if (out < 0) { close(fd); unlink(AUDIO_FIFO); return -1; }
    uint8_t w[44]; memcpy(w, "RIFF", 4); uint32_t rs = 36 + remain; memcpy(w + 4, &rs, 4); memcpy(w + 8, "WAVEfmt ", 8);
    uint32_t sixteen = 16; memcpy(w + 16, &sixteen, 4); memcpy(w + 20, &fmt, 2); memcpy(w + 22, &ch, 2); memcpy(w + 24, &rate, 4);
    memcpy(w + 28, &brate, 4); memcpy(w + 32, &align, 2); memcpy(w + 34, &bits, 2); memcpy(w + 36, "data", 4); memcpy(w + 40, &remain, 4);
    signal(SIGPIPE, SIG_IGN);
    int ok = write(out, w, 44) == 44;
    lseek(fd, doff + (off_t)off, SEEK_SET);
    static uint8_t buf[65536]; uint32_t left = remain;
    while (ok && left) {
        ssize_t n = read(fd, buf, left < sizeof buf ? left : sizeof buf); if (n <= 0) break;
        for (ssize_t p = 0; p < n;) { ssize_t m = write(out, buf + p, n - p); if (m <= 0) { ok = 0; break; } p += m; }
        left -= n;
        if (stdin_closed()) break;                          /* Port が閉じた(止められた) */
    }
    close(out); close(fd); unlink(AUDIO_FIFO);
    return 0;
}

int main(int argc, char **argv) {
    snprintf(AUDIO_FIFO, sizeof AUDIO_FIFO, "/tmp/pxplay_audio_%ld.wav", (long)getpid());
    if (argc == 4 && !strcmp(argv[1], "pcm")) {
        char *end;
        long ms = strtol(argv[3], &end, 10);
        if (end == argv[3] || *end || ms < 0 || ms > 86400000) return 2;
        return stream_wav_from(argv[2], ms / 1000.0) ? 1 : 0;
    }
    if (argc >= 3 && !strcmp(argv[1], "audio")) {
        /* pxplay audio <wav|mp4> [ffmpeg] [start=秒]: 音だけ。ffmpeg で WAV を名前付きパイプへ流し、"audio <fifo>" を
           出して、流し終わるか標準入力(Port)が閉じるまで待つ。スタンバイから戻って曲を途中から続けるのに使う */
        const char *afile = argv[2], *aff = "/root/ffmpeg";
        for (int i = 3; i < argc; i++) {
            if (!strncmp(argv[i], "start=", 6)) { start_sec = atof(argv[i] + 6); snprintf(start_arg, sizeof start_arg, "%.2f", start_sec); }
            else aff = argv[i];
        }
        size_t fl = strlen(afile);
        if (fl > 4 && (!strcmp(afile + fl - 4, ".wav") || !strcmp(afile + fl - 4, ".WAV")) && stream_wav_from(afile, start_sec) == 0) return 0;
        pid_t a = spawn_audio(aff, afile); if (a < 0) return 1;
        printf("audio %s\n", AUDIO_FIFO); fflush(stdout);
        int st = 0;
        while (waitpid(a, &st, WNOHANG) == 0) {
            if (stdin_closed()) { kill(a, SIGTERM); waitpid(a, &st, 0); break; }
            usleep(100000);
        }
        unlink(AUDIO_FIFO);
        return 0;
    }
    if (argc < 4) { fprintf(stderr, "usage: pxplay w h fps [scale%%] | pxplay file.mp4 w h fps [ffmpeg] | pxplay audio file [ffmpeg] [start=sec]\n"); return 2; }
    const char *file = NULL, *ff = "/root/ffmpeg"; int want_audio = 1;
    size_t al = strlen(argv[1]);
    if (al > 4 && (!strcmp(argv[1] + al - 4, ".mp4") || !strcmp(argv[1] + al - 4, ".MP4"))) {
        if (argc < 5) { fprintf(stderr, "usage: pxplay file.mp4 w h fps [ffmpeg]\n"); return 2; }
        file = argv[1]; if (argc > 5) ff = argv[5];
        for (int i = 6; i < argc; i++) {                     /* 以降は順不同: noaudio / start=秒 */
            if (!strcmp(argv[i], "noaudio")) want_audio = 0;
            else if (!strncmp(argv[i], "start=", 6)) { start_sec = atof(argv[i] + 6); snprintf(start_arg, sizeof start_arg, "%.2f", start_sec); }
        }
        argv++; argc = 4;                                   /* 以降は w h fps として読む(倍率は既定) */
    }
    char *w_end = NULL, *h_end = NULL, *fps_end = NULL;
    long parsed_w = strtol(argv[1], &w_end, 10), parsed_h = strtol(argv[2], &h_end, 10);
    double fps = strtod(argv[3], &fps_end);
    if (w_end == argv[1] || *w_end || h_end == argv[2] || *h_end || parsed_w < 8 || parsed_h < 8 ||
        parsed_w > 848 || parsed_h > FB_H || parsed_w % 8 || parsed_h % 8) {
        fprintf(stderr, "w and h must be multiples of 8 within the framebuffer\n"); return 2;
    }
    if (fps_end == argv[3] || *fps_end || fps != fps || fps < 1 || fps > 30) {
        fprintf(stderr, "fps must be between 1 and 30\n"); return 2;
    }
    int w = (int)parsed_w, h = (int)parsed_h;
    /* 出力の大きさ(8 の倍数)。既定は画面に収まる最大(縦横比を保つ) */
    int pct = argc > 4 ? atoi(argv[4]) : 0;
    if (pct <= 0) { int a = FB_W * 100 / w, b = FB_H * 100 / h; pct = a < b ? a : b; }
    int ow = (w * pct / 100) & ~7, oh = (h * pct / 100) & ~7;
    if (ow > (FB_W & ~7)) ow = FB_W & ~7;
    if (oh > FB_H) oh = FB_H;
    int ox = ((FB_W - ow) / 2) & ~7, oy = ((FB_H - oh) / 2) & ~7;

    int mem = open("/dev/mem", O_RDWR | O_SYNC); if (mem < 0) { perror("/dev/mem"); return 1; }
    pxp = mmap(0, 0x2000, PROT_READ | PROT_WRITE, MAP_SHARED, mem, PXP_PHYS);
    if (pxp == MAP_FAILED) { perror("mmap regs"); return 1; }

    size_t ysz = (size_t)w * h, csz = ysz / 4, fsz = ysz + 2 * csz;
    if (fsz > (size_t)FB_W * FB_H * 2) { fprintf(stderr, "input frame too large\n"); return 2; }
    drm = open("/dev/dri/card0", O_RDWR); if (drm < 0) { perror("card0"); return 1; }
    uint32_t inphys, infb;
    uint8_t *in = alloc_fb(&inphys, &infb); if (!in) return 1;
    uint32_t fbphys = fbcon_phys(); if (!fbphys) { fprintf(stderr, "fbcon dma_addr not found\n"); return 1; }
    int fb0 = open("/dev/fb0", O_RDWR); if (fb0 < 0) { perror("/dev/fb0"); return 1; }
    const uint16_t kick[1] = { 0 };                         /* 最終行の左端に黒を 1 画素 */
    const off_t kick_off = (off_t)(FB_H - 1) * FB_W * 2;

    /* PXP をリセットから出す(BSP と同じ: SFTRST を立てて CLKGATE が立つのを待ち、両方を下ろす) */
    R(PXP_CTRL_SET) = CTRL_SFTRST;
    for (int i = 0; i < 1000 && !(R(PXP_CTRL) & CTRL_CLKGATE); i++) usleep(10);
    R(PXP_CTRL_CLR) = CTRL_SFTRST | CTRL_CLKGATE;
    for (int i = 0; i < 1000 && (R(PXP_CTRL) & (CTRL_SFTRST | CTRL_CLKGATE)); i++) usleep(10);

    R(PXP_OUTBUF) = fbphys;
    R(PXP_OUTBUF2) = 0;
    R(PXP_OUTSIZE) = (FB_W << 12) | FB_H;
    R(PXP_S0BUF) = inphys;
    R(PXP_S0UBUF) = inphys + ysz;
    R(PXP_S0VBUF) = inphys + ysz + csz;
    R(PXP_S0PARAM) = ((ox / 8) << 24) | ((oy / 8) << 16) | ((w / 8) << 8) | (h / 8);
    R(PXP_S0CROP) = (0 << 24) | (0 << 16) | ((ow / 8) << 8) | (oh / 8);
    uint32_t xs = (uint32_t)w * 0x1000 / ow, ys = (uint32_t)h * 0x1000 / oh;
    R(PXP_S0SCALE) = (ys << 16) | xs;
    R(PXP_S0OFFSET) = 0;
    R(PXP_S0BACKGROUND) = 0;                               /* 映像の外は黒 */
    R(PXP_S0COLORKEYLOW) = 0xFFFFFF; R(PXP_S0COLORKEYHIGH) = 0;   /* カラーキーなし */
    for (int i = 0; i < 8; i++) pxp[(PXP_OL0PARAM + i * 0x40) / 4] = 0;   /* オーバーレイなし */
    R(PXP_CSCCOEFF0) = 0x84ab01f0; R(PXP_CSCCOEFF1) = 0x01230204; R(PXP_CSCCOEFF2) = 0x0730079c;  /* YCbCr(BT.601) */
    uint32_t ctrl = (S0_FORMAT_YUV420 << 12) | (OUT_FORMAT_RGB565 << 4) | CTRL_CROP | (xs != 0x1000 || ys != 0x1000 ? CTRL_SCALE : 0);
    R(PXP_CTRL) = ctrl;
    fprintf(stderr, "pxplay in=0x%08x fb=0x%08x out=%dx%d at %d,%d scale=0x%x,0x%x ver=0x%08x\n",
            inphys, fbphys, ow, oh, ox, oy, xs, ys, R(0x1f0));

    int src = 0; pid_t child = -1;
    pid_t achild = -1;
    if (file && want_audio && has_audio(file)) {
        achild = spawn_audio(ff, file);
        if (achild > 0) { printf("audio %s\n", AUDIO_FIFO); fflush(stdout); }
    }
    if (file) { src = spawn_ffmpeg(ff, file, w, h, &child); if (src < 0) return 1; }
    int n = 0, shown = 0, errs = 0, timeouts = 0, dirty_err = 0; double busy = 0, t0 = 0;
    uint8_t *tmp = malloc(fsz);                            /* 捨てるコマの読み先(書き込み結合のメモリーに読まない) */
    for (;;) {
        double t = now();
        double due = t0 + n / fps;
        int late = n > 0 && t > due + 1.0 / fps;
        if (file && stdin_closed()) break;                  /* Kiosk が止めた */
        if (!read_full(src, late ? tmp : in, fsz)) break;
        if (n == 0) { t0 = now(); due = t0; }
        n++;
        if (late) continue;                                 /* 1 コマ以上遅れている: 捨てて追いつく */
        t = now();
        if (t < due) usleep((useconds_t)((due - t) * 1e6));
        double c0 = now();
        R(PXP_STAT_CLR) = STAT_IRQ | STAT_AXI_ERR;
        R(PXP_CTRL) = ctrl | CTRL_ENABLE;
        int k = 0;
        while (!(R(PXP_STAT) & STAT_IRQ) && k < 20000) { usleep(200); k++; }   /* 最大 4 秒 */
        uint32_t st = R(PXP_STAT);
        if (!(st & STAT_IRQ)) { timeouts++; R(PXP_CTRL_CLR) = CTRL_ENABLE; }
        if (st & STAT_AXI_ERR) errs++;
        R(PXP_STAT_CLR) = STAT_IRQ | STAT_AXI_ERR;
        /* パネルへ送る(fbdev の経路。最終行に書くと全画面の転送が始まる) */
        if (pwrite(fb0, kick, sizeof kick, kick_off) != sizeof kick) dirty_err++;
        busy += now() - c0; shown++;
        if (shown == 30 && getenv("PXPLAY_DUMP")) {          /* 確かめ用: 30 コマ目の出力をファイルに書く */
            /* 出力は fbcon のバッファー(CPU から読めない)なので、入力のコマを書く */
            FILE *df = fopen(getenv("PXPLAY_DUMP"), "wb"); if (df) { fwrite(in, 1, fsz, df); fclose(df); }
        }
    }
    if (child > 0) { kill(child, SIGTERM); close(src); waitpid(child, NULL, 0); }
    if (achild > 0) { kill(achild, SIGTERM); waitpid(achild, NULL, 0); unlink(AUDIO_FIFO); }
    R(PXP_CTRL_CLR) = CTRL_ENABLE;
    R(PXP_CTRL_SET) = CTRL_SFTRST | CTRL_CLKGATE;           /* 使い終わったらリセットに戻す(起動時と同じ状態) */
    double tt = now() - t0;
    char stat[256];
    snprintf(stat, sizeof stat, "pxplay frames=%d shown=%d dropped=%d sec=%.1f shown_fps=%.1f pxp_ms=%.1f axi_err=%d timeout=%d kick_err=%d audio=%d",
             n, shown, n - shown, tt, tt > 0 ? shown / tt : 0, shown ? busy * 1000 / shown : 0, errs, timeouts, dirty_err, achild > 0);
    printf("%s\n", stat); fflush(stdout);
    if (file) {
        /* Kiosk が Port を閉じて止めた場合は上の行が届かないので、/root/video/play.log に自分で書き足す(時刻は日本時間) */
        FILE *lf = fopen("/root/video/play.log", "a");
        if (lf) {
            time_t t = time(NULL) + 9 * 3600; struct tm tm; gmtime_r(&t, &tm);
            const char *b = strrchr(file, '/');
            fprintf(lf, "%04d-%02d-%02d %02d:%02d:%02d JST %s %s\n", tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday,
                    tm.tm_hour, tm.tm_min, tm.tm_sec, b ? b + 1 : file, stat);
            fclose(lf);
        }
    }
    return shown && !errs && !timeouts && !dirty_err ? 0 : 1;
}
