/* fpga6502.h - hardware of the FPGA 6502 SoC */
#ifndef FPGA6502_H
#define FPGA6502_H

#define LEDS        (*(volatile unsigned char *)0x4000)  /* write: bits 5..0 = LED0..5 (1 = on) */
#define UART_TX     (*(volatile unsigned char *)0x4001)  /* write a byte to send it             */
#define UART_STATUS (*(volatile unsigned char *)0x4002)  /* bit 7 = UART busy                   */
#define BUTTONS     (*(volatile unsigned char *)0x4003)  /* bit0 = S1, bit1 = S2 (1 = pressed)  */

void uart_putc(char c);
void uart_puts(const char *s);          /* no newline added */
void uart_hex8(unsigned char v);        /* prints 2 hex digits */
void __fastcall__ delay_ms(unsigned ms);

#endif
