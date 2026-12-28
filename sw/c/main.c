/* main.c - your program */
#include <stdio.h>
#include "fpga6502.h"

int main(void)
{
    unsigned char n = 0;

    printf("Hello from C on the FPGA 6502!\n");

    for (;;) {
        if (BUTTONS & 1)                /* S1 held: restart the count */
            n = 0;
        LEDS = n;
        printf("count = %3u   hex = ", n);
        uart_hex8(n);
        printf("   buttons = %u\n", BUTTONS & 3);
        ++n;
        delay_ms(250);
    }
    return 0;
}
