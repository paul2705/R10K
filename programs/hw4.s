start:	li	x1, 0x0
        li	x2, 0x1000
        li	x3, 0x0001
        li	x4, 0x0002
        li	x5, 0x0003
        li	x6, 0x0004
        li	x7, 0x0005
/*
  Property a: X-way superscalar processor meets the goal of getting an IPC greater than X-1.
  Solution: Use a loop containing independent instructions
*/
loop1:	addi x1, x1, 1                  # x1 = x1 + 1
        add	x3,	x3,	x3                  # x3 = x3 + x3
        add	x4, x4, x4	                # x4 = x4 + x4
        add	x5,	x5,	x5                  # x5 = x5 + x5
        add	x6, x6, x6	                # x6 = x6 + x6
        add	x7,	x7,	x7                  # x7 = x7 + x7
        bne	x1,	x2,	loop1               # branch if x1 != x2
/*
  Property b: Meets the expected IPC when executing a chain of dependent instructions.
  Solution: Use an array of dependent instructions
*/
Dep:    li	x1, 0x0
        li	x2, 0x1000
loop2:  addi x1, x1, 1                  # x1 = x1 + 1
        mul	x3,	x3,	x3                  # x3 = x3 * x3
        add	x4, x4, x3	                # x4 = x4 + x3
        mul	x5,	x5,	x4                  # x5 = x4 * x5
        mul	x3,	x3,	x5                  # x3 = x5 * x3
        add	x4, x4, x3	                # x4 = x4 + x3
        mul	x5,	x5,	x4                  # x5 = x5 * x4
        mul	x3,	x3,	x5                  # x3 = x3 * x5
        add	x4, x4, x3	                # x4 = x4 + x3
        mul	x5,	x5,	x4                  # x5 = x5 * x4
        bne	x1,	x2,	loop2               # branch if x1 != x2
/*
  Property c: Load-store queue can correctly handle back-to-back stores and loads to the same address.
  Solution: Use an array of instructions with load and store to the same address
*/
data = 0x1000
MEM:    li	x1, 0x0
        li	x2, 0x1000
loop3:  addi x1, x1, 1                  # x1 = x1 + 1
        li	x4, data
        lw	x2, 0(x4)
        sw  x3, 0(x4)
        lw	x2, 0(x4)
        sw  x3, 0(x4)
        lw	x4, 0(x4)
        sw  x5, 0(x4)
        lw	x4, 0(x4)
        sw  x5, 0(x4)
        sw  x7, 0(x4)
        lw	x5, 0(x4)
        lw  x7, 0(x4)
        bne	x1,	x2,	loop3               # branch if x1 != x2
        wfi
