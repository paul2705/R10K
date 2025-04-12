// ROB module is fully implemented for Milestone 1
`include "sys_defs.svh"

module rob (
	input clock, 
	input reset,

	////////////////////////////DISPATCH//////////////////////////////////////////
	input [`N-1:0]                       dispatch_enable,						// EN
	input [`N-1:0]                       dispatch_todo,							//
	input FETCH_DISPATCH_PACKET [`N-1:0] dispatch_inst,							// INST
	input [`N_BIT-1:0]                   dispatch_head,
	input [`N_BIT-1:0]                   dispatch_tail,
	input [`N_BIT:0]		             dispatch_count,
	input [`N-1:0][`PR_BIT-1:0]          dispatch_destination_register_tag,		// T
	input [`N-1:0][`PR_BIT-1:0]          dispatch_destination_register_old_tag,	// told
	output logic [`N-1:0]                dispatch_valid,						// Assert if dispatch success
	////////////////////////////DISPATCH//////////////////////////////////////////


	/////////////////////COMPLETE//////////////////////////////////////
	input  [`N-1:0]                          complete_enable,	     // EN
	input EXECUTION_COMPLETE_PACKET [`N-1:0] complete_execute_packet,
	// input [`ROB_ENTRY_BIT-1:0]            complete_rob_index,     // ROB to complete
	// input DATA				             complete_rob_value,     // ALU result
	/////////////////////COMPLETE//////////////////////////////////////
	
	/////////////////////RETIRE///////////////////
	input  [`N-1:0]            retire_enable,	// EN
	output logic [`N-1:0]      retire_valid,	// Assert if successfully retire the head
	/////////////////////RETIRE///////////////////

	/////////////////////TAKE_BRANCH////////////////////////
	input                                branch_enable,	  // EN
	input [`ROB_ENTRY_BIT-1:0]           branch_rob_index,//
	output logic [`PHYS_REG_SZ_R10K-1:0] not_complete_PR, //
	output logic [`PHYS_REG_SZ_R10K-1:0] not_retire_PR,   //
	output logic                         branch_valid,	  //
	/////////////////////TAKE_BRANCH////////////////////////

	/////////////////////OUTPUT////////////////////////////////
	output logic [`N-1:0]             to_retire_rob_valid,   // True iff there is an instrution ready to retire
	output ROB_ENTRY_PACKET [`N-1:0]  to_retire_rob_entry,   // The head instrutcion ready to retired
	output logic                      rob_full,				 // FULL
	output logic [`ROB_ENTRY_BIT-1:0] rob_tail,				 // Tail
	output logic [`ROB_ENTRY_BIT-1:0] rob_head,				 // Head
	/////////////////////OUTPUT////////////////////////////////

	/////////////////////LSQ////////////////////////////////
    input [`ROB_ENTRY_BIT-1:0] sq_head_rob_index,
    input 					   sq_empty,
	output  logic              sq_retire_enable
	/////////////////////LSQ////////////////////////////////
);


	FETCH_DISPATCH_PACKET entry_inst          [`ROB_SZ];
	logic [`PR_BIT-1:0]   entry_tag           [`ROB_SZ];
	logic [`PR_BIT-1:0]   entry_old_tag       [`ROB_SZ];
	DATA                  entry_value         [`ROB_SZ];
	logic [`ROB_SZ-1:0]   entry_complete;
	logic [`ROB_SZ-1:0]   entry_valid;
	logic [`ROB_SZ-1:0]   entry_take_branch;
	ADDR 				  entry_branch_target [`ROB_SZ];

	FETCH_DISPATCH_PACKET next_entry_inst          [`ROB_SZ];
	logic [`PR_BIT-1:0]   next_entry_tag           [`ROB_SZ];
	logic [`PR_BIT-1:0]   next_entry_old_tag       [`ROB_SZ];
	DATA                  next_entry_value         [`ROB_SZ];
	logic [`ROB_SZ-1:0]   next_entry_complete;
	logic [`ROB_SZ-1:0]   next_entry_valid;
	logic [`ROB_SZ-1:0]   next_entry_take_branch;
	ADDR 				  next_entry_branch_target [`ROB_SZ];

	logic [`ROB_ENTRY_BIT-1:0] head, next_head;
	logic [`ROB_ENTRY_BIT-1:0] tail, next_tail;
	logic [$clog2(`ROB_SZ+1)-1:0] entry_count; //entry_next_count;

	assign entry_count = $countones(entry_valid);
	//assign entry_count = (tail + `ROB_SZ - head) % `ROB_SZ;

	logic empty;
	assign rob_full  = entry_count == `ROB_SZ;
	assign empty     = entry_count == 0;
	assign rob_tail  = tail;
	assign rob_head =  head;

	logic enter;
	int cnt_dispatch_enable;

	assign wfi_retire = entry_inst[head].valid && entry_inst[head].halt && entry_complete[head];

	always_comb begin
		sq_retire_enable = 1;
		if (!sq_empty) begin
			if (head <= sq_head_rob_index) begin
				//for (int i = head; i != sq_head_rob_index; i = (i + 1) % `ROB_SZ) begin
				for (int i = 0; i < `ROB_SZ; ++i) begin
					if (i >= head && i < sq_head_rob_index) begin 
						if (entry_valid[i] && (!entry_complete[i] || entry_inst[i].halt) && (entry_inst[i].cond_branch || entry_inst[i].uncond_branch || entry_inst[i].rd_mem || entry_inst[i].halt)) begin
							sq_retire_enable = 0;
							break;
						end
					end
				end
			end else begin
				for (int i = 0; i < `ROB_SZ; ++i) begin
					if (i < sq_head_rob_index || i >= head) begin
						if (entry_valid[i] && (!entry_complete[i] || entry_inst[i].halt) && (entry_inst[i].cond_branch || entry_inst[i].uncond_branch || entry_inst[i].rd_mem || entry_inst[i].halt)) begin
							sq_retire_enable = 0;
							break;
						end
					end
				end
			end
		end
	end

	int tmp_dispatch_count;
	always_comb begin
		next_head             = head;
		next_tail             = tail;
		//entry_next_count      = entry_count;
		to_retire_rob_valid   = 0;
        dispatch_valid        = '0;
        retire_valid          = 0;
		branch_valid          = branch_enable;
		not_complete_PR 	  = '0;
		not_retire_PR		  = '0;
		enter = 0;
		next_entry_inst       = entry_inst;
		next_entry_tag        = entry_tag;
		next_entry_old_tag    = entry_old_tag;
		next_entry_value      = entry_value;
		next_entry_complete   = entry_complete;
		next_entry_valid      = entry_valid;
		next_entry_take_branch   = entry_take_branch;
		next_entry_branch_target = entry_branch_target;


		//***RETIRE***
		//After retire, move head pointer, erase next_complete sign, update entry number
		for (int i = 0; i < `N; ++i) begin
			if (retire_enable[i]) begin
				next_entry_complete     [next_head] = 0;
				next_entry_value        [next_head] = 0;
				next_entry_branch_target[next_head] = 0;
				next_entry_take_branch  [next_head] = 0;
				next_entry_valid        [next_head] = 0;
				next_head                           = (next_head  + 1) % `ROB_SZ;
				retire_valid[i]                     = 1;
			end
		end

		// Calculate to_retire_rob_entry: The entry will retire at next posedge if retire_enable
		to_retire_rob_entry = '{default: 0};
		for (int i = 0; i < `N; ++i) begin
			if (entry_valid[(head+i)%`ROB_SZ] && !empty && entry_complete[(head+i)%`ROB_SZ] /*&& !next_entry_inst[next_head].halt*/) begin
				to_retire_rob_valid[i] = 1;
				to_retire_rob_entry[i] = '{
					(head+i)%`ROB_SZ, // index
					entry_inst         [(head+i)%`ROB_SZ], // INST
					entry_tag          [(head+i)%`ROB_SZ], // tag
					entry_old_tag      [(head+i)%`ROB_SZ], // old_tag
					entry_value        [(head+i)%`ROB_SZ], // value
					entry_complete     [(head+i)%`ROB_SZ],  // complete
					entry_take_branch  [(head+i)%`ROB_SZ],
					entry_branch_target[(head+i)%`ROB_SZ]
				};
				if (entry_inst         [(head+i)%`ROB_SZ].halt) begin
					break;
				end 
			end else begin
				break;
			end
		end

		cnt_dispatch_enable = dispatch_head;
		tmp_dispatch_count  = (`ROB_SZ - entry_count + $countones(retire_valid) < dispatch_count ? `ROB_SZ - entry_count + $countones(retire_valid) : dispatch_count);
		//for (int i = 0; i < (`ROB_SZ - entry_count + $countones(retire_valid) < dispatch_count ? `ROB_SZ - entry_count + $countones(retire_valid) : dispatch_count); ++i) begin
		for (int i = 0; i < `ROB_SZ; ++i) begin
			if (i >= tmp_dispatch_count) begin
				break;
			end
			//dispatch_valid[cnt_dispatch_enable] = dispatch_enable[i];
			dispatch_valid[cnt_dispatch_enable] = dispatch_enable[cnt_dispatch_enable];
			cnt_dispatch_enable                 = (cnt_dispatch_enable + 1) % `N; 
			if (cnt_dispatch_enable == dispatch_tail) begin
				break;
			end
		end

		//***DISPATCH***
		//If ROB can accept dispatched inst, update entry count, valid and entry_next.
		for (int i = 0; i < dispatch_count ; ++i) begin
			if (dispatch_enable[(dispatch_head+i)%`N] && dispatch_todo[(dispatch_head+i)%`N]) begin	
				next_entry_inst         [next_tail] = dispatch_inst                        [(dispatch_head+i)%`N];
				next_entry_tag          [next_tail] = dispatch_destination_register_tag    [(dispatch_head+i)%`N];
				next_entry_old_tag      [next_tail] = dispatch_destination_register_old_tag[(dispatch_head+i)%`N];
				next_entry_complete     [next_tail] = 0;
				next_entry_value        [next_tail] = 0;
				next_entry_branch_target[next_tail] = 0;
				next_entry_take_branch  [next_tail] = 0;
				next_entry_valid        [next_tail] = 1;
				next_tail = (next_tail + 1) % `ROB_SZ;
			end
		end

		//**COMPLETE**
		//update ROB Complete sign
		for(int i = 0; i < `N; ++i) begin
			if (complete_enable[i]) begin
				// $display("ROB: data;; entry_value: %d, complete_rob_index: %d", complete_rob_value, complete_rob_index);
				next_entry_complete     [complete_execute_packet[i].rob_index] = 1;
				next_entry_take_branch  [complete_execute_packet[i].rob_index] = complete_execute_packet[i].take_branch;
				next_entry_branch_target[complete_execute_packet[i].rob_index] = complete_execute_packet[i].alu_result;
				next_entry_value        [complete_execute_packet[i].rob_index] = complete_execute_packet[i].issue_packet.decoded_inst.uncond_branch ? complete_execute_packet[i].issue_packet.decoded_inst.NPC : complete_execute_packet[i].alu_result;
			end
		end

		if (branch_enable) begin
			next_tail = (branch_rob_index + 1) % `ROB_SZ;
			// next_entry_valid[branch_rob_index] = 1;
			if (branch_rob_index < head) begin
				for (int i = 0; i < `ROB_SZ; ++i) begin
					if (i <= branch_rob_index || i >= head) begin
						if (next_entry_valid[i] && next_entry_tag[i] !== 0 && !next_entry_complete[i]) begin
							not_complete_PR[next_entry_tag[i]] = 1;
						end
						if (next_entry_valid[i] && next_entry_old_tag[i] !== 0) begin
							not_retire_PR[next_entry_old_tag[i]] = 1;
						end
					end else begin
						next_entry_valid[i] = 0;
					end
				end
			end else begin
				for (int i = 0; i < `ROB_SZ; ++i) begin
					if (i >= head && i <= branch_rob_index) begin
						if (next_entry_valid[i] && next_entry_tag[i] !== 0 && !next_entry_complete[i]) begin
							not_complete_PR[next_entry_tag[i]] = 1;
						end
						if (next_entry_valid[i] && next_entry_old_tag[i] !== 0) begin
							not_retire_PR[next_entry_old_tag[i]] = 1;
						end 
					end else begin
						next_entry_valid[i] = 0;
					end
				end
			end
			// if (retire_enable && !empty && entry_complete[head]) begin
			// 	next_entry_valid[head] = 0;
			// end
		end
	end

	always_ff @(posedge clock) begin
		if (reset) begin
			entry_inst          <= '{default: 0};
			entry_tag           <= '{default: 0};
			entry_old_tag       <= '{default: 0};
			entry_value         <= '{default: 0};
			entry_complete      <= '{default: 0};
			entry_valid         <= '{default: 0};
			entry_take_branch   <= '{default: 0};
			entry_branch_target <= '{default: 0};

			head                <= 0;
			tail                <= 0;
			//entry_count         <= 0;
		end else begin
			// $display("time: %d, ROB data: head-NPC: %h, head: %d, tail: %d, count: %d, valid_bit: %b", $time, entry_inst[head].NPC, head, tail, entry_count, entry_valid);
			head			 <= next_head;
			//entry_count         <= entry_next_count;
			tail			 <= next_tail;

			
			entry_inst       <= next_entry_inst;
			entry_tag        <= next_entry_tag;
			entry_old_tag    <= next_entry_old_tag;
			entry_value      <= next_entry_value;
			entry_complete   <= next_entry_complete;
			entry_valid      <= next_entry_valid;
			entry_take_branch   <= next_entry_take_branch;
			entry_branch_target <= next_entry_branch_target;
			
		end
	end

endmodule