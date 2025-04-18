/////////////////////////////////////////////////////////////////////////
//                                                                     //
//   Modulename :  FU.sv                                               //
//                                                                     //
//  Description :  instruction execute (EX) stage of the pipeline;     //
//                 given the instruction command code CMD, select the  //
//                 proper input A and B for the ALU, compute the       //
//                 result, and compute the condition for branches, and //
//                 pass all the results down the pipeline.             //
//                                                                     //
/////////////////////////////////////////////////////////////////////////

`include "sys_defs.svh"
`include "ISA.svh"

// ALU: computes the result of FUNC applied with operands A and B
// This module is purely combinational
module alu (
    input DATA     opa,
    input DATA     opb,
    input ALU_FUNC alu_func,

    output DATA result
);

    always_comb begin
        case (alu_func)
            ALU_ADD:  result = opa + opb;
            ALU_SUB:  result = opa - opb;
            ALU_AND:  result = opa & opb;
            ALU_SLT:  result = signed'(opa) < signed'(opb);
            ALU_SLTU: result = opa < opb;
            ALU_OR:   result = opa | opb;
            ALU_XOR:  result = opa ^ opb;
            ALU_SRL:  result = opa >> opb[4:0];
            ALU_SLL:  result = opa << opb[4:0];
            ALU_SRA:  result = signed'(opa) >>> opb[4:0]; // arithmetic from logical shift
            // here to prevent latches:
            default:  result = 32'hfacebeec;
        endcase
    end

endmodule // alu

