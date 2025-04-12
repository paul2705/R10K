/////////////////////////////////////////////////////////////////////////
//                                                                     //
//   Modulename :  branch_predictor.sv                                 //
//                                                                     //
//  Description :  GSHARE branch predictor;                           //
//                 This module predicts the direction of branch        //
//                 instructions using the GSHARE algorithm.            //
//                                                                     //
/////////////////////////////////////////////////////////////////////////

`include "sys_defs.svh"
`include "ISA.svh"

module branch_predictor #(
    //parameter GHR_LENGTH = 8,               // Global History Register length
    parameter PHT_SIZE = 1 << `BRANCH_PRED_SZ   // Pattern History Table size (2^GHR_LENGTH)
    //parameter COUNTER_WIDTH = 2             // Width of the prediction counter (2-bit)
)(
    input                      clock,
    input                      reset,

    // Prediction interface
    input  FETCH_DISPATCH_PACKET    fetch_packet,     // Fetch packet with PC and instruction
    input                           fetch_valid,      // Is fetch packet valid?
    output logic                    pred_direction,   // Prediction: 1 = taken, 0 = not taken
    output ADDR                     pred_target_addr, // Predicted target address
    output logic [`ROB_ENTRY_BIT:0] shadow_index,

    input                    branch_mispredict_enable,
    input [`ROB_ENTRY_BIT:0] branch_mispredict_shadow_index
);

    // Global History Register (GHR)
    logic [`BRANCH_PRED_SZ-1:0] ghr, next_ghr;

    // Branch Target Buffer (BTB) - maps PC to target address
    logic [31:0] btb_tags         [PHT_SIZE-1:0];
    ADDR         btb_targets      [PHT_SIZE-1:0];
    logic        btb_valid        [PHT_SIZE-1:0];
    logic [31:0] next_btb_tags    [PHT_SIZE-1:0];
    ADDR         next_btb_targets [PHT_SIZE-1:0];
    logic        next_btb_valid   [PHT_SIZE-1:0];

    // Pattern History Table (PHT) - 2-bit saturating counters
    logic [`COUNTER_WIDTH-1:0]      pht [PHT_SIZE-1:0];
    logic [`COUNTER_WIDTH-1:0] next_pht [PHT_SIZE-1:0];

	BRANCH_PREDICTOR_SHADOW      shadow [`ROB_SZ];
	BRANCH_PREDICTOR_SHADOW next_shadow [`ROB_SZ];

    // Index calculation for prediction and update
    logic [`BRANCH_PRED_SZ-1:0] pred_index;
    logic [`BRANCH_PRED_SZ-1:0] update_index;
    
    // Calculate prediction index by XORing PC bits with GHR
    assign pred_index   = fetch_packet.PC[`BRANCH_PRED_SZ+1:2] ^ ghr;

    // Generate prediction
    always_comb begin
        // Default prediction is not taken
        pred_direction   = 1'b0;
        pred_target_addr = fetch_packet.NPC; // Default to next sequential PC
        shadow_index     = 0;
		next_shadow      = shadow;
        
        // Check if it's a conditional or unconditional branch
        if (!branch_mispredict_enable && fetch_valid && (fetch_packet.cond_branch || fetch_packet.uncond_branch) && fetch_packet.inst.r.opcode != `RV32_JALR_OP) begin
            // For unconditional branches, always predict taken
            if (fetch_packet.uncond_branch) begin
                pred_direction = 1'b1;
                // If we have a BTB entry, use it, otherwise use PC+imm
                if (btb_valid[pred_index] && btb_tags[pred_index] === fetch_packet.PC) begin
					// $display("FAQ1: btb_valid: %b, btb_tags: %h, PC: %h", btb_valid[pred_index], btb_tags[pred_index], fetch_packet.PC);
                    pred_target_addr = btb_targets[pred_index];
                end else begin
                    // Calculate target based on immediate field for branch instructions
                    // This is simplified - actual target calculation should match your ISA
                    pred_target_addr = fetch_packet.PC + `RV32_signext_Jimm(fetch_packet.inst);
                end
            end 
            // For conditional branches, use the PHT prediction
            else if (fetch_packet.cond_branch) begin
                // Check if counter is in the taken state (2 or 3 for 2-bit counter)
                pred_direction = pht[pred_index] >= (1 << (`COUNTER_WIDTH-1));
                
                // If predicted taken and we have a BTB entry, use it
                if (pred_direction) begin
                    if (btb_valid[pred_index] && btb_tags[pred_index] === fetch_packet.PC) begin
                        // $display("FAQ2: btb_valid: %b, btb_tags: %h, PC: %h, btb_targets: %h, targets: %h", btb_valid[pred_index], btb_tags[pred_index], fetch_packet.PC, btb_targets[pred_index], fetch_packet.PC + `RV32_signext_Bimm(fetch_packet.inst));
						pred_target_addr = btb_targets[pred_index];
                    end else begin
                        // Calculate target based on immediate field for branch instructions
                        // This is simplified - actual target calculation should match your ISA
                        pred_target_addr = fetch_packet.PC + `RV32_signext_Bimm(fetch_packet.inst);/*fetch_packet.PC + {{20{fetch_packet.inst[31]}}, fetch_packet.inst[7], 
                                          fetch_packet.inst[30:25], fetch_packet.inst[11:8], 1'b0};*/
                    end
                end
			end
			for (int i = 0; i < `ROB_SZ; ++i) begin
				if (!shadow[i].valid) begin
					next_shadow[i].ghr           = ghr;
					next_shadow[i].btb_tags      = btb_tags;
					next_shadow[i].btb_targets   = btb_targets;
					next_shadow[i].btb_valid     = btb_valid;
					next_shadow[i].pht           = pht;
					next_shadow[i].branch_pc     = fetch_packet.PC;
					next_shadow[i].branch_taken  = pred_direction;
					next_shadow[i].branch_target = pred_target_addr;
					next_shadow[i].valid         = 1;
					shadow_index                 = i;
					break;
				end
            end 
		end else if (branch_mispredict_enable) begin
			next_shadow[branch_mispredict_shadow_index] = '{default: 0};
		end

    end

    always_comb begin
        next_ghr         = ghr;
        next_pht         = pht;
        next_btb_tags    = btb_tags;
        next_btb_targets = btb_targets;
        next_btb_valid   = btb_valid;
		update_index     = 0;

        if (branch_mispredict_enable) begin
            next_ghr         = shadow[branch_mispredict_shadow_index].ghr;
			next_btb_tags    = shadow[branch_mispredict_shadow_index].btb_tags;
			next_btb_targets = shadow[branch_mispredict_shadow_index].btb_targets;
			next_btb_valid   = shadow[branch_mispredict_shadow_index].btb_valid;
			next_pht         = shadow[branch_mispredict_shadow_index].pht;

			update_index = shadow[branch_mispredict_shadow_index].branch_pc[`BRANCH_PRED_SZ+1:2] ^ next_ghr;
			// Update GHR with new branch result when a branch is resolved and mispredicted
			next_ghr     = {next_ghr[`BRANCH_PRED_SZ-2:0], !shadow[branch_mispredict_shadow_index].branch_taken};

			// Update the PHT entry at the update index
			if (!shadow[branch_mispredict_shadow_index].branch_taken) begin
				// Branch was taken, increment counter unless already at max
				next_pht[update_index] = (next_pht[update_index] == (1<<`COUNTER_WIDTH)-1) ? (1<<`COUNTER_WIDTH)-1 : next_pht[update_index] + 1;
			end else begin
				// Branch was taken, increment counter unless already at max
				next_pht[update_index] = (next_pht[update_index] == '0) ? '0 : next_pht[update_index] - 1;
			end

			// Update BTB with the "actual" predicted target address if taken
			if (shadow[branch_mispredict_shadow_index].branch_taken) begin
				next_btb_tags   [update_index] = shadow[branch_mispredict_shadow_index].branch_pc;
				next_btb_targets[update_index] = shadow[branch_mispredict_shadow_index].branch_target;
				next_btb_valid  [update_index] = 1'b1;
			end
        end else if (fetch_valid && (fetch_packet.cond_branch || fetch_packet.uncond_branch) && fetch_packet.inst.r.opcode != `RV32_JALR_OP) begin
			// Update GHR with new branch result when a branch is predicted
			next_ghr     = {ghr[`BRANCH_PRED_SZ-2:0], pred_direction};
			update_index = fetch_packet.PC[`BRANCH_PRED_SZ+1:2] ^ ghr;

			// Update the PHT entry at the update index
			if (pred_direction) begin
				// Branch was taken, increment counter unless already at max
				next_pht[update_index] = (pht[update_index] == (1<<`COUNTER_WIDTH)-1) ? (1<<`COUNTER_WIDTH)-1 : pht[update_index] + 1;
			end else begin
				// Branch was taken, increment counter unless already at max
				next_pht[update_index] = (pht[update_index] == '0) ? '0 : pht[update_index] - 1;
			end

			// Update BTB with the actual target address if taken
			if (pred_direction) begin
				next_btb_tags   [update_index] = fetch_packet.PC;
				next_btb_targets[update_index] = pred_target_addr;
				next_btb_valid  [update_index] = 1'b1;
			end
		end

    end


    // Update GHR and PHT
    always_ff @(posedge clock) begin
        if (reset) begin
            // Initialize GHR to all zeros
            ghr <= '0;
            
            // Initialize PHT to weakly not-taken (value 1)
            for (int i = 0; i < PHT_SIZE; i++) begin
                pht        [i] <= ((1<<(`COUNTER_WIDTH-1)));
                btb_tags   [i] <= 0;
                btb_targets[i] <= 0;
                btb_valid  [i] <= 1'b0;
            end

            shadow <= '{default: 0};
        end else begin
            ghr         <= next_ghr;
            pht         <= next_pht;
            btb_tags    <= next_btb_tags;
            btb_targets <= next_btb_targets;
            btb_valid   <= next_btb_valid;

            shadow      <= next_shadow;
        end
    end

endmodule
