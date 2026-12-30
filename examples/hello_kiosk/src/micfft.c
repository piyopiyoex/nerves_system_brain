/*
 * micfft: マイクの音(標準入力、S16LE)を FFT にかけ、周波数の帯ごとの強さを 1 行ずつ出す。
 *
 *   arecord -q -D plughw:... -f S16_LE -r 44100 -c 2 -t raw | micfft [rate=44100] [channels=2] [fps=15] [bands=40]
 *
 * 最後に ALSA デバイス名を指定すると、標準入力の代わりに arecord から取り込む。
 * 出力(1 コマ 1 行、空白区切り):
 *     帯 0 の強さ … 帯 (bands-1) の強さ  いちばん強い音の周波数(Hz)  いちばん強い音の強さ  全体の大きさ
 *   強さと大きさは 0〜255(0 = -96 dBFS 以下、255 = 0 dBFS、1 きざみ 0.376 dB)。帯は 100 Hz〜10 kHz を対数で等分。
 *   いちばん強い音は 80 Hz〜5 kHz の中の山(前後の値から細かく求める)。静かなときは周波数 0。
 *
 * 入力は左チャンネルだけを使う(本体のマイクは左にだけ入る)。計算は整数だけ(機体に浮動小数点の回路が無い。
 * 表を作る最初の 1 回だけ libm を使う)。音は数字にしてすぐ捨てる。ファイルにも残さない。
 * 入力が終わるか、出力先が閉じたら終わる。
 */
#include <math.h>
#include <poll.h>
#include <signal.h>
#include <sys/prctl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define N 2048
#define LOGN 11
#define MAXB 64

static int16_t sn[N / 2 + N / 4], win[N];
static int32_t re[N], im[N];
static int16_t ring[N];

static void fft(void) {
  for (int i = 1, j = 0; i < N; i++) {
    int b = N >> 1;
    for (; j & b; b >>= 1) j ^= b;
    j ^= b;
    if (i < j) { int32_t t = re[i]; re[i] = re[j]; re[j] = t; }
  }
  for (int s = 1; s <= LOGN; s++) {
    int m = 1 << s, h = m >> 1, step = N / m;
    for (int k = 0; k < N; k += m)
      for (int j = 0; j < h; j++) {
        int64_t wr = sn[j * step + N / 4], wi = -sn[j * step];
        int32_t xr = re[k + j + h], xi = im[k + j + h];
        int32_t tr = (int32_t)((wr * xr - wi * xi) >> 15), ti = (int32_t)((wr * xi + wi * xr) >> 15);
        int32_t ur = re[k + j], ui = im[k + j];
        /* 段ごとに半分にして、あふれないようにする(結果は 1/N 倍) */
        re[k + j] = (ur + tr) >> 1; im[k + j] = (ui + ti) >> 1;
        re[k + j + h] = (ur - tr) >> 1; im[k + j + h] = (ui - ti) >> 1;
      }
  }
}

/* log2(x) の 256 倍(x = 0 は 0)。小数は上位 8 ビットの直線近似 */
static int log2q8(uint64_t x) {
  if (!x) return 0;
  int n = 63 - __builtin_clzll(x);
  uint64_t f = n >= 8 ? (x >> (n - 8)) & 255 : (x << (8 - n)) & 255;
  return n * 256 + (int)f;
}

/* 強さ(2 乗の和)を 0〜255 に。full は 0 dBFS のときの log2q8 の値 */
static int level(uint64_t p, int full) {
  if (!p) return 0;
  /* 10*log10(p) = 3.0103 * log2(p)。255 段で 96 dB → 1 dB = 2.656 段 → log2 の 1 = 7.996 段 */
  int v = 255 - ((full - log2q8(p)) * 7996 / 256 + 500) / 1000;
  return v < 0 ? 0 : v > 255 ? 255 : v;
}

/* Port の stdin が閉じたら、録音待ちでも終了する。
 * 親が終了した場合はこのプロセスが起動した arecord だけを止める。 */
static int capture(const char *device, const char *rate, const char *channels) {
  int fd[2];
  if (pipe(fd) < 0) return -1;
  pid_t parent = getpid();
  pid_t child = fork();
  if (child < 0) return -1;
  if (child == 0) {
    if (prctl(PR_SET_PDEATHSIG, SIGKILL) < 0 || getppid() != parent) _exit(1);
    close(fd[0]);
    if (dup2(fd[1], STDOUT_FILENO) < 0) _exit(1);
    close(fd[1]);
    close(STDIN_FILENO);
    execl("/usr/bin/arecord", "arecord", "-q", "-D", device, "-f", "S16_LE",
          "-r", rate, "-c", channels, "-t", "raw", (char *)NULL);
    _exit(127);
  }
  close(fd[1]);
  return fd[0];
}

