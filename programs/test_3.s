addi x6, x0, 1
addi x1, x0, 4
beq  x0, x0, LOOP
addi x6, x6, 1
addi x1, x0, 3
wfi
LOOP: mul x6, x6, x1
	  wfi
	
