// RS module is partially implemented, only see the interface for Milestone 1
`include "sys_defs.svh"

module rs (
		input clock,
		input reset,

		input [`N-1:0]                       dispatch_enable,
		input [`N-1:0]  				     dispatch_todo,
		input FETCH_DISPATCH_PACKET [`N-1:0] dispatch_decoded_inst,
		input [`N_BIT-1:0]                   dispatch_head,
		input [`N_BIT-1:0]                   dispatch_tail,
		input [`N_BIT:0]		             dispatch_count,
		input [`SQ_ENTRY_BIT-1:0]			 dispatch_lsq_tail,
		input [`N-1:0][`PR_BIT-1:0]          dispatch_destination_register_tag,
		input [`N-1:0][`PR_BIT-1:0]          dispatch_operand1_register_tag,
		input [`N-1:0]                       dispatch_operand1_ready,
		input [`N-1:0]                       dispatch_operand1_valid,
		input [`N-1:0][`PR_BIT-1:0]          dispatch_operand2_register_tag,
		input [`N-1:0]                       dispatch_operand2_ready,
		input [`N-1:0]                       dispatch_operand2_valid,
		input [`ROB_ENTRY_BIT-1:0]           dispatch_rob_index,
		input [`N-1:0][`MASK_BIT-1:0]		 dispatch_branch_mask,
		input [`N-1:0][`MASK_BIT-1:0]		 dispatch_target_branch_mask,
		output logic  [`N-1:0]               dispatch_valid,

		input  [`N-1:0]                 issue_enable,
		output RS_ENTRY_PACKET [`N-1:0] to_execute_rs_entry,
		output logic [`N-1:0]           issue_valid,
		
		input  [`N-1:0]                          cdb_broadcast_enable_list,
		// input [`PR_BIT-1:0] cdb_broadcast_register_tag,
		input EXECUTION_COMPLETE_PACKET [`N-1:0] cdb_broadcast_execute_packet,
		output logic [`N-1:0]                    cdb_broadcast_valid,
		
		input                        mispredict_branch_enable,
		input [`MASK_BIT-1:0]	     target_branch_mask,
		output logic [`MASK_BIT-1:0] clear_branch_mask,
		output logic                 mispredict_branch_valid,

		input                 resolve_branch_enable,
		input [`MASK_BIT-1:0] resolve_branch_mask,
		output logic          resolve_branch_valid,

		output logic rs_full,
		input [`LQ_ENTRY_BIT:0] lq_empty_num,
		input [`ROB_ENTRY_BIT-1:0] rob_head,
		input [`N_BIT:0] count_output_packet
); 

		logic [`ROB_ENTRY_BIT-1:0] entry_rob_index            [`RS_SZ];
		logic [`RS_SZ-1:0]         entry_busy;
		FETCH_DISPATCH_PACKET      entry_decoded_inst         [`RS_SZ];
		logic [`PR_BIT-1:0]        entry_destination_tag      [`RS_SZ];
		logic [`PR_BIT-1:0]        entry_operand1_tag         [`RS_SZ];
		logic [`RS_SZ-1:0]         entry_operand1_ready;
		logic [`RS_SZ-1:0]         entry_operand1_valid;
		logic [`PR_BIT-1:0]        entry_operand2_tag         [`RS_SZ];
		logic [`RS_SZ-1:0]         entry_operand2_ready;
		logic [`RS_SZ-1:0]         entry_operand2_valid;
		logic [`MASK_BIT-1:0]      entry_mask                 [`RS_SZ];
		logic [`MASK_BIT-1:0]      entry_target_mask          [`RS_SZ];
		logic [`SQ_ENTRY_BIT-1:0]      entry_lsq_index     [`RS_SZ];

		logic [`ROB_ENTRY_BIT-1:0] next_entry_rob_index       [`RS_SZ];
		logic [`RS_SZ-1:0]         next_entry_busy;
		FETCH_DISPATCH_PACKET      next_entry_decoded_inst    [`RS_SZ];
		logic [`PR_BIT-1:0]        next_entry_destination_tag [`RS_SZ];
		logic [`PR_BIT-1:0]        next_entry_operand1_tag    [`RS_SZ];
		logic [`RS_SZ-1:0]         next_entry_operand1_ready;
		logic [`RS_SZ-1:0]         next_entry_operand1_valid;
		logic [`PR_BIT-1:0]        next_entry_operand2_tag    [`RS_SZ];
		logic [`RS_SZ-1:0]         next_entry_operand2_ready;
		logic [`RS_SZ-1:0]         next_entry_operand2_valid;
		logic [`MASK_BIT-1:0]      next_entry_mask            [`RS_SZ];
		logic [`MASK_BIT-1:0]      next_entry_target_mask     [`RS_SZ];
		logic [`SQ_ENTRY_BIT-1:0] next_entry_lsq_index     [`RS_SZ];

		logic [`N-1:0][`RS_ENTRY_BIT-1:0]  issued_pick_index;
		logic [`N-1:0]                     issued_pick_index_valid;
		logic [`N_BIT:0]                   issued_pick_count;
		logic [$clog2(`RS_SZ+1)-1:0]  entry_count;
		logic                         rs_next_full;
		logic [`N-1:0]                cdb_broadcast_enable;
		logic [`N-1:0][`PR_BIT-1:0]   cdb_broadcast_register_tag;
		logic [`SQ_ENTRY_BIT-1:0] 	  temp_lsq_tail;

		assign entry_count  = $countones(entry_busy);
		assign rs_full      = entry_count == `RS_SZ;
		assign rs_next_full = ($countones(next_entry_busy)) == `RS_SZ;
		assign mispredict_branch_valid = mispredict_branch_enable;
		assign resolve_branch_valid    = resolve_branch_enable;

		generate
			for (genvar i = 0; i < `N; ++i) begin
				assign cdb_broadcast_enable      [i] = cdb_broadcast_enable_list[i];
				assign cdb_broadcast_register_tag[i] = cdb_broadcast_execute_packet[i].issue_packet.destination_tag; // TODO: 1 write port
			end
		endgenerate

		logic [`N_BIT:0] count_alu, count_mult, count_str;
		logic [`LQ_ENTRY_BIT:0] count_ld;

		logic [`RS_ENTRY_BIT:0] min_lw_rob_pos;
		always_comb begin
			min_lw_rob_pos = `RS_SZ;
			for (int i = 0; i < `RS_SZ; ++i) begin
				for (int j = 0; j < `N; ++j) begin
					if (entry_busy[i] 
						&& (!mispredict_branch_enable || (entry_mask[i]&target_branch_mask) === 0)
							&& ((!entry_operand1_valid[i] || entry_operand1_ready[i] || (cdb_broadcast_enable[j] && entry_operand1_tag[i] === cdb_broadcast_register_tag[j])) 
							&& (!entry_operand2_valid[i] || entry_operand2_ready[i] || (cdb_broadcast_enable[j] && entry_operand2_tag[i] === cdb_broadcast_register_tag[j]))
						|| (entry_decoded_inst[i].halt)))
					begin
						if (entry_decoded_inst[i].rd_mem) begin
							if (min_lw_rob_pos == `RS_SZ) begin
								min_lw_rob_pos = i;
							end else if (entry_rob_index[min_lw_rob_pos] >= rob_head) begin
								if (entry_rob_index[i] >= rob_head && entry_rob_index[i] < entry_rob_index[min_lw_rob_pos]) begin
									min_lw_rob_pos = i;
								end
							end else if (entry_rob_index[min_lw_rob_pos] < rob_head) begin
								if (entry_rob_index[i] >= rob_head || entry_rob_index[i] < entry_rob_index[min_lw_rob_pos]) begin
									min_lw_rob_pos = i;
								end
							end
						end
					end
				end
			end
		end 

		logic [`RS_ENTRY_BIT:0] min_lw_rob_pos_global;
		always_comb begin
			min_lw_rob_pos_global = `RS_SZ;
			for (int i = 0; i < `RS_SZ; ++i) begin
				for (int j = 0; j < `N; ++j) begin
					if (entry_busy[i]) begin
						if (entry_decoded_inst[i].rd_mem) begin
							if (min_lw_rob_pos_global == `RS_SZ) begin
								min_lw_rob_pos_global = i;
							end else if (entry_rob_index[min_lw_rob_pos_global] >= rob_head) begin
								if (entry_rob_index[i] >= rob_head && entry_rob_index[i] < entry_rob_index[min_lw_rob_pos_global]) begin
									min_lw_rob_pos_global = i;
								end
							end else if (entry_rob_index[min_lw_rob_pos_global] < rob_head) begin
								if (entry_rob_index[i] >= rob_head || entry_rob_index[i] < entry_rob_index[min_lw_rob_pos_global]) begin
									min_lw_rob_pos_global = i;
								end
							end
						end
					end
				end
			end
		end

		// logic [`ROB_ENTRY_BIT:0] current_FU_running;
		// logic [`ROB_ENTRY_BIT:0] next_FU_running; 

		always_comb begin
			// $display("issued_pick_index_valid: %b, issued_pick_index: %d, entry_operand1_tag: %d, entry_operand2_tag: %d", issued_pick_index_valid, issued_pick_index, entry_operand1_tag[issued_pick_index], entry_operand2_tag[issued_pick_index]);
			// $display("RS data: entry_count: %b", entry_count);
			issued_pick_index_valid = '0;
			issued_pick_index       = '{default: 0};
			count_alu  = 0;
			count_mult = 0;
			count_ld   = 0;
			count_str  = 0;
			
			// && issued_pick_count < ((`LSQ_SZ - current_FU_running + count_output_packet) > `N ? `N : (`LSQ_SZ - current_FU_running + count_output_packet))
			issued_pick_count = 0;
			if (min_lw_rob_pos != `RS_SZ && count_ld < lq_empty_num && min_lw_rob_pos_global == min_lw_rob_pos) begin
				// $display(((`LSQ_SZ - current_FU_running + count_output_packet) > `N ? `N : (`LSQ_SZ - current_FU_running + count_output_packet)));
				count_ld = count_ld + 1;
				issued_pick_index      [issued_pick_count] = min_lw_rob_pos;
				issued_pick_index_valid[issued_pick_count] = 1;
				issued_pick_count = issued_pick_count + 1;
			end
			for (int i = 0; i < `RS_SZ; ++i) begin
				if (issued_pick_count >= `N) begin
					break;
				end
				// if (issued_pick_count >= ((`LSQ_SZ - current_FU_running + count_output_packet) > `N ? `N : (`LSQ_SZ - current_FU_running + count_output_packet))) begin
				//   break;
				// end
				for (int j = 0; j < `N; ++j) begin
					if (entry_busy[i] 
						&& (!mispredict_branch_enable || (entry_mask[i]&target_branch_mask) === 0)
							&& ((!entry_operand1_valid[i] || entry_operand1_ready[i] || (cdb_broadcast_enable[j] && entry_operand1_tag[i] === cdb_broadcast_register_tag[j])) 
							&& (!entry_operand2_valid[i] || entry_operand2_ready[i] || (cdb_broadcast_enable[j] && entry_operand2_tag[i] === cdb_broadcast_register_tag[j]))
						|| (entry_decoded_inst[i].halt)))
					begin
						// $display("RS data: NPC: %h, clock: %b, issued_pick_index: %d, entry_operand1_tag: (%b, %b, %d), entry_operand2_tag: (%b, %b, %d)", entry_decoded_inst[i].NPC, clock, i, entry_operand1_valid[i], entry_operand1_ready[i], entry_operand1_tag[i], entry_operand2_valid[i], entry_operand2_ready[i], entry_operand2_tag[i]);
						if (entry_decoded_inst[i].mult && count_mult < `NUM_FU_MULT) begin
							count_mult = count_mult + 1;
							issued_pick_index      [issued_pick_count] = i;
							issued_pick_index_valid[issued_pick_count] = 1;
							issued_pick_count = issued_pick_count + 1;
						end else if (entry_decoded_inst[i].rd_mem && count_ld < lq_empty_num && i != min_lw_rob_pos && min_lw_rob_pos_global == min_lw_rob_pos) begin
							count_ld = count_ld + 1;
							issued_pick_index      [issued_pick_count] = i;
							issued_pick_index_valid[issued_pick_count] = 1;
							issued_pick_count = issued_pick_count + 1;
							// $display("LQ empty_num: %d", lq_empty_num);
						end else if (!entry_decoded_inst[i].rd_mem && !entry_decoded_inst[i].mult && count_alu < `NUM_FU_ALU + `NUM_FU_LOAD + `NUM_FU_STORE) begin
							count_alu  = count_alu + 1;
							issued_pick_index      [issued_pick_count] = i;
							issued_pick_index_valid[issued_pick_count] = 1;
							issued_pick_count = issued_pick_count + 1;
						end
						break;
					end
				end
				if (issued_pick_count >= `N) begin
					break;
				end
				// if (issued_pick_count >= ((`LSQ_SZ - current_FU_running + count_output_packet) > `N ? `N : (`LSQ_SZ - current_FU_running + count_output_packet))) begin
				// 	break;
				// end
			end
		end


		// always_comb begin
		// 	next_FU_running = current_FU_running - count_output_packet + issued_pick_count;
		// end

		int flag, cnt_dispatch_enable, temp_dispatch_loop_count;
		always_comb begin
			dispatch_valid      = 0;
			issue_valid         = 0;
			cdb_broadcast_valid = 0;
			clear_branch_mask   = 0;

		    next_entry_rob_index        = entry_rob_index;
		    next_entry_busy				= entry_busy;
		    next_entry_decoded_inst     = entry_decoded_inst;
		    next_entry_destination_tag  = entry_destination_tag;
		    next_entry_operand1_tag     = entry_operand1_tag;
		    next_entry_operand1_ready   = entry_operand1_ready;
		    next_entry_operand1_valid   = entry_operand1_valid;
		    next_entry_operand2_tag     = entry_operand2_tag;
		    next_entry_operand2_ready   = entry_operand2_ready;
		    next_entry_operand2_valid   = entry_operand2_valid;
		    next_entry_mask             = entry_mask;
		    next_entry_target_mask      = entry_target_mask;
			next_entry_lsq_index		= entry_lsq_index;


			// BRANCH RESOLVE
			if(resolve_branch_enable) begin
				for (int i = 0; i < `RS_SZ; ++i) begin
					if (entry_busy[i] && (entry_mask[i]&resolve_branch_mask) !== 0) begin
						next_entry_mask[i]  = entry_mask[i] & (~resolve_branch_mask);
					end
				end
			end

			// CDB Broadcast
			for (int j = 0; j < `N; ++j) begin
				if (cdb_broadcast_enable[j]) begin
					cdb_broadcast_valid[j] = 1;
					// $display("time: %d, RS cdb_broadcast: cdb_broadcast_register_tag: %d", $time, cdb_broadcast_register_tag[j]);
					for (int i = 0; i < `RS_SZ; ++i) begin
						if (entry_busy[i] && entry_operand1_valid[i] && (!mispredict_branch_enable || (entry_mask[i]&target_branch_mask) === 0) && entry_operand1_tag[i] == cdb_broadcast_register_tag[j]) begin
							next_entry_operand1_ready[i] = 1;
						end
						if (entry_busy[i] && entry_operand2_valid[i] && (!mispredict_branch_enable || (entry_mask[i]&target_branch_mask) === 0) && entry_operand2_tag[i] == cdb_broadcast_register_tag[j]) begin
							next_entry_operand2_ready[i] = 1;
						end
					end
				end
			end

			// ISSUE
			for (int i = 0; i < issued_pick_count; ++i) begin
				if (i >= `N) begin
					break;
				end
				if (issue_enable[i] && issued_pick_index_valid[i]) begin
					issue_valid[i] = 1;
					// $display("issued_pick_index_valid: %b, issued_pick_index: %d, entry_operand1_tag: %d, entry_operand2_tag: %d", issued_pick_index_valid, issued_pick_index, entry_operand1_tag[issued_pick_index], entry_operand2_tag[issued_pick_index]);
					//if (!(dispatch_enable && dispatch_todo) || !rs_full) begin
					next_entry_rob_index      [issued_pick_index[i]] = 0;
					next_entry_busy           [issued_pick_index[i]] = 0;
					next_entry_decoded_inst   [issued_pick_index[i]] = 0;
					next_entry_destination_tag[issued_pick_index[i]] = 0;
					next_entry_operand1_tag   [issued_pick_index[i]] = 0;
					next_entry_operand1_ready [issued_pick_index[i]] = 0;
					next_entry_operand1_valid [issued_pick_index[i]] = 0;
					next_entry_operand2_tag   [issued_pick_index[i]] = 0;
					next_entry_operand2_ready [issued_pick_index[i]] = 0;
					next_entry_operand2_valid [issued_pick_index[i]] = 0;
					next_entry_mask			  [issued_pick_index[i]] = 0;
					next_entry_target_mask    [issued_pick_index[i]] = 0;
					//end
				end
			end

			// OUTPUT ISSUE
			for (int i = 0; i < `N; ++i) begin // OUTPUT NO PRE-CLEAR, LACH IF ONLY FOR COUNT
				to_execute_rs_entry[i] = issued_pick_index_valid[i] ? '{
					entry_rob_index      [issued_pick_index[i]], // rob_index,
					entry_decoded_inst   [issued_pick_index[i]], // inst
					entry_busy           [issued_pick_index[i]], // busy
					entry_destination_tag[issued_pick_index[i]], // T
					entry_operand1_tag   [issued_pick_index[i]], // T1
					entry_operand1_valid [issued_pick_index[i]], // T1_valid
					entry_operand1_ready [issued_pick_index[i]], // T1_ready
					entry_operand2_tag   [issued_pick_index[i]], // T2
					entry_operand2_valid [issued_pick_index[i]], // T2_valid
					entry_operand2_ready [issued_pick_index[i]], // T2_ready
					entry_target_mask 	 [issued_pick_index[i]], // target_mask
					entry_mask 	         [issued_pick_index[i]], // branch_mask
					entry_lsq_index		 [issued_pick_index[i]]
				} : '0;
			end

			// $display("RS data: dispatch_count: %b", dispatch_count);
			//Disptach
			cnt_dispatch_enable = dispatch_head;
			temp_dispatch_loop_count = (`RS_SZ - entry_count + issued_pick_count < dispatch_count ? `RS_SZ - entry_count + issued_pick_count : dispatch_count);
			//for (int i = 0; i < (`RS_SZ - entry_count + issued_pick_count < dispatch_count ? `RS_SZ - entry_count + issued_pick_count : dispatch_count); ++i) begin
			//for (int i = 0; i < (temp_dispatch_loop_count < `RS_SZ ? temp_dispatch_loop_count : `RS_SZ); ++i) begin
			for (int i = 0; i < `RS_SZ; ++i) begin
				if (i >= temp_dispatch_loop_count) begin
					break;
				end
				dispatch_valid[cnt_dispatch_enable] = 1;
				cnt_dispatch_enable = (cnt_dispatch_enable + 1) % `N; 
				if (cnt_dispatch_enable == dispatch_tail) begin
					break;
				end
			end

			flag = 0;
			temp_lsq_tail = dispatch_lsq_tail;
			for (int i = 0; i < dispatch_count ; ++i) begin
				if (dispatch_enable[(dispatch_head+i)%`N] && dispatch_todo[(dispatch_head+i)%`N]) begin
					// DISPATCH
					for (int j = 0; j < `RS_SZ; ++j) begin
						if (!next_entry_busy[j]) begin
							// $display("@@@@#########%d, i: %d, (tag:%d, valid:%b,ready:%b), (tag:%d, valid:%b,ready:%b)", $time, i, dispatch_operand1_register_tag, dispatch_operand1_valid, dispatch_operand1_ready || (cdb_broadcast_enable && cdb_broadcast_register_tag == dispatch_operand1_register_tag), dispatch_operand2_register_tag, dispatch_operand2_valid, dispatch_operand2_ready || (cdb_broadcast_enable && cdb_broadcast_register_tag == dispatch_operand2_register_tag));
							// $display("RS2 data: NPC: %h, id: %d, op1: (tag: %d, valid: %b, ready: %b), op2: (tag: %d, valid: %b, ready: %b)", dispatch_decoded_inst[(dispatch_head+i)%`N].NPC, (dispatch_head+i)%`N, dispatch_operand1_register_tag[(dispatch_head+i)%`N], dispatch_operand1_valid[(dispatch_head+i)%`N], dispatch_operand1_ready[(dispatch_head+i)%`N] || (cdb_broadcast_enable && cdb_broadcast_register_tag == dispatch_operand1_register_tag[(dispatch_head+i)%`N]), dispatch_operand2_register_tag[(dispatch_head+i)%`N], dispatch_operand2_valid[(dispatch_head+i)%`N], dispatch_operand2_ready[(dispatch_head+i)%`N] || (cdb_broadcast_enable && cdb_broadcast_register_tag == dispatch_operand2_register_tag[(dispatch_head+i)%`N]));
							next_entry_decoded_inst   [j] = dispatch_decoded_inst[(dispatch_head+i)%`N];
							next_entry_rob_index      [j] = (dispatch_rob_index+i)%`ROB_SZ;
							next_entry_destination_tag[j] = dispatch_destination_register_tag[(dispatch_head+i)%`N];
							next_entry_operand1_tag   [j] = dispatch_operand1_register_tag[(dispatch_head+i)%`N];
							next_entry_operand1_ready [j] = dispatch_operand1_ready[(dispatch_head+i)%`N];
							for (int k = 0; k < `N; ++k) begin
								next_entry_operand1_ready[j] |= (cdb_broadcast_enable[k] && cdb_broadcast_register_tag[k] == dispatch_operand1_register_tag[(dispatch_head+i)%`N]);
							end
							next_entry_operand1_valid [j] = dispatch_operand1_valid[(dispatch_head+i)%`N];
							next_entry_operand2_tag   [j] = dispatch_operand2_register_tag[(dispatch_head+i)%`N];
							next_entry_operand2_ready [j] = dispatch_operand2_ready[(dispatch_head+i)%`N];
							for (int k = 0; k < `N; ++k) begin
								next_entry_operand2_ready[j] |= (cdb_broadcast_enable[k] && cdb_broadcast_register_tag[k] == dispatch_operand2_register_tag[(dispatch_head+i)%`N]);
							end
							next_entry_operand2_valid [j] = dispatch_operand2_valid[(dispatch_head+i)%`N];
							next_entry_mask			  [j] = dispatch_branch_mask[(dispatch_head+i)%`N];
							next_entry_target_mask    [j] = dispatch_target_branch_mask[(dispatch_head+i)%`N];
							next_entry_busy           [j] = 1;
							
							if (dispatch_decoded_inst[(dispatch_head+i)%`N].wr_mem) begin
								next_entry_lsq_index	  [j] = temp_lsq_tail;
								temp_lsq_tail = (temp_lsq_tail + 1) % `SQ_SZ;
							end else begin
								next_entry_lsq_index	  [j] = temp_lsq_tail;
							end
							break;
						end
					end
				end
			end


			// BRANCH MISPREDICT
			if (mispredict_branch_enable) begin
				for (int i = 0; i < `RS_SZ; ++i) begin
					// $display("RS data: Mispredict clear inst mask: %b", (entry_mask[i]&target_branch_mask));
					if ((entry_mask[i]&target_branch_mask) !== 0) begin
						// $display("RS data: Mispredict clear inst mask: %b, target mask: %b", entry_mask[i], target_branch_mask);
						next_entry_rob_index      [i] = 0;
						next_entry_busy           [i] = 0;
						next_entry_decoded_inst   [i] = 0;
						next_entry_destination_tag[i] = 0;
						next_entry_operand1_tag   [i] = 0;
						next_entry_operand1_ready [i] = 0;
						next_entry_operand1_valid [i] = 0;
						next_entry_operand2_tag   [i] = 0;
						next_entry_operand2_ready [i] = 0;
						next_entry_operand2_valid [i] = 0;
						next_entry_mask			  [i] = 0;
						next_entry_target_mask    [i] = 0;
						clear_branch_mask |= entry_target_mask[i];
						// for (int j = 0; j < `MASK_BIT; j++) begin
						// 	if(entry_target_mask[i][j] == 1) begin
						// 		clear_branch_mask[j] = 1;
						// 		break;
						// 	end
						// end
						// clear_branch_mask[$clog2(entry_target_mask[i])] = 1;
					end
				end
			end

		end

		always_ff @(posedge clock) begin
			if (reset) begin
				entry_rob_index       <= '{default: 0};
				entry_busy            <= '0;
				entry_decoded_inst    <= '{default: 0};
				entry_destination_tag <= '{default: 0};
				entry_operand1_tag    <= '{default: 0};
				entry_operand1_ready  <= '0;
				entry_operand1_valid  <= '0;
				entry_operand2_tag    <= '{default: 0};
				entry_operand2_ready  <= '0;
				entry_operand2_valid  <= '0;
				entry_target_mask	  <= '{default: 0};
				entry_mask	 		  <= '{default: 0};
				entry_lsq_index       <= '{default: 0};
				// current_FU_running    <= 0;

			end else begin

				entry_rob_index        <= next_entry_rob_index;
		        entry_busy			   <= next_entry_busy;
		        entry_decoded_inst     <= next_entry_decoded_inst;
		        entry_destination_tag  <= next_entry_destination_tag;
		        entry_operand1_tag     <= next_entry_operand1_tag;
		        entry_operand1_ready   <= next_entry_operand1_ready;
		        entry_operand1_valid   <= next_entry_operand1_valid;
		        entry_operand2_tag     <= next_entry_operand2_tag;
		        entry_operand2_ready   <= next_entry_operand2_ready;
		        entry_operand2_valid   <= next_entry_operand2_valid;
		        entry_mask             <= next_entry_mask;
		        entry_target_mask      <= next_entry_target_mask;
				entry_lsq_index        <= next_entry_lsq_index;

				// current_FU_running	   <= next_FU_running;
				// $display("current_FU_running: %d", current_FU_running);

			end
		end

endmodule