; Count on OUT 0 (uo_out[3:0]), a step about every 0.09 s with a 10 MHz clock,
; and copy IN 0 (ui_in[3:0]) to OUT 1 (uo_out[7:4]).
        LDI 0
        ST R3               ; R3: the count
loop:   LD R3
        OUT 0
        IN 0
        OUT 1
        CALL delay
        INC R3
        BR loop

        .page
delay:  LDI 0               ; about 8750 words
        ST R0
        ST R1
        ST R2
d1:     DEC R0
        BNZ d1
        DEC R1
        BNZ d1
        DEC R2
        BNZ d1
        RET