// Conditional branch module: compute whether to take conditional branches
// This module is purely combinational
module conditional_branch (
    input DATA  rs1,
    input DATA  rs2,
    input [2:0] func, // Which branch condition to check

    output logic take // True/False condition result
);

    always_comb begin
        case (func)
            3'b000:  take = signed'(rs1) == signed'(rs2); // BEQ
            3'b001:  take = signed'(rs1) != signed'(rs2); // BNE
            3'b100:  take = signed'(rs1) <  signed'(rs2); // BLT
            3'b101:  take = signed'(rs1) >= signed'(rs2); // BGE
            3'b110:  take = rs1 < rs2;                    // BLTU
            3'b111:  take = rs1 >= rs2;                   // BGEU
            default: take = `FALSE;
        endcase
    end

endmodule // conditional_branch

module mult_no_pipeline (
    input clock, reset, start,
    input DATA rs1, rs2,
    input MULT_FUNC func,

    output DATA  result,
    output logic done
);

    logic [63:0] mcand, mplier, product;

    assign product = mcand * mplier;

    // Sign-extend the multiplier inputs based on the operation
    always_comb begin
        case (func)
            M_MUL, M_MULH, M_MULHSU: mcand = {{(32){rs1[31]}}, rs1};
            default:                 mcand = {32'b0, rs1};
        endcase
        case (func)
            M_MUL, M_MULH: mplier = {{(32){rs2[31]}}, rs2};
            default:       mplier = {32'b0, rs2};
        endcase
    end

    // Use the high or low bits of the product based on the output func
    assign result = (func == M_MUL) ? product[31:0] : product[63:32];

endmodule


module FU (
	input clock,
	input reset,
    input ISSUE_EXECUTION_PACKET [`N-1:0] rf_packet,

    input                        mispredict_branch_enable,
    input [`MASK_BIT-1:0]        target_branch_mask,
    output logic [`MASK_BIT-1:0] clear_branch_mask,
    input [`ROB_ENTRY_BIT-1:0]   branch_rob_index,
    input [`ROB_ENTRY_BIT-1:0]   rob_head,

    input                 resolve_branch_enable,
    input [`MASK_BIT-1:0] resolve_branch_mask,

    output EXECUTION_COMPLETE_PACKET [`N-1:0] execute_packet,

    input MEM_TAG   Dmem2proc_transaction_tag, // Should be zero unless there is a response
    input MEM_BLOCK Dmem2proc_data,
    input MEM_TAG   Dmem2proc_data_tag,

    // Dispatch
    input [`N-1:0]                       pass_dispatch_enable,						
	input [`N-1:0]                       pass_dispatch_todo,							
	input FETCH_DISPATCH_PACKET [`N-1:0] pass_dispatch_inst,							
	input [`N_BIT-1:0]                   pass_dispatch_head,
	input [`N_BIT-1:0]                   pass_dispatch_tail,
	input [`N_BIT:0]		             pass_dispatch_count,
    input [`ROB_ENTRY_BIT-1:0]           pass_dispatch_rob_index,
    output logic [`N-1:0]                pass_dispatch_valid,

    output MEM_COMMAND   pass_Dmem_command,   // The memory command
    output MEM_SIZE      pass_Dmem_size,      // Size of data to read or write
    output ADDR          pass_Dmem_addr,      // Address sent to Data memory
    output MEM_BLOCK     pass_Dmem_store_data, // Data sent to Data memory
    output logic         pass_to_mem_lsq_valid,

    input [`SQ_ENTRY_BIT-1:0]   pass_branch_lsq_index,

    output  logic  [`SQ_ENTRY_BIT-1:0] pass_tail,

    input          sq_retire_enable,
    output logic [`ROB_ENTRY_BIT-1:0] sq_head_rob_index,
    output logic sq_empty,
    output logic [`LQ_ENTRY_BIT:0] lq_empty_num,
    output logic [`N_BIT:0] count_output_packet
);


	EXECUTION_COMPLETE_PACKET execute_end_queue [`ROB_SZ];
    EXECUTION_COMPLETE_PACKET next_execute_end_queue [`ROB_SZ];

    // EXECUTION_COMPLETE_PACKET execute_end_queue [`LSQ_SZ];
    // EXECUTION_COMPLETE_PACKET next_execute_end_queue [`LSQ_SZ];

    EXECUTION_COMPLETE_PACKET [`N+`N-1:0] tmp_execute_packet;

    logic [`N-1:0]                  mult_done;
    ISSUE_EXECUTION_PACKET [`N-1:0] mult_packet;

    // logic [`LSQ_ENTRY_BIT-1:0] count_i;
    logic [`ROB_ENTRY_BIT-1:0] count_i;

    //////////////////////////////////////////////////
    //                                              //
    //                 Store Quene                  //
    //                                              //
    //////////////////////////////////////////////////

    EXECUTION_COMPLETE_PACKET sq_retire_packet;
    EXECUTION_COMPLETE_PACKET [`N-1:0] lq_output_packet;
    LSQ lsq_0 (
        .clock(clock),
        .reset(reset),
        .Dmem2proc_transaction_tag(Dmem2proc_transaction_tag), // Should be zero unless there is a response
        .Dmem2proc_data(Dmem2proc_data),
        .Dmem2proc_data_tag(Dmem2proc_data_tag),

        .dispatch_enable                       (pass_dispatch_enable),
        .dispatch_todo                         (pass_dispatch_todo),
        .dispatch_inst                         (pass_dispatch_inst),
        .dispatch_head                         (pass_dispatch_head),
        .dispatch_tail                         (pass_dispatch_tail),
        .dispatch_count                        (pass_dispatch_count),
        .dispatch_rob_index                    (pass_dispatch_rob_index),
        .dispatch_valid                        (pass_dispatch_valid),

        .Dmem_command                          (pass_Dmem_command),
        .Dmem_size                             (pass_Dmem_size),
        .Dmem_addr                             (pass_Dmem_addr),
        .Dmem_store_data                       (pass_Dmem_store_data),
        .to_mem_lsq_valid                      (pass_sq_to_mem_lsq_valid),

        .sq_retire_enable                      (sq_retire_enable),
        .retire_packet                         (sq_retire_packet),

        .complete_execute_packet               (tmp_execute_packet),

        .mispredict_branch_enable              (mispredict_branch_enable),
        .branch_lsq_index                      (pass_branch_lsq_index),
        .target_branch_mask                    (target_branch_mask),
        .branch_rob_index                      (branch_rob_index),
        .rob_head                              (rob_head),

        .resolve_branch_enable                 (resolve_branch_enable),
        .resolve_branch_mask                   (resolve_branch_mask),		 

        .lq_output_packet                      (lq_output_packet),

        .tail                                  (pass_tail),
        .empty                                 (sq_empty),
        .sq_head_rob_index                     (sq_head_rob_index),
        .lq_empty_num                           (lq_empty_num)
    );

    always_comb begin
        next_execute_end_queue = execute_end_queue;
        execute_packet         = '0;
        clear_branch_mask      = '0;
		count_output_packet    = 0;

		for (int i = 0; i < `ROB_SZ; ++i) begin
            if (execute_end_queue[i].valid) begin
                if (count_output_packet >= `N) begin
                    break;
                end
                execute_packet[count_output_packet] = execute_end_queue[i];
                next_execute_end_queue[i].valid = 0;
				count_output_packet = count_output_packet + 1;
            end
        end

        count_i = 0;
        if (pass_sq_to_mem_lsq_valid) begin
            if (count_output_packet < `N) begin
                execute_packet[count_output_packet] = sq_retire_packet;
                count_output_packet                 = count_output_packet + 1;
            end else begin
                for (int i = 0; i < `ROB_SZ; i++) begin
                    if (!next_execute_end_queue[i].valid) begin
                        next_execute_end_queue[i] = sq_retire_packet;
                        count_i = i + 1;
                        break;
                    end
                end
            end
        end
        
        for (int i = 0; i < `N; ++i) begin
            if (lq_output_packet[i].valid) begin
                if (count_output_packet < `N) begin
                    execute_packet[count_output_packet] = lq_output_packet[i];
                    count_output_packet                 = count_output_packet + 1;
                end else begin
                    for (int j = 0; j < `ROB_SZ; j++) begin
                        if (j >= count_i && !next_execute_end_queue[j].valid) begin
                            next_execute_end_queue[j] = lq_output_packet[i];
                            count_i = j + 1;
                            break;
                        end
                    end
                end
            end
        end

        for (int i = 0; i < `N; ++i) begin
            if(tmp_execute_packet[i].valid && !tmp_execute_packet[i].issue_packet.decoded_inst.rd_mem && !tmp_execute_packet[i].issue_packet.decoded_inst.wr_mem) begin
                for (int j = 0; j < `ROB_SZ; j++) begin
                    if (j >= count_i && !next_execute_end_queue[j].valid) begin
                        next_execute_end_queue[j] = tmp_execute_packet[i];
                        count_i                   = j + 1;
                        break;
                    end
                end
            end
        end

        for (int i = `N; i < (`N + `N); ++i) begin
            if(tmp_execute_packet[i].valid && !tmp_execute_packet[i].issue_packet.decoded_inst.rd_mem && !tmp_execute_packet[i].issue_packet.decoded_inst.wr_mem) begin
				if (count_output_packet < `N) begin
                    execute_packet[count_output_packet] = tmp_execute_packet[i];
					count_output_packet                 = count_output_packet + 1;
                end else begin
                    for (int j = 0; j < `ROB_SZ; j++) begin
                        if (j >= count_i && !next_execute_end_queue[j].valid) begin
                            next_execute_end_queue[j] = tmp_execute_packet[i];
                            count_i                   = j + 1;
                            break;
                        end
                    end
                end
            end
        end

        // BRANCH RESOLVE
        if(resolve_branch_enable) begin
            for (int i = 0; i < `ROB_SZ; ++i) begin
                if (next_execute_end_queue[i].valid && (next_execute_end_queue[i].issue_packet.branch_mask&resolve_branch_mask) !== 0) begin
                    next_execute_end_queue[i].issue_packet.branch_mask = next_execute_end_queue[i].issue_packet.branch_mask & (~resolve_branch_mask);
                end
            end
        end

        if (mispredict_branch_enable) begin
            for (int i = 0; i < `ROB_SZ; ++i) begin
                if (next_execute_end_queue[i].valid && (next_execute_end_queue[i].issue_packet.branch_mask&target_branch_mask) !== 0) begin
                    next_execute_end_queue[i].valid = 0;
                    clear_branch_mask |= next_execute_end_queue[i].issue_packet.target_mask;
                end
            end
        end
    end

    DATA  [`N-1:0] alu_result, opa_mux_out, opb_mux_out;
	DATA  [`N-1:0] mult_result;
    logic [`N-1:0] take_conditional;

    // always_comb begin
    //     ("FU data: count: %d;;; tmp_execute_packet.valid: %b, tmp_execute_packet.alu_result: %d, opa_mux_out: %d, opb_mux_out: %d, rf_packet.rs1_value: %d, rf_packet.valid: %b", count, tmp_execute_packet[0].valid, tmp_execute_packet[0].alu_result, opa_mux_out, opb_mux_out, rf_packet.rs1_value, rf_packet.valid);
    // end

	always_ff @(posedge clock) begin
		if (reset) begin
			execute_end_queue <= '{default: 0};
		end else begin
            execute_end_queue <= next_execute_end_queue;
		end
	end

    generate
		for (genvar i = 0; i < `N; ++i) begin
			//Pass-throughs
			assign tmp_execute_packet[i].issue_packet = rf_packet[i].issue_packet;
			assign tmp_execute_packet[i].valid        = rf_packet[i].valid && !rf_packet[i].issue_packet.decoded_inst.mult;
			// Send rf_packet.rs2_value to the mem stage as the data for a store
			assign tmp_execute_packet[i].rs2_value    = rf_packet[i].rs2_value;
			// Break out the signed/unsigned bit and memory read/write size
			assign tmp_execute_packet[i].rd_unsigned  = rf_packet[i].issue_packet.decoded_inst.inst.r.funct3[2]; // 1 if unsigned, 0 if signed
			assign tmp_execute_packet[i].mem_size     = MEM_SIZE'(rf_packet[i].issue_packet.decoded_inst.inst.r.funct3[1:0]);
			// Ultimate "take branch" signal:
			// unconditional, or conditional and the condition is true
			assign tmp_execute_packet[i].take_branch  = rf_packet[i].issue_packet.decoded_inst.uncond_branch || (rf_packet[i].issue_packet.decoded_inst.cond_branch && take_conditional[i]);
			// We split the alu and mult here since they will be split in the final project
			assign tmp_execute_packet[i].alu_result   = alu_result[i]; // rf_packet
			assign tmp_execute_packet[i].rob_index    = rf_packet[i].issue_packet.rob_index;
		end
	endgenerate

	generate
		for (genvar i = 0; i < `N; ++i) begin
			//Pass-throughs
			assign tmp_execute_packet[`N+i].issue_packet = mult_packet[i].issue_packet;
			assign tmp_execute_packet[`N+i].valid        = mult_packet[i].valid && mult_packet[i].issue_packet.decoded_inst.mult && mult_done[i];
			
			assign tmp_execute_packet[`N+i].rs2_value    = mult_packet[i].rs2_value;

			assign tmp_execute_packet[`N+i].rd_unsigned  = mult_packet[i].issue_packet.decoded_inst.inst.r.funct3[2]; // 1 if unsigned, 0 if signed
			assign tmp_execute_packet[`N+i].mem_size     = MEM_SIZE'(mult_packet[i].issue_packet.decoded_inst.inst.r.funct3[1:0]);
			assign tmp_execute_packet[`N+i].take_branch  = 0;
			assign tmp_execute_packet[`N+i].alu_result   = mult_result[i]; // mult_packet
			assign tmp_execute_packet[`N+i].rob_index    = mult_packet[i].issue_packet.rob_index;
		end
	endgenerate

	generate
        for (genvar i = 0; i < `N; ++i) begin
			// ALU opA mux
			always_comb begin
				case (rf_packet[i].issue_packet.decoded_inst.opa_select)
					OPA_IS_RS1:  opa_mux_out[i] = rf_packet[i].rs1_value;
					OPA_IS_NPC:  opa_mux_out[i] = rf_packet[i].issue_packet.decoded_inst.NPC;
					OPA_IS_PC:   opa_mux_out[i] = rf_packet[i].issue_packet.decoded_inst.PC;
					OPA_IS_ZERO: opa_mux_out[i] = 0;
					default:     opa_mux_out[i] = 32'hdeadface; // dead face
				endcase
			end

			// ALU opB mux
			always_comb begin
				case (rf_packet[i].issue_packet.decoded_inst.opb_select)
					OPB_IS_RS2:   opb_mux_out[i] = rf_packet[i].rs2_value;
					OPB_IS_I_IMM: opb_mux_out[i] = `RV32_signext_Iimm(rf_packet[i].issue_packet.decoded_inst.inst);
					OPB_IS_S_IMM: opb_mux_out[i] = `RV32_signext_Simm(rf_packet[i].issue_packet.decoded_inst.inst);
					OPB_IS_B_IMM: opb_mux_out[i] = `RV32_signext_Bimm(rf_packet[i].issue_packet.decoded_inst.inst);
					OPB_IS_U_IMM: opb_mux_out[i] = `RV32_signext_Uimm(rf_packet[i].issue_packet.decoded_inst.inst);
					OPB_IS_J_IMM: opb_mux_out[i] = `RV32_signext_Jimm(rf_packet[i].issue_packet.decoded_inst.inst);
					default:      opb_mux_out[i] = 32'hfacefeed; // face feed
				endcase
			end

			// Instantiate the ALU
			alu alu_0 (
				// Inputs
				.opa(opa_mux_out[i]),
				.opb(opb_mux_out[i]),
				.alu_func(rf_packet[i].issue_packet.decoded_inst.alu_func),

				// Output
				.result(alu_result[i])
			);

			conditional_branch conditional_branch_0 (
				// Inputs
				.rs1(rf_packet[i].rs1_value),
				.rs2(rf_packet[i].rs2_value),
				.func(rf_packet[i].issue_packet.decoded_inst.inst.b.funct3), // Which branch condition to check

				// Output
				.take(take_conditional[i])
			);
		end
	endgenerate

	generate
        for (genvar i = 0; i < `N; ++i) begin
			mult mult_0 (
				.clock(clock), 
				.reset(reset), 
				.start(rf_packet[i].valid && rf_packet[i].issue_packet.decoded_inst.mult),
				.rs1(rf_packet[i].rs1_value), 
				.rs2(rf_packet[i].rs2_value),
				.func(rf_packet[i].issue_packet.decoded_inst.inst.r.funct3),
				.rf_packet(rf_packet[i]),

				.mispredict_branch_enable(mispredict_branch_enable),
				.target_branch_mask(target_branch_mask),
				// input logic [TODO] dest_tag_in,

                .resolve_branch_enable             (resolve_branch_enable),
                .resolve_branch_mask               (resolve_branch_mask),

				// output logic [TODO] dest_tag_out,
				.result(mult_result[i]),
				.mult_packet(mult_packet[i]),
				.done(mult_done[i])
			);
		end
	endgenerate

endmodule // FU
