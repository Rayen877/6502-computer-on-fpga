; delay.s - void __fastcall__ delay_ms(unsigned ms)
; Busy-wait loop. Build with -D CPU_HZ=<cpu clock in Hz>  (27000000 / CE_DIV in top.v)
        .export   _delay_ms
        .importzp tmp1, tmp2

.ifndef CPU_HZ
        CPU_HZ = 6750000
.endif
INNER   = 20
OUTER   = (CPU_HZ / 1000) / (INNER * 5 + 6)     ; inner loop ~5 cycles, outer ~6

        .segment "CODE"
_delay_ms:
        sta tmp1
        stx tmp2
@next:  lda tmp1
        ora tmp2
        beq @done
        ldx #OUTER
@o:     ldy #INNER
@i:     dey
        bne @i
        dex
        bne @o
        lda tmp1
        bne @d
        dec tmp2
@d:     dec tmp1
        jmp @next
@done:  rts
