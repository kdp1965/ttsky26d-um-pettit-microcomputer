; Count on OUT 0 (uo_out[3:0]), a step every 0.1 s with a 10 MHz clock,
; and copy IN 0 (ui_in[3:0]) to OUT 1 (uo_out[7:4]).
        LDI 0
        ST R3               ; R3: the count
loop:   LD R3
        OUT 0
        IN 0
        OUT 1
        OUT 9               ; clear the timer
wait:   IN 11               ; bits 23:20 of it: 1 after 1,048,576 clocks
        BZ wait
        INC R3
        BR loop
