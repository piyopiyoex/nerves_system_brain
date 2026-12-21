#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/syscall.h>
#include <unistd.h>

static int append_param(char *params, size_t size, const char *value, int first)
{
    size_t used = strlen(params);
    size_t len = strlen(value);
    size_t separator = first ? 0 : 1;

    if (used + separator + len + 1 > size) {
        fprintf(stderr, "module parameters too long\n");
        return -1;
    }

    if (separator) {
        params[used++] = ' ';
    }
    memcpy(params + used, value, len + 1);
    return 0;
}

int main(int argc, char **argv)
{
    char params[1024] = "";
    int fd;
    int i;

    if (argc < 2) {
        fprintf(stderr, "usage: ldmod file.ko [param=value ...]\n");
        return 1;
    }

    fd = open(argv[1], O_RDONLY | O_CLOEXEC);
    if (fd < 0) {
        perror("open module");
        return 1;
    }

    for (i = 2; i < argc; i++) {
        if (append_param(params, sizeof(params), argv[i], i == 2) < 0) {
            close(fd);
            return 1;
        }
    }

    if (syscall(SYS_finit_module, fd, params, 0) < 0) {
        int saved_errno = errno;
        close(fd);
        errno = saved_errno;
        perror("finit_module");
        return 2;
    }

    close(fd);
    return 0;
}
