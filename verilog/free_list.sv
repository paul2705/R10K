`include "sys_defs.svh"

module free_list (
		input clock,
		input reset,
		
		input [`N-1:0]                       dispatch_enable, 	//Need dispatch
		input [`N-1:0]			         	 dispatch_todo,
		input [`N_BIT-1:0]	                 dispatch_head,
		input [`N_BIT-1:0]	                 dispatch_tail,
		input [`N_BIT:0]	                 dispatch_count,
		input FETCH_DISPATCH_PACKET [`N-1:0] dispatch_decoded_inst,
		input [`N-1:0][`MASK_BIT-1:0]        dispatch_target_mask,    
		output logic [`N-1:0]                dispatch_valid,	//can be dispatched with free reg
		output logic [`N-1:0][`PR_BIT-1:0]   dispatch_allocate_physical_register_index, //t

		input [`N-1:0]                  retire_enable,	//retire finished
		input ROB_ENTRY_PACKET [`N-1:0] retire_rob_entry,
		output logic [`N-1:0]           retire_valid,	//free list retire success signal for debug

		input		                  mispredict_branch_enable,
		input [`PHYS_REG_SZ_R10K-1:0] busy_PR,
		output logic                  mispredict_branch_valid,

		output logic [`PR_BIT-1:0] empty_num	//empty num of reg in free list for testing

);
		logic [`PHYS_REG_SZ_R10K-1:0]              physical_register_list, next_physical_register_list;
		logic [`PHYS_REG_SZ_R10K-1:0][`PR_BIT-1:0] free_reg;
		logic            full; 
		logic [`N-1:0]   need_free_reg;
		logic [`N_BIT:0] count_need_free_reg;
		REG_IDX [`N-1:0] dest_reg_idx;

		logic [`N_BIT:0] count_retire_t_old;
		always_comb begin
			count_retire_t_old = 0;
			for (int i = 0; i < `N; ++i) begin
				if (retire_enable[i] && (retire_rob_entry[i].old_tag !== 0)) begin
					count_retire_t_old = count_retire_t_old + 1;
				end
			end
		end

		always_comb begin
			for(int i = 0; i < `N; ++i) begin
				dest_reg_idx[i]  = dispatch_decoded_inst[i].dest_reg_idx;
				need_free_reg[i] = (dest_reg_idx[i] !== 0);
			end
		end

		assign count_need_free_reg = $countones(need_free_reg);
		assign empty_num           = $countones(physical_register_list);
		assign full                    = (empty_num == 0);
		assign mispredict_branch_valid = mispredict_branch_enable;
		assign retire_valid            = retire_enable;
		
		// Set dispatch valid
		logic            dispatch_bypass_retire_flag_valid;
		logic [`N_BIT:0] index_need_free_reg_valid;
		always_comb begin
			dispatch_valid                    = '{default: 0};
			dispatch_bypass_retire_flag_valid = 0;
			index_need_free_reg_valid         = 0;
			for(int i = 0; i < dispatch_count; ++i) begin
				if (dispatch_enable[(dispatch_head+i)%`N] && need_free_reg[(dispatch_head+i)%`N]) begin
					index_need_free_reg_valid = index_need_free_reg_valid + 1;
				end
				dispatch_valid[(dispatch_head+i)%`N] = dispatch_enable[(dispatch_head+i)%`N];
				if (index_need_free_reg_valid >= (empty_num + count_retire_t_old)) begin
					break;
				end
			end
			// $display("FreeList: dispatch_valid: %b, count_need_free_reg: %d, dispatch_count: %d, retire_enable: %b, t_old: %d, empty_num: %d", dispatch_valid, count_need_free_reg, dispatch_count, retire_enable, t_old, empty_num);
		end
		
		//Find a free reg.
		logic [$clog2(`PHYS_REG_SZ_R10K):0] index_free_reg;
		always_comb begin
			free_reg       = '{default: 0};
			index_free_reg = 0;
			for (int i = 1; i < `PHYS_REG_SZ_R10K; i++) begin
				if (physical_register_list[i]) begin
					free_reg[index_free_reg] = i;
					index_free_reg           = index_free_reg + 1;
				end
			end
			for (int i = 0; i < `N; ++i) begin
				if (retire_enable[i] && (retire_rob_entry[i].old_tag !== 0)) begin
					free_reg[index_free_reg] = retire_rob_entry[i].old_tag;
					index_free_reg           = index_free_reg + 1;
				end
			end
		end

		logic                               dispatch_bypass_retire_flag_todo;
		logic [`N_BIT:0]                    index_need_free_reg_todo;
		logic [$clog2(`PHYS_REG_SZ_R10K):0] index_free_reg_todo;
		
		always_comb begin
			dispatch_allocate_physical_register_index = '{default: 0};
			dispatch_bypass_retire_flag_todo          = 0;
			index_need_free_reg_todo                  = 0;
			index_free_reg_todo                       = 0;
			next_physical_register_list               = physical_register_list;

			if(mispredict_branch_enable) begin
				next_physical_register_list    = '1;
				next_physical_register_list[0] = 0;
				next_physical_register_list   &= ~busy_PR;
			end


			//***RETIRE STAGE***
			for (int i = 0; i < `N; ++i) begin
				if (retire_enable[i] && (retire_rob_entry[i].old_tag !== 0)) begin
					next_physical_register_list[retire_rob_entry[i].old_tag] = 1'b1;
				end
			end

			for (int i = 0; i < dispatch_count; ++i) begin
				if (dispatch_enable[(dispatch_head+i)%`N] && dispatch_todo[(dispatch_head+i)%`N] && need_free_reg[(dispatch_head+i)%`N]) begin
					index_need_free_reg_todo                                        = index_need_free_reg_todo + 1;
					dispatch_allocate_physical_register_index[(dispatch_head+i)%`N] = free_reg[index_free_reg_todo];
					next_physical_register_list[free_reg[index_free_reg_todo]]      = 0;
					index_free_reg_todo                                             = index_free_reg_todo + 1;
				end
				if (index_need_free_reg_todo >= (empty_num + count_retire_t_old)) begin
					break;
				end
			end

		end

		always_ff @(posedge clock) begin
			if (reset) begin
				// Reset free list
				physical_register_list[31:0]                       <= '0;
				physical_register_list[(`PHYS_REG_SZ_R10K-1) : 32] <= '1;
			end else begin
				physical_register_list <= next_physical_register_list;
			end
		end

endmodule
