/////////////////////////////////////////////////////////////////////////
//                                                                     //
//   Modulename :  stage_ex.sv                                         //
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



module stage_ex (
    input RS_ENTRY_PACKET issue_execute_reg,
    input DATA rs1_value,
    input DATA rs2_value,

    output EXECUTION_COMPLETE_PACKET execute_packet
);

    DATA alu_result, mult_result, opa_mux_out, opb_mux_out;
    logic take_conditional;

    // Pass-throughs
    assign execute_packet.NPC          = issue_execute_reg.decoded_inst.NPC;
    assign execute_packet.rd_mem       = issue_execute_reg.decoded_inst.rd_mem;
    assign execute_packet.wr_mem       = issue_execute_reg.decoded_inst.wr_mem;
    assign execute_packet.dest_reg_idx = issue_execute_reg.decoded_inst.dest_reg_idx;
    assign execute_packet.halt         = issue_execute_reg.decoded_inst.halt;
    assign execute_packet.illegal      = issue_execute_reg.decoded_inst.illegal;
    assign execute_packet.csr_op       = issue_execute_reg.decoded_inst.csr_op;
    assign execute_packet.valid        = issue_execute_reg.decoded_inst.valid;

    // Send rs2_value to the mem stage as the data for a store
    assign execute_packet.rs2_value = rs2_value;

    // Break out the signed/unsigned bit and memory read/write size
    assign execute_packet.rd_unsigned = issue_execute_reg.decoded_inst.inst.r.funct3[2]; // 1 if unsigned, 0 if signed
    assign execute_packet.mem_size    = MEM_SIZE'(issue_execute_reg.decoded_inst.inst.r.funct3[1:0]);

    // Ultimate "take branch" signal:
    // unconditional, or conditional and the condition is true
    assign execute_packet.take_branch = issue_execute_reg.decoded_inst.uncond_branch || (issue_execute_reg.decoded_inst.cond_branch && take_conditional);

    // We split the alu and mult here since they will be split in the final project
    assign execute_packet.alu_result = (issue_execute_reg.decoded_inst.mult) ? mult_result : alu_result;
    
    assign execute_packet.rob_index = issue_execute_reg.rob_index;

    // ALU opA mux
    always_comb begin
        case (issue_execute_reg.decoded_inst.opa_select)
            OPA_IS_RS1:  opa_mux_out = rs1_value;
            OPA_IS_NPC:  opa_mux_out = issue_execute_reg.decoded_inst.NPC;
            OPA_IS_PC:   opa_mux_out = issue_execute_reg.decoded_inst.PC;
            OPA_IS_ZERO: opa_mux_out = 0;
            default:     opa_mux_out = 32'hdeadface; // dead face
        endcase
    end

    // ALU opB mux
    always_comb begin
        case (issue_execute_reg.decoded_inst.opb_select)
            OPB_IS_RS2:   opb_mux_out = rs2_value;
            OPB_IS_I_IMM: opb_mux_out = `RV32_signext_Iimm(issue_execute_reg.decoded_inst.inst);
            OPB_IS_S_IMM: opb_mux_out = `RV32_signext_Simm(issue_execute_reg.decoded_inst.inst);
            OPB_IS_B_IMM: opb_mux_out = `RV32_signext_Bimm(issue_execute_reg.decoded_inst.inst);
            OPB_IS_U_IMM: opb_mux_out = `RV32_signext_Uimm(issue_execute_reg.decoded_inst.inst);
            OPB_IS_J_IMM: opb_mux_out = `RV32_signext_Jimm(issue_execute_reg.decoded_inst.inst);
            default:      opb_mux_out = 32'hfacefeed; // face feed
        endcase
    end

    // Instantiate the ALU
    alu alu_0 (
        // Inputs
        .opa(opa_mux_out),
        .opb(opb_mux_out),
        .alu_func(issue_execute_reg.decoded_inst.alu_func),

        // Output
        .result(alu_result)
    );

    // Instantiate the multiplier
    mult_no_pipeline mult_0 (
        // Inputs
        .rs1(rs1_value),
        .rs2(rs2_value),
        .func(issue_execute_reg.decoded_inst.inst.r.funct3), // which mult operation to perform

        // Output
        .result(mult_result)
    );

    // Instantiate the conditional branch module
    conditional_branch conditional_branch_0 (
        // Inputs
        .rs1(rs1_value),
        .rs2(rs2_value),
        .func(issue_execute_reg.decoded_inst.inst.b.funct3), // Which branch condition to check

        // Output
        .take(take_conditional)
    );

endmodule // stage_ex
