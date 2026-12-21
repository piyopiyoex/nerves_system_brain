/*
 * PSWITCH の押下状態を監視し、変化を1行ずつ標準出力へ送る。
 * HW_POWER_STS bit 20 は押下中だけ 1。初期状態を ready up/down として出力し、
 * 以後 50 ms ごとに読み取って down/up を出す。
 */
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/mman.h>
#include <unistd.h>

#define POWER_BASE 0x80044000UL
#define CTRL_CLR 0x008U
#define STS 0x0C0U
#define PSW_BIT (1U << 20)

int main(void)
{
    int fd = open("/dev/mem", O_RDWR | O_SYNC);
    if (fd < 0) {
        perror("open /dev/mem");
        return 1;
    }

    volatile uint32_t *regs = mmap(NULL, 0x1000, PROT_READ | PROT_WRITE,
                                   MAP_SHARED, fd, POWER_BASE);
    if (regs == MAP_FAILED) {
        perror("mmap HW_POWER");
        close(fd);
        return 1;
    }

    setvbuf(stdout, NULL, _IOLBF, 0);
    int last = (regs[STS / sizeof(uint32_t)] & PSW_BIT) != 0;
    printf("ready %s\n", last ? "down" : "up");

    struct pollfd input = {.fd = STDIN_FILENO, .events = POLLIN};
    for (;;) {
        int rc = poll(&input, 1, 50);
        if (rc > 0 && (input.revents & (POLLHUP | POLLERR | POLLNVAL)))
            break;
        if (rc < 0 && errno == EINTR)
            continue;
        if (rc < 0)
            break;

        int down = (regs[STS / sizeof(uint32_t)] & PSW_BIT) != 0;
        regs[CTRL_CLR / sizeof(uint32_t)] = PSW_BIT;
        if (down != last) {
            puts(down ? "down" : "up");
            last = down;
        }
    }

    munmap((void *)regs, 0x1000);
    close(fd);
    return 0;
}
