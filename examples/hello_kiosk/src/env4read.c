/* env4read <bus> — probe the M5Stack ENV units once and print raw bytes of whatever answers.
 *   ENV II  = SHT30 @0x44 + BMP280  @0x76
 *   ENV III = SHT30 @0x44 + QMP6988 @0x70 (0x56 is the chip's other address)
 *   ENV IV  = SHT40 @0x44 + BMP280  @0x76
 * Every call probes from scratch (no state), so swapping the unit on the Grove cable is followed by the next call.
 * The values are converted in Elixir (HelloKioskBrain.Env4); this tool only does the I2C traffic that
 * needs ioctl(I2C_RDWR) and the waits between a command and its read.
 *
 * Output (one line per chip that answered, hex without spaces):
 *   sht  <6 bytes: T msb, T lsb, crc, RH msb, RH lsb, crc>      SHT40 (command 0xFD)
 *   sht3 <6 bytes, same layout>                                SHT30 (command 0x2400)
 *   bmp  <id 1 byte> <calib 24 bytes from 0x88> <raw 6 bytes from 0xF7>
 *   qmp  <id 1 byte> <calib 25 bytes from 0xA0> <raw 6 bytes from 0xF7>
 * A chip that does not answer prints "<name> err <errno text>".
 * Exit 0 if at least one chip answered, 1 if none, 2 on usage / open error.
 *
 * SHT40: command 0xFD (high precision, no heater) needs up to 8.3 ms before the read -> wait 10 ms.
 * SHT30: tried only when the SHT40 command got no valid reply (an SHT30 answers the read after 0xFD with
 *        "000081ffffff", so the CRC of both words is checked here). 0x2400 (high repeatability, no clock stretching)
 *        needs up to 15 ms -> wait 20 ms.
 * BMP280: sleeps after power-up. Each call starts one forced measurement (temperature x2, pressure x16,
 *         filter off; up to 43.2 ms) and waits 50 ms.
 * QMP6988: tried only when no BMP280 answered. Set up the way M5Unit-ENV does (IIR filter 4, temperature x1,
 *          pressure x8, normal mode) and wait 50 ms. The calibration bytes are read one at a time, as there.
 * Build: arm-linux-gcc -static -Os -o priv/bin/env4read src/env4read.c */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <limits.h>
#include <sys/ioctl.h>
#include <linux/i2c.h>
#include <linux/i2c-dev.h>

static int xfer(int fd, int addr, unsigned char *w, int wn, unsigned char *r, int rn)
{
	struct i2c_msg m[2];
	struct i2c_rdwr_ioctl_data io;
	int ret;
	int n = 0;

	if (wn > 0) {
		m[n].addr = addr; m[n].flags = 0; m[n].len = wn; m[n].buf = w; n++;
	}
	if (rn > 0) {
		m[n].addr = addr; m[n].flags = I2C_M_RD; m[n].len = rn; m[n].buf = r; n++;
	}
	io.msgs = m;
	io.nmsgs = n;
	ret = ioctl(fd, I2C_RDWR, &io);
	if (ret != n) {
		if (ret >= 0)
			errno = EIO;
		return -1;
	}
	return 0;
}

static void hex(const unsigned char *b, int n)
{
	for (int i = 0; i < n; i++)
		printf("%02x", b[i]);
}

/* CRC-8 (poly 0x31, init 0xFF) over the two words of an SHT reply */
static int sht_crc_ok(const unsigned char *b)
{
	for (int k = 0; k < 6; k += 3) {
		unsigned char c = 0xFF;

		for (int i = 0; i < 2; i++) {
			c ^= b[k + i];
			for (int j = 0; j < 8; j++)
				c = (c & 0x80) ? (c << 1) ^ 0x31 : c << 1;
		}
		if (c != b[k + 2])
			return 0;
	}
	return 1;
}

