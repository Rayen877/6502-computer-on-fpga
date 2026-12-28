/* hal.c - UART output and the write() hook that makes printf() work */
#include <unistd.h>
#include "fpga6502.h"

void uart_putc(char c)
{
    while (UART_STATUS & 0x80)
        ;                               /* wait while the UART is busy */
    UART_TX = c;
}

void uart_puts(const char *s)
{
    while (*s)
        uart_putc(*s++);
}

void uart_hex8(unsigned char v)
{
    static const char digits[] = "0123456789ABCDEF";
    uart_putc(digits[v >> 4]);
    uart_putc(digits[v & 15]);
}

/* printf(), puts(), putchar() end up here (file 1 = stdout) */
int __fastcall__ write(int fd, const void *buf, unsigned count)
{
    const char *p = (const char *)buf;
    unsigned i;
    (void)fd;
    for (i = 0; i < count; ++i) {
        if (p[i] == '\n')
            uart_putc('\r');            /* terminals want CR+LF */
        uart_putc(p[i]);
    }
    return (int)count;
}
