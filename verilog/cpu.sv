/////////////////////////////////////////////////////////////////////////
//                                                                     //
//   Modulename :  cpu.sv                                              //
//                                                                     //
//  Description :  Top-level module of the verisimple processor;       //
//                 This instantiates and connects the 5 stages of the  //
//                 Verisimple pipeline together.                       //
//                                                                     //
/////////////////////////////////////////////////////////////////////////

`include "sys_defs.svh"
`include "ISA.svh"

module cpu (
    input clock, // System clock
    input reset, // System reset

    input MEM_TAG   mem2proc_transaction_tag, // Memory tag for current transaction
    input MEM_BLOCK mem2proc_data,            // Data coming back from memory
    input MEM_TAG   mem2proc_data_tag,        // Tag for which transaction data is for

    output MEM_COMMAND proc2mem_command, // Command sent to memory
    output ADDR        proc2mem_addr,    // Address sent to memory
    output MEM_BLOCK   proc2mem_data,    // Data sent to memory
    output MEM_SIZE    proc2mem_size,    // Data size sent to memory

    // Note: these are assigned at the very bottom of the module
    output COMMIT_PACKET [`N-1:0] committed_insts,

    // Debug outputs: these signals are solely used for debugging in testbenches
    // Do not change for project 3
    // You should definitely change these for project 4

	output ADDR  [`N-1:0] fetch_NPC_dbg,
	output DATA  [`N-1:0] fetch_inst_dbg,
	output logic [`N-1:0] fetch_valid_dbg,
	output logic [`N-1:0] fetch_taken_dbg,

	output ADDR  [`N-1:0] fetch_dispatch_NPC_dbg,
	output DATA  [`N-1:0] fetch_dispatch_inst_dbg,
	output logic [`N-1:0] fetch_dispatch_valid_dbg,
    output logic [`N-1:0] fetch_dispatch_tail_dbg,

	output ADDR  [`N-1:0] dispatch_issue_NPC_dbg,
	output DATA  [`N-1:0] dispatch_issue_inst_dbg,
	output logic [`N-1:0] dispatch_issue_valid_dbg,

	output ADDR  [`N-1:0] issue_execute_NPC_dbg,
	output DATA  [`N-1:0] issue_execute_inst_dbg,
	output logic [`N-1:0] issue_execute_valid_dbg,

	output ADDR  [`N-1:0] execute_complete_NPC_dbg,
	output ADDR  [`N-1:0] execute_complete_PC_dbg,
	output DATA  [`N-1:0] execute_complete_inst_dbg,
	output DATA  [`N-1:0] execute_complete_result_dbg,
	output DATA  [`N-1:0] execute_complete_tag_dbg,
	output logic [`N-1:0] execute_complete_valid_dbg,
	output logic [`N-1:0] execute_complete_taken_dbg,

	output ADDR  [`N-1:0] complete_retire_NPC_dbg,
	output DATA  [`N-1:0] complete_retire_inst_dbg,
	output logic [`N-1:0] complete_retire_valid_dbg
);

    //////////////////////////////////////////////////
    //                                              //
    //                Pipeline Wires                //
    //                                              //
    //////////////////////////////////////////////////

    // Pipeline register enables
    //logic if_id_enable, id_ex_enable, ex_mem_enable, mem_wb_enable;
	// logic fetch_dispatch_enable, dispatch_issue_enable, issue_execute_enable, execute_complete_enable, complete_retire_enable;
    logic dispatch_issue_enable, issue_execute_enable, execute_complete_enable, complete_retire_enable;
    logic [`N-1:0] fetch_dispatch_enable;

    // From IF stage to memory
    MEM_COMMAND Imem_command; // Command sent to memory

    // Outputs from IF-Stage and IF/ID Pipeline Register
    ADDR Imem_addr;

    // CPU enables
    logic [`N-1:0] cpu_dispatch_enable;
    logic [`N-1:0] cpu_issue_enable;
    logic          cpu_execute_enable;
    logic [`N-1:0] cpu_complete_enable;
    logic [`N-1:0] cpu_retire_enable;
    logic          cpu_exception_enable;
    logic [`N-1:0] cpu_dispatch_todo;

    FETCH_DISPATCH_PACKET     [`N-1:0] fetch_packet;
    FETCH_DISPATCH_PACKET     [`N-1:0] fetch_dispatch_reg;
    FETCH_DISPATCH_PACKET     [`N-1:0] next_fetch_dispatch_reg;
    logic [`N_BIT-1:0] fetch_dispatch_head, fetch_dispatch_tail, next_fetch_dispatch_head, next_fetch_dispatch_tail;

    RS_ENTRY_PACKET           [`N-1:0] issue_packet;
    ISSUE_EXECUTION_PACKET    [`N-1:0] rf_packet;

    EXECUTION_COMPLETE_PACKET [`N-1:0] execute_packet, execute_complete_reg;

    logic         [`MASK_BIT-1:0] cpu_branch_mask, next_cpu_branch_mask, clear_branch_mask, FU_clear_branch_mask;
    logic [`N-1:0][`MASK_BIT-1:0] target_branch_mask_list, cpu_branch_mask_list;

    // Outputs from ID stage and ID/EX Pipeline Register
    // ID_EX_PACKET id_packet, id_ex_reg;

    // Outputs from EX-Stage and EX/MEM Pipeline Register
    // EX_MEM_PACKET ex_packet, ex_mem_reg;

    // Outputs from MEM-Stage and MEM/WB Pipeline Register
    // MEM_WB_PACKET mem_packet, mem_wb_reg;

    // LSQ
    logic [`N-1:0] sq_dispatch_valid;
    logic [`N-1:0] sq_retire_valid;
    logic          sq_to_mem_lsq_valid;
    logic          sq_branch_valid;
    logic  [`SQ_ENTRY_BIT-1:0] sq_tail;
    logic          sq_retire_enable;
    logic [`ROB_ENTRY_BIT-1:0] sq_head_rob_index;
    logic sq_empty;

    // MAPTABLE
    logic [`N-1:0][`PR_BIT-1:0]   maptable_dispatch_operand1_physical_register_index;
    logic [`N-1:0]                maptable_dispatch_operand1_ready_bit;
	logic [`N-1:0]                maptable_dispatch_operand1_valid_bit;
    logic [`N-1:0][`PR_BIT-1:0]   maptable_dispatch_operand2_physical_register_index;
    logic [`N-1:0]                maptable_dispatch_operand2_ready_bit;
	logic [`N-1:0]                maptable_dispatch_operand2_valid_bit;
    logic [`N-1:0]                maptable_dispatch_valid;

    logic [`N-1:0][`PR_BIT-1:0]   maptable_dispatch_destination_physical_register_old_index;
    logic [`N-1:0]                maptable_dispatch_destination_physical_register_old_index_valid;

    logic [`N-1:0]                maptable_complete_valid;
    logic                         maptable_exception_valid;

    logic [`PHYS_REG_SZ_R10K-1:0] maptable_busy_PR;
	logic                         maptable_mispredict_branch_valid;

    // ROB
    logic [`N-1:0]                rob_complete_enable;
	logic [`ROB_ENTRY_BIT-1:0]    rob_complete_rob_index;

    logic [`N-1:0]                rob_dispatch_valid;

	logic [`N-1:0]                rob_to_retire_rob_valid;
	ROB_ENTRY_PACKET [`N-1:0]     rob_to_retire_rob_entry;

    logic [`N-1:0]                rob_retire_valid;

	logic                         branch_valid;

	logic                         rob_full;
    logic [`ROB_ENTRY_BIT-1:0]    rob_tail;
    logic [`ROB_ENTRY_BIT-1:0]    rob_head;

    logic [`PHYS_REG_SZ_R10K-1:0] rob_not_complete_PR;
	logic [`PHYS_REG_SZ_R10K-1:0] rob_not_retire_PR;
    logic	dcache_done;
	logic   wfi_retire;
    logic [`LQ_ENTRY_BIT:0] lq_empty_num;

    // RS
    logic [`N-1:0] rs_issue_valid;
    logic [`N-1:0] rs_broadcast_valid;
    logic          rs_exception_valid;
    logic          rs_full;
	logic [`N-1:0] rs_dispatch_valid;
    logic          rs_mispredict_branch_valid;
    logic          rs_resolve_branch_valid;

    logic [`N_BIT:0] count_output_packet;

    // Free List
    logic [`N-1:0]              freelist_dispatch_valid;
    logic [`N-1:0][`PR_BIT-1:0] freelist_dispatch_allocate_physical_register_index;
    logic [`PR_BIT-1:0]         fl_empty_num;
    logic [`N-1:0]              fl_retire_valid;
    logic                       fl_full;

    logic                       free_list_mispredict_branch_valid;

    // Fetch
    logic            start_valid_on_reset;
    logic [`N-1:0]   fetch_valid, fetch_stall;
    logic [`N_BIT:0] fetch_dispatch_reg_count;
    logic [`N-1:0]   fetch_dispatch_reg_busy, next_fetch_dispatch_reg_busy;

    // assign fetch_dispatch_reg_count = $countones(fetch_dispatch_reg_busy);

    always_comb begin
        fetch_dispatch_reg_count = 0;
        for(int i = 0; i <`N; ++i) begin
            if (fetch_dispatch_reg[i].valid) begin
                fetch_dispatch_reg_count = fetch_dispatch_reg_count + 1;
            end
        end
    end 


    //////////////////////////////////////////////////
    //                                              //
    //                    Mem                       //
    //                                              //
    //////////////////////////////////////////////////
    // Outputs from MEM-Stage to memory
    ADDR        Dmem_addr;
    MEM_BLOCK   Dmem_store_data;
    MEM_COMMAND Dmem_command;
    MEM_SIZE    Dmem_size;

    // Outputs from WB-Stage (These loop back to the register file in ID)
    COMMIT_PACKET [`N-1:0] wb_packet;

    // Logic for stalling memory stage
    logic       load_stall;
    logic       new_load;
    logic       mem_tag_match;
    logic       rd_mem_q;       // previous load
    MEM_TAG     outstanding_mem_tag;    // tag load is waiting in
    MEM_COMMAND Dmem_command_filtered;  // removes redundant loads

    //////////////////////////////////////////////////
    //                                              //
    //                Memory Outputs                //
    //                                              //
    //////////////////////////////////////////////////

    // these signals go to and from the processor and memory
    // we give precedence to the mem stage over instruction fetch
    // note that there is no latency in project 3
    // but there will be a 100ns latency in project 4

    // MEM_COMMAND next_proc2mem_command; // Command sent to memory
    // ADDR        next_proc2mem_addr;    // Address sent to memory
    // MEM_BLOCK   next_proc2mem_data;    // Data sent to memory
    // MEM_SIZE    next_proc2mem_size;    // Data size sent to memory


    always_comb begin
        if (reset) begin
            proc2mem_command = MEM_NONE;
            proc2mem_size    = 0;
            proc2mem_addr    = 0;
        end else if (Dmem_command != MEM_NONE) begin  // read or write DATA from memory
            proc2mem_command = Dmem_command;
            proc2mem_size    = Dmem_size;
            proc2mem_addr    = Dmem_addr;
        end else begin                      // read an INSTRUCTION from memory
            proc2mem_command = Imem_command;
            proc2mem_addr    = Imem_addr;
            proc2mem_size    = DOUBLE;      // instructions load a full memory line (64 bits)
        end
        proc2mem_data = Dmem_store_data;
    end

    //////////////////////////////////////////////////
    //                                              //
    //                  Valid Bit                   //
    //                                              //
    //////////////////////////////////////////////////

    always_ff @(posedge clock) begin
        // Start valid on reset. Other stages (ID,EX,MEM,WB) start as invalid
        // Using a separate always_ff is necessary since if_valid is combinational
        // Assigning if_valid = reset doesn't work as you'd hope :/
        start_valid_on_reset <= reset;
    end

    logic                              cpu_take_branch;
    ADDR                               cpu_branch_target;
    logic [`ROB_ENTRY_BIT:0]           cpu_branch_shadow_index;
    int                                branch_early_execute_packet_index;
    EXECUTION_COMPLETE_PACKET [`N-1:0] squashed_execute_packet;
    logic [`MASK_BIT-1:0]              cpu_clear_branch_mask;
    logic                              cpu_resolve_branch_enable;
    logic [`MASK_BIT-1:0]              cpu_resolve_branch_mask;
    always_comb begin
        cpu_take_branch                   = 0;
        cpu_clear_branch_mask             = 0;
        cpu_branch_target                 = 0;
        cpu_resolve_branch_enable         = 0;
        cpu_resolve_branch_mask           = 0;
        squashed_execute_packet           = execute_packet;
        branch_early_execute_packet_index = 0;
        cpu_branch_shadow_index           = 0;
        for (int i = 0; i < `N; ++i) begin
			//$display("Time: %d, NPC: %h, take_branch: %b, pred_valid: %b, pred_take_branch: %b, cpu_take_branch: %b, target_mask: %h", $time, execute_packet[i].issue_packet.decoded_inst.NPC, execute_packet[i].take_branch, execute_packet[i].issue_packet.decoded_inst.pred_valid, execute_packet[i].issue_packet.decoded_inst.pred_take_branch, cpu_take_branch, execute_packet[i].issue_packet.target_mask);
            if (execute_packet[i].valid && (execute_packet[i].issue_packet.target_mask !== 0) && 
					((execute_packet[i].issue_packet.decoded_inst.pred_valid && (execute_packet[i].take_branch !== execute_packet[i].issue_packet.decoded_inst.pred_take_branch)) || 
					(!execute_packet[i].issue_packet.decoded_inst.pred_valid &&  execute_packet[i].take_branch)) && 
				(!cpu_take_branch || (execute_packet[i].issue_packet.target_mask&execute_packet[branch_early_execute_packet_index].issue_packet.branch_mask) !==0)) begin
                // $display("TTTTTBBBBB");
                branch_early_execute_packet_index = i;
                cpu_take_branch                   = 1;
            end 
        end
        if (cpu_take_branch) begin
            cpu_branch_target       = !execute_packet[branch_early_execute_packet_index].take_branch ? 
										execute_packet[branch_early_execute_packet_index].issue_packet.decoded_inst.NPC : 
										execute_packet[branch_early_execute_packet_index].alu_result;
            cpu_branch_shadow_index = execute_packet[branch_early_execute_packet_index].issue_packet.decoded_inst.shadow_index;
            for (int i = 0; i < `N; ++i) begin
                if (execute_packet[i].valid && i !== branch_early_execute_packet_index && (execute_packet[i].issue_packet.branch_mask&execute_packet[branch_early_execute_packet_index].issue_packet.target_mask) !==0) begin
                    squashed_execute_packet[i].valid = 0;
                end
                if (execute_packet[i].valid && (execute_packet[i].issue_packet.branch_mask&execute_packet[branch_early_execute_packet_index].issue_packet.target_mask) !==0) begin
                    cpu_clear_branch_mask |= execute_packet[i].issue_packet.target_mask;
                end 
            end
        end
        for (int i = 0; i < `N; ++i) begin
            if (squashed_execute_packet[i].valid && squashed_execute_packet[i].issue_packet.target_mask !== 0 && 
					((squashed_execute_packet[i].issue_packet.decoded_inst.pred_valid && (squashed_execute_packet[i].take_branch === squashed_execute_packet[i].issue_packet.decoded_inst.pred_take_branch)) || 
					(!squashed_execute_packet[i].issue_packet.decoded_inst.pred_valid && !squashed_execute_packet[i].take_branch))) begin
                cpu_resolve_branch_mask  |= squashed_execute_packet[i].issue_packet.target_mask;
                cpu_resolve_branch_enable = 1;
            end
        end
    end

    generate
        for (genvar i = 0; i < `N; ++i) begin
        //for (genvar i = fetch_dispatch_head; i != fetch_dispatch_tail; i = (i+1)%`N) begin
            assign cpu_dispatch_enable[i]  = fetch_dispatch_reg[i].valid && !cpu_take_branch;
            always_comb begin
                cpu_dispatch_todo[i]       = cpu_dispatch_enable[i] && rob_dispatch_valid[i] && rs_dispatch_valid[i] && freelist_dispatch_valid[i] && sq_dispatch_valid[i];
            end
            assign fetch_valid[i]          = start_valid_on_reset || (Dmem_command == MEM_NONE && cpu_dispatch_todo[i]) || !fetch_dispatch_reg[i].valid;
            // assign fetch_valid[i]          = start_valid_on_reset || (Dmem_command == MEM_NONE) || !fetch_dispatch_reg[i].valid;
            // assign fetch_valid[i]          = start_valid_on_reset || (Dmem_command == MEM_NONE);
            assign fetch_stall[i]          = !cpu_dispatch_todo[i] && fetch_dispatch_reg[i].valid && (Dmem_command == MEM_NONE);
        end
    endgenerate

    // always_comb begin
    //     // $display("@@@@@ fetch_valid: %b, fetch_stall: %b, cpu_dispatch_todo: %b", fetch_valid, fetch_stall, cpu_dispatch_todo);
    //     // $display("@@@@@ cpu_dispatch_enable: %b, rob_dispatch_valid: %b, rs_dispatch_valid: %b", cpu_dispatch_enable, rob_dispatch_valid, rs_dispatch_valid);
    //     // $display("@@@@@ execute_packet.take_branch: %b, fetch_dispatch_reg[0].valid: %b", execute_packet.take_branch, fetch_dispatch_reg[0].valid);
    // end


    // COMB LOGIC
    assign cpu_issue_enable     = {`N{1'b1}};
    assign cpu_retire_enable    = rob_to_retire_rob_valid;
    assign cpu_exception_enable = 0;
    assign cpu_execute_enable   = 1;

    always_comb begin
        for (int i = 0; i < `N; ++i) begin
            cpu_complete_enable[i] = squashed_execute_packet[i].valid && squashed_execute_packet[i].issue_packet.decoded_inst.dest_reg_idx !== 0;
            rob_complete_enable[i] = squashed_execute_packet[i].valid;
        end
    end


    always_comb begin
        next_cpu_branch_mask = cpu_branch_mask;
        // target_branch_mask = 0;
        target_branch_mask_list = '{default: 0};
        cpu_branch_mask_list    = '{default: 0};
        if (cpu_take_branch) begin
            next_cpu_branch_mask &= ((~FU_clear_branch_mask) & (~clear_branch_mask) & (~cpu_clear_branch_mask));
        end 

        if (cpu_resolve_branch_enable) begin
            next_cpu_branch_mask &= (~cpu_resolve_branch_mask);
        end

        for (int i = 0; i < fetch_dispatch_reg_count; ++i) begin
            if (fetch_dispatch_reg[(fetch_dispatch_head+i)%`N].valid && cpu_dispatch_todo[(fetch_dispatch_head+i)%`N] && (fetch_dispatch_reg[(fetch_dispatch_head+i)%`N].cond_branch || fetch_dispatch_reg[(fetch_dispatch_head+i)%`N].uncond_branch)) begin
                for (int j = `MASK_BIT-1; j >= 0; j--) begin
                    if (!next_cpu_branch_mask[j]) begin
                        next_cpu_branch_mask                               [j] = 1;
                        target_branch_mask_list[(fetch_dispatch_head+i)%`N][j] = 1;
                        break;
                    end
                end
            end
            cpu_branch_mask_list[(fetch_dispatch_head+i)%`N] = next_cpu_branch_mask;
        end
    end

    always_ff @(posedge clock) begin
        // $display("cpu_branch_mask: %b, target_branch_mask: %b", cpu_branch_mask, target_branch_mask);
        if (reset) begin
            cpu_branch_mask <= 0;
        end else begin
            cpu_branch_mask <= next_cpu_branch_mask;
        end
    end

    //////////////////////////////////////////////////
    //                                              //
    //                 Fetch-Stage                  //
    //                                              //
    //////////////////////////////////////////////////

    FETCH_DISPATCH_PACKET    BP_fetch_branch_packet;
    logic                    BP_fetch_branch_valid;
    logic                    BP_pred_direction;
    ADDR                     BP_pred_address;
    logic [`ROB_ENTRY_BIT:0] BP_shadow_index;

    always_comb begin
        BP_fetch_branch_valid  = 0;
        BP_fetch_branch_packet = '{default: 0};
        
        for (int i = 0; i < `N; ++i) begin
            if (fetch_packet[i].valid && (fetch_packet[i].cond_branch || fetch_packet[i].uncond_branch) && (fetch_packet[i].inst.r.opcode != `RV32_JALR_OP)) begin
                BP_fetch_branch_valid  = 1;
                BP_fetch_branch_packet = fetch_packet[i];
                break;
            end
        end
    end

    // BP
    branch_predictor branch_predictor_0 (
        .clock(clock),
        .reset(reset),

        // Prediction interface
        .fetch_packet     (BP_fetch_branch_packet),  // Fetch packet with PC and instruction
        .fetch_valid      (BP_fetch_branch_valid),   // Is fetch packet valid?
        .pred_direction   (BP_pred_direction),       // Prediction: 1 = taken, 0 = not taken
        .pred_target_addr (BP_pred_address),         // Predicted target address
        .shadow_index     (BP_shadow_index),

        // Squash branch
        .branch_mispredict_enable       (cpu_take_branch && execute_packet[branch_early_execute_packet_index].issue_packet.decoded_inst.pred_valid),
        .branch_mispredict_shadow_index (cpu_branch_shadow_index)
    );

    stage_fetch stage_fetch_0 (
        // Inputs
        .clock               (clock),
        .reset               (reset),
        .fetch_dispatch_enable (fetch_dispatch_enable),
        .fetch_valid         (fetch_valid),
        .fetch_stall         (fetch_stall),
        .fetch_head          (fetch_dispatch_head),
        .fetch_count         (fetch_dispatch_reg_count),
        .dispatch_todo       (cpu_dispatch_todo),
        .take_branch         (cpu_take_branch ? cpu_take_branch : BP_pred_direction),
        .branch_target       (cpu_take_branch ? cpu_branch_target : BP_pred_address),
        .mem_access_interupt (Dmem_command != MEM_NONE),
		.branch_shadow_index (BP_shadow_index),
        .Imem_data           (mem2proc_data),
        
        .Imem2proc_transaction_tag (mem2proc_transaction_tag),
        .Imem2proc_data_tag        (mem2proc_data_tag),

        // Outputs
        .Imem_command  (Imem_command),
        .fetch_packet  (fetch_packet),
        .Imem_addr     (Imem_addr)
    );

    // debug outputs
    generate
        for (genvar i = 0; i < `N; ++i) begin
            assign fetch_NPC_dbg  [i] = fetch_packet[i].NPC;
            assign fetch_inst_dbg [i] = fetch_packet[i].inst;
            assign fetch_valid_dbg[i] = 1;//fetch_packet[i].valid;
			assign fetch_taken_dbg[i] = fetch_packet[i].pred_valid && fetch_packet[i].pred_take_branch;
        end
    endgenerate

    //////////////////////////////////////////////////
    //                                              //
    //        Fetch/Dispatch Pipeline Register      //
    //                                              //
    //////////////////////////////////////////////////
    
    always_comb begin
        next_fetch_dispatch_reg  = fetch_dispatch_reg;
        next_fetch_dispatch_tail = fetch_dispatch_tail;
        next_fetch_dispatch_head = fetch_dispatch_head;
        next_fetch_dispatch_reg_busy = fetch_dispatch_reg_busy;
        for (int i = 0; i < `N; ++i) begin
            if (cpu_dispatch_todo[i]) begin
				// $display("time: %d, CPU: clear_head: %d, NPC: %h", $time, next_fetch_dispatch_head, next_fetch_dispatch_reg[next_fetch_dispatch_head].NPC);
                next_fetch_dispatch_reg[next_fetch_dispatch_head] = '{
                    `NOP, // we can't simply assign 0 because NOP is non-zero
                    32'b0, // PC
                    32'b0, // NPC
                    //32'b0, // rs1 select
                    //32'b0, // rs2 select
                    OPA_IS_RS1,
                    0,
                    OPB_IS_RS2,
                    0,
                    `ZERO_REG,
                    ALU_ADD,
                    1'b0, // mult
                    1'b0, // rd_mem
                    1'b0, // wr_mem
                    1'b0, // cond
                    1'b0, // uncond
                    1'b0, // halt
                    1'b0, // illegal
                    1'b0, // csr_op
                    1'b0, // valid
                    1'b0, // pred_take_branch
					1'b0, // pred_valid
                    {`ROB_ENTRY_BIT{1'b0}} // shadow_index
                };
                next_fetch_dispatch_head        = (next_fetch_dispatch_head + 1) % `N;
                next_fetch_dispatch_reg_busy[i] = 0;
            end
        end
        for (int i = 0; i < `N; ++i) begin
            //if (fetch_dispatch_enable[(fetch_dispatch_head+i)%`N] && fetch_packet[i].valid) begin
            // if (fetch_dispatch_enable[i] && fetch_packet[i].valid) begin
            if (fetch_packet[i].valid) begin
                next_fetch_dispatch_reg[next_fetch_dispatch_tail] = fetch_packet[i];
                next_fetch_dispatch_tail                          = (next_fetch_dispatch_tail + 1) % `N;
                next_fetch_dispatch_reg_busy[i]                   = 1;
                if (BP_pred_direction && (fetch_packet[i].cond_branch || fetch_packet[i].uncond_branch) && fetch_packet[i].inst.r.opcode != `RV32_JALR_OP) begin
                    break;
                end
            end 
        end
    end

    generate 
        for (genvar i = 0; i < `N; ++i) begin
	        assign fetch_dispatch_enable[i] = (!fetch_dispatch_reg[i].valid || (fetch_dispatch_reg[i].valid && cpu_dispatch_todo[i])) || (cpu_take_branch);
        end
    endgenerate

    always_ff @(posedge clock) begin
        if (reset || (cpu_take_branch)) begin
            for (int i = 0; i < `N; ++i) begin
                fetch_dispatch_reg[i] <= '{
                    `NOP, // we can't simply assign 0 because NOP is non-zero
                    32'b0, // PC
                    32'b0, // NPC
                    //32'b0, // rs1 select
                    //32'b0, // rs2 select
                    OPA_IS_RS1,
                    0,
                    OPB_IS_RS2,
                    0,
                    `ZERO_REG,
                    ALU_ADD,
                    1'b0, // mult
                    1'b0, // rd_mem
                    1'b0, // wr_mem
                    1'b0, // cond
                    1'b0, // uncond
                    1'b0, // halt
                    1'b0, // illegal
                    1'b0, // csr_op
                    1'b0, // valid
                    1'b0, // pred_take_branch
					1'b0, // pred_valid
                    {`ROB_ENTRY_BIT{1'b0}} // shadow_index
                };
            end
            fetch_dispatch_tail     <= 0;
            fetch_dispatch_head     <= 0;
            fetch_dispatch_reg_busy <= 0;
        end else begin
            // $display("@@@@@@@ fetch_dispatch_reg[i].PC: %d", fetch_dispatch_reg[i].PC);
            fetch_dispatch_reg      <= next_fetch_dispatch_reg;
            fetch_dispatch_tail     <= next_fetch_dispatch_tail;
            fetch_dispatch_head     <= next_fetch_dispatch_head;
            fetch_dispatch_reg_busy <= next_fetch_dispatch_reg_busy;
        end
    end

    // debug outputs
	generate
		for (genvar i = 0; i < `N; ++i) begin
			assign fetch_dispatch_NPC_dbg   [i] = fetch_dispatch_reg[(fetch_dispatch_head+i)%`N].NPC;
			assign fetch_dispatch_inst_dbg  [i] = fetch_dispatch_reg[(fetch_dispatch_head+i)%`N].inst;
			assign fetch_dispatch_valid_dbg [i] = 1; //fetch_dispatch_reg[(fetch_dispatch_head+i)%`N].valid;
            assign fetch_dispatch_tail_dbg  [i] = (fetch_dispatch_head+i)%`N === fetch_dispatch_tail;
        end
	endgenerate

    //////////////////////////////////////////////////
    //                                              //
    //                     ROB                      //
    //                                              //
    //////////////////////////////////////////////////

    rob rob_0(
        .clock                                 (clock), 
        .reset                                 (reset),
 
        .dispatch_enable                       (cpu_dispatch_enable),
        .dispatch_todo                         (cpu_dispatch_todo),
        .dispatch_inst                         (fetch_dispatch_reg),
        .dispatch_head                         (fetch_dispatch_head),
        .dispatch_tail                         (fetch_dispatch_tail),
        .dispatch_count                        (fetch_dispatch_reg_count),
        .dispatch_destination_register_tag     (freelist_dispatch_allocate_physical_register_index),
        .dispatch_destination_register_old_tag (maptable_dispatch_destination_physical_register_old_index),
        .dispatch_valid                        (rob_dispatch_valid),

        .complete_enable                       (rob_complete_enable),
        // .complete_rob_index                    (execute_packet.rob_index),
        // .complete_rob_value                    (execute_packet.issue_packet.decoded_inst.uncond_branch ? execute_packet.issue_packet.decoded_inst.NPC : execute_packet.alu_result),
        .complete_execute_packet               (squashed_execute_packet),

        .to_retire_rob_valid                   (rob_to_retire_rob_valid),
        .to_retire_rob_entry                   (rob_to_retire_rob_entry),

        .retire_enable                         (cpu_retire_enable),
        .retire_valid                          (rob_retire_valid),

        .branch_enable                         (cpu_take_branch),
	    .branch_rob_index                      (squashed_execute_packet[branch_early_execute_packet_index].rob_index),	
        .not_complete_PR                       (rob_not_complete_PR),
	    .not_retire_PR                         (rob_not_retire_PR),
	    .branch_valid                          (branch_valid),		 

        .rob_full                              (rob_full),
        .rob_tail                              (rob_tail),
        .rob_head                              (rob_head),

        .sq_head_rob_index                     (sq_head_rob_index),
        .sq_empty                              (sq_empty),
	    .sq_retire_enable                      (sq_retire_enable)
    );

    //////////////////////////////////////////////////
    //                                              //
    //            Reservation Station               //
    //                                              //
    //////////////////////////////////////////////////

    rs rs_0 (
		.clock                             (clock),
		.reset                             (reset),

		.dispatch_enable                   (cpu_dispatch_enable),
        .dispatch_todo                     (cpu_dispatch_todo),
		.dispatch_decoded_inst             (fetch_dispatch_reg),
        .dispatch_head                     (fetch_dispatch_head),
        .dispatch_tail                     (fetch_dispatch_tail),
        .dispatch_count                    (fetch_dispatch_reg_count),
        .dispatch_lsq_tail                 (sq_tail),
		.dispatch_destination_register_tag (freelist_dispatch_allocate_physical_register_index), 
		.dispatch_operand1_register_tag    (maptable_dispatch_operand1_physical_register_index), 
		.dispatch_operand1_ready           (maptable_dispatch_operand1_ready_bit), 
		.dispatch_operand1_valid           (maptable_dispatch_operand1_valid_bit), 
		.dispatch_operand2_register_tag    (maptable_dispatch_operand2_physical_register_index), 
		.dispatch_operand2_ready           (maptable_dispatch_operand2_ready_bit), 
		.dispatch_operand2_valid           (maptable_dispatch_operand2_valid_bit), 
		.dispatch_rob_index                (rob_tail),
        .dispatch_branch_mask              (cpu_branch_mask_list),
        .dispatch_target_branch_mask       (target_branch_mask_list),
		.dispatch_valid                    (rs_dispatch_valid),

		.issue_enable                      (cpu_issue_enable),
		.to_execute_rs_entry               (issue_packet),
		.issue_valid                       (rs_issue_valid),
		
		.cdb_broadcast_enable_list         (cpu_complete_enable),
        .cdb_broadcast_execute_packet      (squashed_execute_packet),
		// .cdb_broadcast_register_tag        (execute_packet.issue_packet.destination_tag),
		.cdb_broadcast_valid               (rs_broadcast_valid),
		
		.mispredict_branch_enable          (cpu_take_branch),
		.target_branch_mask                (squashed_execute_packet[branch_early_execute_packet_index].issue_packet.target_mask),
		.clear_branch_mask                 (clear_branch_mask),
        .mispredict_branch_valid           (rs_mispredict_branch_valid),

		.resolve_branch_enable             (cpu_resolve_branch_enable),
		.resolve_branch_mask               (cpu_resolve_branch_mask),
		.resolve_branch_valid              (rs_resolve_branch_valid),

		.rs_full                           (rs_full),
        .lq_empty_num                          (lq_empty_num),
        .rob_head                          (rob_head),
        .count_output_packet               (count_output_packet)
    ); 

    //////////////////////////////////////////////////
    //                                              //
    //                 Map Table                    //
    //                                              //
    //////////////////////////////////////////////////

    map_table map_table_0 (
		.clock                                                  (clock),
		.reset                                                  (reset),

		.dispatch_enable                                        (cpu_dispatch_enable),
        .dispatch_decoded_inst                                  (fetch_dispatch_reg),
        .dispatch_head                                          (fetch_dispatch_head),
        .dispatch_tail                                          (fetch_dispatch_tail),
        .dispatch_count                                         (fetch_dispatch_reg_count),
		// .dispatch_destination_architecture_register_index       (fetch_dispatch_reg[0].dest_reg_idx),   // INST DEST AR
		// .dispatch_operand1_architecture_register_index          (fetch_dispatch_reg[0].inst.r.rs1),  // RS1
		// .dispatch_operand1_valid                                (fetch_dispatch_reg[0].rs1_valid),   // RS1 Valid
		// .dispatch_operand2_architecture_register_index          (fetch_dispatch_reg[0].inst.r.rs2),  // RS2
		// .dispatch_operand2_valid                                (fetch_dispatch_reg[0].rs2_valid),   // RS2 Valid
		.dispatch_destination_physical_register_index           (freelist_dispatch_allocate_physical_register_index), // NEW DEST PR
        .dispatch_todo                                          (cpu_dispatch_todo),
		.dispatch_branch_mask                                   (target_branch_mask_list),                            
        .dispatch_destination_physical_register_old_index       (maptable_dispatch_destination_physical_register_old_index),       // OLD PR
		.dispatch_destination_physical_register_old_index_valid (maptable_dispatch_destination_physical_register_old_index_valid), // OLD PR Valid
        .dispatch_operand1_physical_register_index              (maptable_dispatch_operand1_physical_register_index),  // PR1
		.dispatch_operand1_ready_bit                            (maptable_dispatch_operand1_ready_bit),                // PR1+
		.dispatch_operand1_valid_bit                            (maptable_dispatch_operand1_valid_bit),                // PR1 valid
		.dispatch_operand2_physical_register_index              (maptable_dispatch_operand2_physical_register_index),  // PR2
		.dispatch_operand2_ready_bit                            (maptable_dispatch_operand2_ready_bit),                // PR2+
		.dispatch_operand2_valid_bit                            (maptable_dispatch_operand2_valid_bit),                // PR2 valid
		.dispatch_valid                                         (maptable_dispatch_valid),  // Output valid

		.complete_enable                                        (cpu_complete_enable),
		.complete_execute_packet                                (squashed_execute_packet),
		//.complete_destination_architecture_register_index       (squashed_execute_packet[0].issue_packet.decoded_inst.dest_reg_idx),
		//.complete_destination_physical_register_index           (squashed_execute_packet[0].issue_packet.destination_tag),
		.complete_valid                                         (maptable_complete_valid),

		.exception_enable                                       ('0),
		.exception_architecture_register_index                  ('0),
		.exception_old_physical_register_index                  ('0),
		.exception_valid                                        (maptable_exception_valid),

        .mispredict_branch_enable                               (cpu_take_branch),
		.target_branch_mask                                     (squashed_execute_packet[branch_early_execute_packet_index].issue_packet.target_mask),
		.not_complete_PR                                        (rob_not_complete_PR),
		.not_retire_PR                                          (rob_not_retire_PR),
		.busy_PR                                                (maptable_busy_PR),
		.mispredict_branch_valid                                (maptable_mispredict_branch_valid)
    );


    //////////////////////////////////////////////////
    //                                              //
    //                 Free List                    //
    //                                              //
    //////////////////////////////////////////////////

    free_list free_list_0 (
		.clock                                     (clock),
		.reset                                     (reset),
		
		.dispatch_enable                           (cpu_dispatch_enable), 							     // Dispatch EN
        .dispatch_todo                             (cpu_dispatch_todo),
        .dispatch_decoded_inst                     (fetch_dispatch_reg),
        .dispatch_head                             (fetch_dispatch_head),
        .dispatch_tail                             (fetch_dispatch_tail),
        .dispatch_count                            (fetch_dispatch_reg_count),
        // .dest_reg_idx                              (fetch_dispatch_reg[0].dest_reg_idx),

		.dispatch_valid                            (freelist_dispatch_valid),							 // Can be dispatched with free reg
		.dispatch_allocate_physical_register_index (freelist_dispatch_allocate_physical_register_index), // T

		.retire_enable                             (cpu_retire_enable),								     // Retire EN
		// .t_old                                     (rob_to_retire_rob_entry.t_old), 		             // Told
        .retire_rob_entry                          (rob_to_retire_rob_entry),
		.retire_valid                              (fl_retire_valid),								     // Assert if retire success

        .mispredict_branch_enable                  (cpu_take_branch),
		.busy_PR                                   (maptable_busy_PR),
		.mispredict_branch_valid                   (free_list_mispredict_branch_valid),

		.empty_num                                 (fl_empty_num)
    );

    //////////////////////////////////////////////////
    //                                              //
    //                Register File                 //
    //                                              //
    //////////////////////////////////////////////////

    RF rf_0 (
        .clock             (clock),
        .reset             (reset),

        .rs_issue_valid    (rs_issue_valid),
        .issue_packet      (issue_packet),

		.wb_regfile_en     (cpu_complete_enable),
		.wb_execute_packet (squashed_execute_packet),
        //.wb_regfile_idx (squashed_execute_packet[0].issue_packet.destination_tag),
        //.wb_regfile_data(squashed_execute_packet[0].issue_packet.decoded_inst.uncond_branch ? squashed_execute_packet[0].issue_packet.decoded_inst.NPC : squashed_execute_packet[0].alu_result),

        .rf_packet         (rf_packet)
    );

    //////////////////////////////////////////////////
    //                                              //
    //                 Function Unite               //
    //                                              //
    //////////////////////////////////////////////////
    
    FU fu_0 (
		.clock         (clock),
		.reset         (reset),
        .rf_packet     (rf_packet),

        .Dmem2proc_transaction_tag(mem2proc_transaction_tag), // Should be zero unless there is a response
        .Dmem2proc_data(mem2proc_data),
        .Dmem2proc_data_tag(mem2proc_data_tag),

        .mispredict_branch_enable (cpu_take_branch),
		.target_branch_mask       (squashed_execute_packet[branch_early_execute_packet_index].issue_packet.target_mask),
        .clear_branch_mask        (FU_clear_branch_mask),
        .branch_rob_index         (squashed_execute_packet[branch_early_execute_packet_index].rob_index),
        .rob_head                 (rob_head),

		.resolve_branch_enable    (cpu_resolve_branch_enable),
		.resolve_branch_mask      (cpu_resolve_branch_mask),

        .execute_packet(execute_packet),

        // Dispatch
        .pass_dispatch_enable(cpu_dispatch_enable),						// EN
        .pass_dispatch_todo(cpu_dispatch_todo),							//
        .pass_dispatch_inst                         (fetch_dispatch_reg),
        .pass_dispatch_head                         (fetch_dispatch_head),
        .pass_dispatch_tail                         (fetch_dispatch_tail),
        .pass_dispatch_count                        (fetch_dispatch_reg_count),
        .pass_dispatch_rob_index                    (rob_tail),
        .pass_dispatch_valid                        (sq_dispatch_valid),						// Assert if dispatch success

        .pass_Dmem_command    (Dmem_command),
        .pass_Dmem_size       (Dmem_size),
        .pass_Dmem_addr       (Dmem_addr),
        .pass_Dmem_store_data (Dmem_store_data),
        .pass_to_mem_lsq_valid(sq_to_mem_lsq_valid),

        .pass_branch_lsq_index                      (squashed_execute_packet[branch_early_execute_packet_index].issue_packet.lsq_index),	
        
        .pass_tail                                  (sq_tail),
        .sq_retire_enable                           (sq_retire_enable),
        .sq_head_rob_index                          (sq_head_rob_index),
        .sq_empty                                   (sq_empty),
        .lq_empty_num                               (lq_empty_num),
        .count_output_packet                        (count_output_packet)
    );


    //////////////////////////////////////////////////
    //                                              //
    //               Dispatch-Stage                 //
    //                                              //
    //////////////////////////////////////////////////

    //////////////////////////////////////////////////
    //                                              //
    //       Dispatch/Issue Pipeline Register       //
    //                                              //
    //////////////////////////////////////////////////

	generate
		for (genvar i = 0; i < `N; ++i) begin
			assign dispatch_issue_NPC_dbg   [i] = 0;
			assign dispatch_issue_inst_dbg  [i] = 0;
			assign dispatch_issue_valid_dbg [i] = 0;
		end
	endgenerate

    //////////////////////////////////////////////////
    //                                              //
    //                  ISSUE-Stage                 //
    //                                              //
    //////////////////////////////////////////////////

    //////////////////////////////////////////////////
    //                                              //
    //       ISSUE/EXECUTE Pipeline Register        //
    //                                              //
    //////////////////////////////////////////////////

	generate
		for (genvar i = 0; i < `N; ++i) begin
			assign issue_execute_NPC_dbg   [i] = issue_packet[i].decoded_inst.NPC;
			assign issue_execute_inst_dbg  [i] = issue_packet[i].decoded_inst.inst;
			assign issue_execute_valid_dbg [i] = issue_packet[i].busy;
		end
	endgenerate

    //////////////////////////////////////////////////
    //                                              //
    //                 EXECUTE-Stage                //
    //                                              //
    //////////////////////////////////////////////////

    //////////////////////////////////////////////////
    //                                              //
    //     EXECUTE/COMPLETE Pipeline Register       //
    //                                              //
    //////////////////////////////////////////////////

	generate
		for (genvar i = 0; i < `N; ++i) begin 
			assign execute_complete_NPC_dbg    [i] = squashed_execute_packet[i].issue_packet.decoded_inst.NPC;
			assign execute_complete_PC_dbg     [i] = squashed_execute_packet[i].issue_packet.decoded_inst.PC;
			assign execute_complete_inst_dbg   [i] = squashed_execute_packet[i].issue_packet.decoded_inst.inst;
			assign execute_complete_result_dbg [i] = squashed_execute_packet[i].issue_packet.decoded_inst.uncond_branch ? squashed_execute_packet[i].issue_packet.decoded_inst.NPC : squashed_execute_packet[i].alu_result;
			assign execute_complete_tag_dbg    [i] = {{(32-`PR_BIT){1'b0}},squashed_execute_packet[i].issue_packet.destination_tag};
			assign execute_complete_valid_dbg  [i] = squashed_execute_packet[i].valid;
			assign execute_complete_taken_dbg  [i] = (squashed_execute_packet[i].issue_packet.decoded_inst.cond_branch || squashed_execute_packet[i].issue_packet.decoded_inst.uncond_branch) && squashed_execute_packet[i].take_branch;
		end
	endgenerate

    //////////////////////////////////////////////////
    //                                              //
    //              COMPLETE-Stage                  //
    //                                              //
    //////////////////////////////////////////////////

	//////////////////////////////////////////////////
	//                                              //
	//      COMPLETE/RETIRE Pipelie Register        //
	//                                              //
	//////////////////////////////////////////////////

	generate
		for (genvar i = 0; i < `N; ++i) begin
			assign complete_retire_NPC_dbg   [i] = rob_to_retire_rob_entry[i].decoded_inst.NPC;
			assign complete_retire_inst_dbg  [i] = rob_to_retire_rob_entry[i].decoded_inst.inst;
			assign complete_retire_valid_dbg [i] = rob_to_retire_rob_valid[i];
		end
	endgenerate

	//////////////////////////////////////////////////
	//                                              //
	//                 RETIRE-Stage                 //
	//                                              //
	//////////////////////////////////////////////////

    //////////////////////////////////////////////////
    //                                              //
    //               Pipeline Outputs               //
    //                                              //
    //////////////////////////////////////////////////

    generate
	// Output the committed instruction to the testbench for counting
		for (genvar i = 0; i < `N; ++i) begin
			assign wb_packet[i] = '{
				rob_to_retire_rob_entry[i].decoded_inst.NPC, 
				rob_to_retire_rob_entry[i].decoded_inst.inst,
                rob_to_retire_rob_entry[i].value,
                rob_to_retire_rob_entry[i].decoded_inst.dest_reg_idx,
				rob_to_retire_rob_entry[i].tag,
				rob_to_retire_rob_entry[i].old_tag,
				rob_to_retire_rob_entry[i].decoded_inst.halt,
				rob_to_retire_rob_entry[i].decoded_inst.illegal,
				rob_to_retire_rob_entry[i].decoded_inst.valid
            };
			assign committed_insts[i] = wb_packet[i];
		end
	endgenerate

    // always_comb begin
    //    // $display("time: %d, CPU data: cpu_dispatch_todo: %b, clock: %d", $time, cpu_dispatch_todo[0], clock);
    //    // $display("CPU data: cpu_dispatch_todo: %b, clock: %d", cpu_dispatch_todo, clock);
    //    // $display("CPU data: rob_dispatch_valid: %b, rs_dispatch_valid: %b, freelist_dispatch_valid: %b, clock: %d", rob_dispatch_valid, rs_dispatch_valid, freelist_dispatch_valid, clock);
    //    // $display("CPU data: fetch_dispatch_reg[0].inst: %b, fetch_dispatch_reg[0].valid: %b, clock: %d", fetch_dispatch_reg[0].inst, fetch_dispatch_reg[0].valid, clock);
    // 
    // end

endmodule // pipeline
