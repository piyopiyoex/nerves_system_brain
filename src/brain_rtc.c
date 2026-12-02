// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: 2026 nerves_system_brain contributors

#define _FILE_OFFSET_BITS 64
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#define DT "/sys/firmware/devicetree/base"
#define RTC_BASE 0x80056000
#define RTC_STAT (0x10 / sizeof(uint32_t))
#define RTC_SECONDS (0x30 / sizeof(uint32_t))
#define RTC_PRESENT (1u << 31)
#define SECONDS_NEW (1u << 15)
#define SECONDS_STALE (1u << 23)
#define CE_EPOCH_UTC (946684800u - 9u * 3600u)
#define MIN_UNIX_SECONDS 1704067200u

static int property_is(const char *path, const char *value)
{
    char buffer[64];
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return 0;

    ssize_t length = read(fd, buffer, sizeof(buffer));
    close(fd);
    size_t expected = strlen(value) + 1;
    return length >= (ssize_t)expected && memcmp(buffer, value, expected) == 0;
}

static int wait_for_seconds(volatile uint32_t *regs)
{
    const struct timespec delay = {.tv_nsec = 1000000};
    for (int remaining = 20; remaining > 0; --remaining) {
        uint32_t status = regs[RTC_STAT];
        if (!(status & RTC_PRESENT))
            return -1;
        if (!(status & (SECONDS_NEW | SECONDS_STALE)))
            return 0;
        nanosleep(&delay, NULL);
    }
    return -1;
}

int main(int argc, char **argv)
{
    int write_clock = argc == 3 && strcmp(argv[1], "write") == 0;
    uintmax_t epoch = 0;
    if (write_clock) {
        char *end;
        errno = 0;
        epoch = strtoumax(argv[2], &end, 10);
        if (errno || argv[2][0] < '0' || argv[2][0] > '9' || *end ||
            epoch < MIN_UNIX_SECONDS || epoch >= INT32_MAX) {
            fputs("brain-rtc: invalid UNIX time\n", stderr);
            return 2;
        }
    } else if (argc != 2 || strcmp(argv[1], "read") != 0) {
        fputs("Usage: brain-rtc read | write UNIX_SECONDS\n", stderr);
        return 2;
    }

    if (!property_is(DT "/compatible", "sharp,pw-sh6") ||
        !property_is(DT "/apb@80000000/apbx@80040000/rtc@80056000/status", "disabled")) {
        fputs("brain-rtc: PW-SH6 with the kernel RTC disabled is required\n", stderr);
        return 1;
    }

    int lock = open("/run/brain-rtc.lock", O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (lock < 0 || flock(lock, LOCK_EX | LOCK_NB) != 0) {
        perror("brain-rtc: lock");
        return 1;
    }

    int fd = open("/dev/mem", (write_clock ? O_RDWR : O_RDONLY) | O_SYNC | O_CLOEXEC);
    if (fd < 0) {
        perror("brain-rtc: /dev/mem");
        return 1;
    }
    volatile uint32_t *regs = mmap(NULL, 4096, PROT_READ | (write_clock ? PROT_WRITE : 0),
                                  MAP_SHARED, fd, RTC_BASE);
    close(fd);
    if (regs == MAP_FAILED) {
        perror("brain-rtc: mmap");
        return 1;
    }

    if (wait_for_seconds(regs) != 0) {
        fputs("brain-rtc: seconds register unavailable\n", stderr);
        return 1;
    }
    if (write_clock) {
        uint32_t seconds = (uint32_t)(epoch - CE_EPOCH_UTC);
        regs[RTC_SECONDS] = seconds;
        if (wait_for_seconds(regs) != 0) {
            fputs("brain-rtc: seconds write did not settle\n", stderr);
            return 1;
        }
        uint32_t actual = regs[RTC_SECONDS];
        if (actual != seconds && actual != seconds + 1) {
            fputs("brain-rtc: seconds readback did not match\n", stderr);
            return 1;
        }
    } else {
        uint64_t current = (uint64_t)regs[RTC_SECONDS] + CE_EPOCH_UTC;
        if (current < MIN_UNIX_SECONDS || current >= INT32_MAX) {
            fputs("brain-rtc: clock unset\n", stderr);
            return 1;
        }
        printf("%" PRIu64 "\n", current);
    }

    return 0;
}
