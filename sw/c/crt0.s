; crt0.s - startup code: runs at reset, prepares C, calls main()
        .export   _init, _exit
        .export   __STARTUP__ : absolute = 1
        .import   _main
        .import   zerobss, copydata
        .import   __RAM_START__, __RAM_SIZE__, __STACKSIZE__
        .importzp sp

        .segment "STARTUP"
_init:  sei
        cld
        ldx #$FF
        txs                                  ; hardware stack at $01FF
        lda #<(__RAM_START__ + __RAM_SIZE__ + __STACKSIZE__)
        sta sp                               ; C stack grows down from the top of RAM
        lda #>(__RAM_START__ + __RAM_SIZE__ + __STACKSIZE__)
        sta sp+1
        jsr zerobss                          ; clear BSS
        jsr copydata                         ; copy initialised data from ROM to RAM
        jsr _main
_exit:  jmp _exit                            ; main() returned: stay here

nmi:
irq:    rti

        .segment "VECTORS"
        .word nmi, _init, irq