int main(int argc, char **argv) {
  int rate = argc > 1 ? atoi(argv[1]) : 44100;
  int ch = argc > 2 ? atoi(argv[2]) : 2;
  int fps = argc > 3 ? atoi(argv[3]) : 15;
  int bands = argc > 4 ? atoi(argv[4]) : 40;
  if (argc > 6 || rate < 8000 || rate > 96000 || ch < 1 || ch > 2 || fps < 1 || fps > 60 || bands < 4 || bands > MAXB) {
    fprintf(stderr, "usage: micfft [rate] [channels 1|2] [fps] [bands] [device]\n");
    return 2;
  }
  int input = argc == 6 ? capture(argv[5], argv[1], argv[2]) : STDIN_FILENO;
  if (input < 0) return 1;
  int hop = rate / fps;

  for (int i = 0; i < N / 2 + N / 4; i++) sn[i] = (int16_t)lrint(32767 * sin(2 * M_PI * i / N));
  for (int i = 0; i < N; i++) win[i] = (int16_t)lrint(32767 * (0.5 - 0.5 * cos(2 * M_PI * i / N)));

  /* 帯の中心(FFT の番号の 256 倍)。100 Hz〜10 kHz(取り込みの半分の 0.9 倍まで)を対数で等分 */
  double lo = 100.0, hi = 10000.0;
  if (hi > rate * 0.45) hi = rate * 0.45;
  int edge[MAXB + 1];
  for (int b = 0; b <= bands; b++) edge[b] = (int)lrint(lo * pow(hi / lo, (double)b / bands) * N / rate * 256);
  int k_lo = (int)(80.0 * N / rate) + 1, k_hi = (int)(5000.0 * N / rate);
  if (k_hi > N / 2 - 2) k_hi = N / 2 - 2;

  /* 0 dBFS(振幅 32767 の正弦波)のときの、1 本の線の 2 乗の和。窓で 1/2、片側で 1/2、入力を 2^12 倍にしてある */
  uint64_t full_amp = (uint64_t)32767 * 4096 / 4;
  int full = log2q8(full_amp * full_amp);
  /* 全体の大きさ: 0 dBFS の正弦波の 2 乗の平均 */
  int full_rms = log2q8((uint64_t)32767 * 32767 / 2);

  static uint64_t pw[N / 2];
  int16_t *buf = malloc(sizeof(int16_t) * hop * ch);
  if (!buf) return 1;
  int fill = 0;

  for (;;) {
    size_t need = (size_t)hop * ch * 2, got = 0;
    while (got < need) {
      if (input != STDIN_FILENO) {
        struct pollfd fds[] = {{STDIN_FILENO, POLLIN, 0}, {input, POLLIN, 0}};
        if (poll(fds, 2, -1) < 0 || fds[0].revents) return 0;
      }
      ssize_t r = read(input, (char *)buf + got, need - got);
      if (r <= 0) return 0;
      got += r;
    }
    /* 左だけを輪の形の置き場へ */
    int take = hop > N ? N : hop, skip = hop - take;
    memmove(ring, ring + take, (N - take) * sizeof(int16_t));
    for (int i = 0; i < take; i++) ring[N - take + i] = buf[(skip + i) * ch];
    fill += take;
    if (fill < N) continue;
    fill = N;

    uint64_t sq = 0;
    int64_t sum = 0;
    for (int i = N - take; i < N; i++) sum += ring[i];
    int dc = (int)(sum / take);
    for (int i = N - take; i < N; i++) { int d = ring[i] - dc; sq += (uint64_t)((int64_t)d * d); }
    for (int i = 0; i < N; i++) { re[i] = ((int32_t)(ring[i] - dc) * win[i]) >> 3; im[i] = 0; }
    fft();
    for (int k = 0; k < N / 2; k++) pw[k] = (uint64_t)((int64_t)re[k] * re[k]) + (uint64_t)((int64_t)im[k] * im[k]);

    char line[MAXB * 4 + 48];
    int p = 0;
    for (int b = 0; b < bands; b++) {
      int k0 = (edge[b] + 128) >> 8, k1 = (edge[b + 1] + 128) >> 8;
      uint64_t mx = 0;
      if (k1 > k0) {
        for (int k = k0; k < k1 && k < N / 2; k++) if (pw[k] > mx) mx = pw[k];
      } else {
        /* 帯が線 1 本より狭い(低い音の側): 中心の前後 2 本の間を直線でつなぐ */
        int c = (edge[b] + edge[b + 1]) / 2, k = c >> 8, f = c & 255;
        if (k >= N / 2 - 1) k = N / 2 - 2;
        mx = (pw[k] >> 8) * (256 - f) + (pw[k + 1] >> 8) * f;
      }
      p += sprintf(line + p, "%d ", level(mx, full));
    }
    int pk = k_lo;
    for (int k = k_lo; k <= k_hi; k++) if (pw[k] > pw[pk]) pk = k;
    int pk_level = level(pw[pk], full), hz = 0;
    if (pk_level >= 80 && pk > 1) {
      /* 山の前後 3 点(対数)に放物線をあてて、線の間の位置を求める */
      int a = log2q8(pw[pk - 1]), c = log2q8(pw[pk]), d = log2q8(pw[pk + 1]);
      int den = a - 2 * c + d;
      int off = den ? (a - d) * 128 / den : 0; /* -128〜128 = ±0.5 本 */
      if (off > 128) off = 128;
      if (off < -128) off = -128;
      hz = (int)(((int64_t)pk * 256 + off) * rate / N / 256);
    }
    p += sprintf(line + p, "%d %d %d\n", hz, pk_level, level(sq / take, full_rms));
    for (int w = 0; w < p;) {
      ssize_t r = write(1, line + w, p - w);
      if (r <= 0) return 0;
      w += r;
    }
  }
}
