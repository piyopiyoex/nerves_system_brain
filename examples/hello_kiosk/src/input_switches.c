/* Query supported Linux input switches and their current state. */
#include <fcntl.h>
#include <linux/input.h>
#include <stdio.h>
#include <sys/ioctl.h>
#include <unistd.h>

int main(int argc, char **argv)
{
    unsigned char supported[(SW_MAX / 8) + 1] = {0};
    unsigned char state[sizeof supported] = {0};
    if (argc != 2) return 2;
    int fd = open(argv[1], O_RDONLY | O_NONBLOCK);
    if (fd < 0) return 1;
    int rc = ioctl(fd, EVIOCGBIT(EV_SW, sizeof supported), supported);
    if (rc >= 0) rc = ioctl(fd, EVIOCGSW(sizeof state), state);
    close(fd);
    if (rc < 0) return 1;
    for (unsigned int code = 0; code <= 1; ++code) {
        if (supported[code / 8] & (1u << (code % 8)))
            printf("%u %u\n", code, !!(state[code / 8] & (1u << (code % 8))));
    }
    return 0;
}
