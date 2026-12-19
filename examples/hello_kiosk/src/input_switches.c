/* Query supported Linux input switches and their current state. */
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <stdio.h>
#include <sys/ioctl.h>
#include <unistd.h>

static int query(int fd, unsigned long request, void *buffer)
{
    int rc;
    do {
        rc = ioctl(fd, request, buffer);
    } while (rc < 0 && errno == EINTR);
    return rc;
}

int main(int argc, char **argv)
{
    unsigned char supported[(SW_MAX / 8) + 1] = {0};
    unsigned char state[sizeof supported] = {0};
    if (argc != 2) return 2;
    int fd = open(argv[1], O_RDONLY | O_NONBLOCK);
    if (fd < 0) return 1;
    int rc = query(fd, EVIOCGBIT(EV_SW, sizeof supported), supported);
    if (rc >= 0) rc = query(fd, EVIOCGSW(sizeof state), state);
    close(fd);
    if (rc < 0) return 1;
    const unsigned int codes[] = {SW_LID, SW_TABLET_MODE};
    for (unsigned int i = 0; i < sizeof codes / sizeof codes[0]; ++i) {
        unsigned int code = codes[i];
        if (supported[code / 8] & (1u << (code % 8)))
            printf("%u %u\n", code, !!(state[code / 8] & (1u << (code % 8))));
    }
    return fflush(stdout) == EOF ? 1 : 0;
}
