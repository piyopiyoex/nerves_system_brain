// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: 2026 nerves_system_brain contributors

#define _GNU_SOURCE

#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

int main(int argc, char **argv)
{
    if (argc != 2) {
        fputs("Usage: brain-fsync-dir DIRECTORY\n", stderr);
        return 2;
    }

    int fd = open(argv[1], O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0) {
        perror("brain-fsync-dir: open");
        return 1;
    }

    int result = fsync(fd);
    if (result < 0)
        perror("brain-fsync-dir: fsync");

    close(fd);
    return result < 0 ? 1 : 0;
}
