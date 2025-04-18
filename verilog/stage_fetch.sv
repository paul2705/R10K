/////////////////////////////////////////////////////////////////////////
//                                                                     //
//   Modulename :  stage_fetch.sv                                      //
//                                                                     //
//  Description :  instruction fetch (IF) stage of the pipeline;       //
//                 fetch instruction, compute next PC location, and    //
//                 send them down the pipeline.                        //
//                                                                     //
/////////////////////////////////////////////////////////////////////////

`include "sys_defs.svh"

module stage_fetch (
    input           clock,          // system clock
    input           reset,          // system reset
    input [`N-1:0] fetch_dispatch_enable,
    input [`N-1:0]           fetch_valid,       // only go to next PC when true
    input [`N-1:0]           fetch_stall,
	input [`N_BIT-1:0]       fetch_head,
	input [`N_BIT:0]		 fetch_count,
    input [`N-1:0]           dispatch_todo,

    input                    take_branch,    // taken-branch signal
    input ADDR               branch_target,  // target pc: use if take_branch is TRUE
	input [`ROB_ENTRY_BIT:0] branch_shadow_index,

    input mem_access_interupt,

    input MEM_BLOCK Imem_data,      // data coming back from Instruction memory

    // tags from memory
    input MEM_TAG   Imem2proc_transaction_tag, // Should be zero unless there is a response
    input MEM_TAG   Imem2proc_data_tag,

    output MEM_COMMAND   Imem_command, // Command sent to memory
    output ADDR          Imem_addr, // address sent to Instruction memory

    output FETCH_DISPATCH_PACKET [`N-1:0] fetch_packet
);

    ADDR      [`N-1:0] PC_reg_list; // PC we are currently fetching
    ADDR      [`N-1:0] next_PC_reg_list; // PC we are currently fetching
    ADDR               PC_reg; // PC we are currently fetching
    ADDR               next_PC_reg; // PC we are currently fetching
    MEM_BLOCK [`N-1:0] icache_out;
    logic     [`N-1:0] icache_valid;
	logic              icache_prefetch_valid;

    logic     [`N-1:0] valid_out;
    logic     [`N-1:0] fetch_valid_q;

	// INST fetched_inst;

    icache icache_0 (
        // inputs
        .clock                      (clock),
        .reset                      (reset),
        .Imem2proc_transaction_tag  (Imem2proc_transaction_tag),
        .Imem2proc_data             (Imem_data),
        .Imem2proc_data_tag         (Imem2proc_data_tag),
        .proc2Icache_addr           (PC_reg_list),
        .take_branch                (take_branch),
	    .branch_target              (branch_target),
        .mem_access_interupt        (mem_access_interupt),
		//.proc2Icache_prefetch_addr  (prefetch_PC_reg),
        // outputs
        .proc2Imem_command          (Imem_command),
        .proc2Imem_addr             (Imem_addr),
        .Icache_data_out            (icache_out), // Data is mem[proc2Icache_addr]
        .Icache_valid_out           (icache_valid), // When valid is high
		.Icache_prefetch_valid_out  (icache_prefetch_valid)
    );

	logic [`N-1:0] has_dest_reg;
    //logic [`N_BIT:0] count_inst;
	ADDR count_inst;
    generate
        for (genvar i = 0; i < `N; ++i) begin
            assign fetch_packet[i].dest_reg_idx = (has_dest_reg[i]) ? fetch_packet[i].inst.r.rd : `ZERO_REG;

            decoder inst_decode (
                    .inst(fetch_packet[i].inst),
                    .valid(valid_out[i]),

                    .opa_select(fetch_packet[i].opa_select),
                    .opb_select(fetch_packet[i].opb_select),

                    .alu_func(fetch_packet[i].alu_func),
                    .has_dest(has_dest_reg[i]),
                    .mult(fetch_packet[i].mult),
                    .rd_mem(fetch_packet[i].rd_mem),
                    .wr_mem(fetch_packet[i].wr_mem),
                    .cond_branch(fetch_packet[i].cond_branch),
                    .uncond_branch(fetch_packet[i].uncond_branch),
                    .halt(fetch_packet[i].halt),
                    .illegal(fetch_packet[i].illegal)
            );

            always_comb begin
                // $display("Fetch data: NPC: %h, opa_select: %b, opb_select: %b, halt: %b", fetch_packet.NPC, fetch_packet.opa_select, fetch_packet.opb_select, fetch_packet.halt);
                fetch_packet[i].rs1_valid = 0;
                fetch_packet[i].rs2_valid = 0;
                case (fetch_packet[i].opb_select) 
                    OPB_IS_RS2: begin
                        fetch_packet[i].rs1_valid = 1; fetch_packet[i].rs2_valid = 1;
                        end
                    OPB_IS_I_IMM: begin
                        fetch_packet[i].rs1_valid = 1; fetch_packet[i].rs2_valid = 0;
                        end
                    OPB_IS_S_IMM: begin
                        fetch_packet[i].rs1_valid = 1; fetch_packet[i].rs2_valid = 1;
                        end
                    OPB_IS_B_IMM: begin
                        fetch_packet[i].rs1_valid = 1; fetch_packet[i].rs2_valid = 1;
                        end
                    OPB_IS_U_IMM: begin
                        fetch_packet[i].rs1_valid = 0; fetch_packet[i].rs2_valid = 0;
                        end
                    OPB_IS_J_IMM: begin
                        fetch_packet[i].rs1_valid = 0; fetch_packet[i].rs2_valid = 0;
                        end
                    default: begin
                        fetch_packet[i].rs1_valid = 0; fetch_packet[i].rs2_valid = 0;
                        end
                endcase
            end

            // Keep if valid until it gets valid data out
            always_ff @(posedge clock) begin
                if (reset) begin
                    fetch_valid_q[i] <= 1'b0;
                end else begin
                    fetch_valid_q[i] <= fetch_valid[i] || fetch_stall[i] || (fetch_valid_q[i] && !valid_out[i]);
                end
            end

            // assign valid_out[i] = icache_valid[i] && fetch_valid_q[i];
            assign valid_out[i] = icache_valid[i] && fetch_valid_q[i] && !fetch_stall[i];

            // index into the word (32-bits) of memory that matches this instruction
            //assign fetch_packet[i].inst = valid_out[i] ? icache_out[i].word_level[PC_reg_list[i][2]] : `NOP;
            assign fetch_packet[i].inst = valid_out[i] ? icache_out[i].word_level[PC_reg_list[i][2]] : `NOP;
            
            assign fetch_packet[i].PC  = PC_reg_list[i];
            assign fetch_packet[i].NPC = PC_reg_list[i] + 4; // pass PC+4 down pipeline w/instruction

            assign fetch_packet[i].valid            = (i < count_inst) && valid_out[i] && !fetch_packet[i].illegal;
            assign fetch_packet[i].pred_take_branch = take_branch;
			assign fetch_packet[i].pred_valid       = fetch_packet[i].valid && (fetch_packet[i].cond_branch || fetch_packet[i].uncond_branch) && fetch_packet[i].inst.r.opcode != `RV32_JALR_OP;
			assign fetch_packet[i].shadow_index     = branch_shadow_index;
        end
    endgenerate

    logic [`N_BIT:0] num_to_fetch;
    always_comb begin
        for (int i = 0; i < `N; ++i) begin
            if (dispatch_todo[(fetch_head+i)%`N] === 0) begin
                break;
            end
            num_to_fetch = num_to_fetch + 1; 
        end
    end
    
    // branch_predictor 

    logic [`N_BIT:0] fetch_branch_flag;
    always_comb begin
        count_inst           = 0;
        fetch_branch_flag    = 0;
        for (int i = 0; i < $countones(fetch_dispatch_enable); ++i) begin
            if (i >= `N) begin
				break;
			end
            if (valid_out[i] && !fetch_stall[i]) begin
                fetch_branch_flag += (fetch_packet[i].cond_branch || fetch_packet[i].uncond_branch ? 1:0);
                if (fetch_branch_flag >= 2) begin
                    break;
                end
                count_inst = count_inst + 1;
            end else begin
				break;
			end
        end
    end

    always_comb begin
		// $display("Time: %d, take_branch: %b, branch_target: %h, PC_reg: %h", $time, take_branch, branch_target, PC_reg);
        next_PC_reg_list     = PC_reg_list;
        next_PC_reg          = PC_reg;
        if (take_branch) begin
            next_PC_reg = branch_target;
        end else begin
            next_PC_reg = next_PC_reg + 4*count_inst;
        end
        for (int i = 0; i < `N; ++i) begin
			next_PC_reg_list[i] = next_PC_reg + 4*i;
        end
    end

    always_ff @(posedge clock) begin
        //$monitor("@@@@@@@ fetch_dispatch_reg.PC: %d, valid_out: %b, take_branch: %b, icache_valid: %b, fetch_valid_q: %b", PC_reg, valid_out, take_branch, icache_valid, fetch_valid_q);
        //$monitor("@@@@@@@ Imem2proc_transaction_tag: %d, Imem_data: %d, Imem2proc_data_tag: %d", Imem2proc_transaction_tag, Imem_data, Imem2proc_data_tag);

        if (reset) begin
            // $display("Fetch data: valid_out: %b, clock: %b, PC_reg: %b, dest_reg_idx:%b", valid_out, clock, PC_reg, fetch_packet[0].dest_reg_idx);
            PC_reg          <= '0;             // initial PC value is 0 (the memory address where our program starts)
            for (int i = 0; i < `N; ++i) begin
                PC_reg_list[i % `N] <= 4*i;
            end
        end else begin
            PC_reg          <= next_PC_reg;
            PC_reg_list     <= next_PC_reg_list;
        end
    end


    

    // always_comb begin
    //     //$display("Fetch data: valid_out: %b, clock: %b, PC_reg: %b, dest_reg_idx:%b", valid_out, clock, PC_reg, fetch_packet[0].dest_reg_idx);
	// 	// $display("Fetch data: clock: %b, PC_reg: %b, icache_prefetch_valid: %b", clock, PC_reg, icache_prefetch_valid);
    // end

endmodule // stage_if
