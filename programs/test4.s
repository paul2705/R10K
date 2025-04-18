addi x6, x0, 1
addi x1, x0, 3
beq  x0, x0, LOOP1
beq  x0, x0, LOOP2
beq  x0, x0, LOOP3
beq  x0, x0, LOOP4
beq  x0, x0, LOOP5
beq  x0, x0, LOOP6
addi x6, x6, 1
addi x1, x0, 3
wfi
LOOP1: mul x6, x6, x1
	   wfi
LOOP2: mul x6, x6, x1
	  wfi
LOOP3: mul x6, x6, x1
	  wfi
LOOP4: mul x6, x6, x1
	  wfi
LOOP5: mul x6, x6, x1
	  wfi
LOOP6: mul x6, x6, x1
	  wfi
	