static int qmp(int fd, int addr)
{
	unsigned char w[2], id, cal[25], raw[6];

	w[0] = 0xD1;
	if (xfer(fd, addr, w, 1, &id, 1) < 0)
		return -1;
	if (id != 0x5c) {
		errno = ENODEV;
		return -1;
	}
	for (int i = 0; i < 25; i++) {
		w[0] = 0xA0 + i;
		if (xfer(fd, addr, w, 1, &cal[i], 1) < 0)
			return -1;
	}
	if ((w[0] = 0xF1, w[1] = 0x02, xfer(fd, addr, w, 2, 0, 0)) < 0 ||
	    (w[0] = 0xF4, w[1] = 0x33, xfer(fd, addr, w, 2, 0, 0)) < 0 ||
	    (usleep(50000), w[0] = 0xF7, xfer(fd, addr, w, 1, raw, 6)) < 0)
		return -1;
	printf("qmp ");
	hex(&id, 1);
	printf(" ");
	hex(cal, 25);
	printf(" ");
	hex(raw, 6);
	printf("\n");
	return 0;
}

int main(int argc, char **argv)
{
	char path[32];
	char *end;
	unsigned char w[2], sht[6], id, cal[24], raw[6];
	long bus;
	int fd, ok = 0;

	if (argc != 2) {
		fprintf(stderr, "usage: env4read <bus>\n");
		return 2;
	}
	errno = 0;
	bus = strtol(argv[1], &end, 10);
	if (errno || end == argv[1] || *end != '\0' || bus < 0 || bus > INT_MAX) {
		fprintf(stderr, "invalid I2C bus number: %s\n", argv[1]);
		return 2;
	}
	if (snprintf(path, sizeof path, "/dev/i2c-%ld", bus) >= (int)sizeof path) {
		fprintf(stderr, "I2C bus path is too long\n");
		return 2;
	}
	fd = open(path, O_RDWR);
	if (fd < 0) {
		printf("open err %s\n", strerror(errno));
		return 2;
	}

	w[0] = 0xFD;
	if (xfer(fd, 0x44, w, 1, 0, 0) == 0 && (usleep(10000), xfer(fd, 0x44, 0, 0, sht, 6)) == 0 &&
	    sht_crc_ok(sht)) {
		printf("sht ");
		hex(sht, 6);
		printf("\n");
		ok = 1;
	} else if ((w[0] = 0x24, w[1] = 0x00, xfer(fd, 0x44, w, 2, 0, 0)) == 0 &&
		   (usleep(20000), xfer(fd, 0x44, 0, 0, sht, 6)) == 0 &&
		   sht_crc_ok(sht)) {
		printf("sht3 ");
		hex(sht, 6);
		printf("\n");
		ok = 1;
	} else {
		errno = errno ? errno : EIO;
		printf("sht err %s\n", strerror(errno));
	}

	w[0] = 0xD0;
	if (xfer(fd, 0x76, w, 1, &id, 1) == 0 && id == 0x58 &&
	    (w[0] = 0x88, xfer(fd, 0x76, w, 1, cal, 24)) == 0 &&
	    (w[0] = 0xF5, w[1] = 0x00, xfer(fd, 0x76, w, 2, 0, 0)) == 0 &&
	    (w[0] = 0xF4, w[1] = 0x55, xfer(fd, 0x76, w, 2, 0, 0)) == 0 &&
	    (usleep(50000), w[0] = 0xF7, xfer(fd, 0x76, w, 1, raw, 6)) == 0) {
		printf("bmp ");
		hex(&id, 1);
		printf(" ");
		hex(cal, 24);
		printf(" ");
		hex(raw, 6);
		printf("\n");
		ok = 1;
	} else if (qmp(fd, 0x70) == 0 || qmp(fd, 0x56) == 0) {
		ok = 1;
	} else {
		printf("bmp err %s\n", strerror(errno));
	}

	close(fd);
	return ok ? 0 : 1;
}
