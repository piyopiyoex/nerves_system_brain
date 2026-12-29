/*
 * Change the keyboard mode of a Linux virtual console.
 * SPDX-FileCopyrightText: 2026 nerves_system_brain contributors
 * SPDX-License-Identifier: Apache-2.0
 */
#include <errno.h>
#include <fcntl.h>
#include <linux/kd.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

static int query(int fd, unsigned long request, void *arg)
{
    int rc;
    do {
        rc = ioctl(fd, request, arg);
    } while (rc < 0 && errno == EINTR);
    return rc;
}

static int set_mode(int fd, int mode)
{
    int rc;
    do {
        rc = ioctl(fd, KDSKBMODE, mode);
    } while (rc < 0 && errno == EINTR);
    return rc;
}

int main(int argc, char **argv)
{
    const char *operation = argc > 1 ? argv[1] : "off";
    const char *tty = argc > 2 ? argv[2] : "/dev/tty1";
    int fd;
    int mode = 0;

    if (argc > 3 || (strcmp(operation, "off") != 0 && strcmp(operation, "on") != 0 &&
                     strcmp(operation, "get") != 0)) {
        fprintf(stderr, "usage: %s [off|on|get] [tty]\n", argv[0]);
        return 2;
    }

    fd = open(tty, O_RDWR | O_NOCTTY);
    if (fd < 0) {
        perror(tty);
        return 1;
    }
    if (strcmp(operation, "off") == 0 && set_mode(fd, K_OFF) < 0) {
        perror("KDSKBMODE off");
        close(fd);
        return 1;
    }
    if (strcmp(operation, "on") == 0 && set_mode(fd, K_UNICODE) < 0) {
        perror("KDSKBMODE on");
        close(fd);
        return 1;
    }
    if (query(fd, KDGKBMODE, &mode) < 0) {
        perror("KDGKBMODE");
        close(fd);
        return 1;
    }

    printf("%d\n", mode);
    close(fd);
    return fflush(stdout) == EOF ? 1 : 0;
}
