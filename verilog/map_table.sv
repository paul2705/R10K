// Map Table is partially implemented, only see the interface for Milestone 1
// Assumption: AR0 is always mapped to PR0
`include "sys_defs.svh"

module map_table (
		input clock,
		input reset,

		input [`N-1:0]                       dispatch_enable,
		input [`N_BIT-1:0]	                 dispatch_head,
		input [`N_BIT-1:0]	                 dispatch_tail,
		input [`N_BIT:0]	                 dispatch_count,
		input FETCH_DISPATCH_PACKET [`N-1:0] dispatch_decoded_inst,
		// input [`N-1:0][4:0]          dispatch_destination_architecture_register_index,
		// input [`N-1:0][4:0]          dispatch_operand1_architecture_register_index,
		// input [`N-1:0]		 dispatch_operand1_valid,
		// input [`N-1:0][4:0]          dispatch_operand2_architecture_register_index,
		// input [`N-1:0]		 dispatch_operand2_valid,
		input [`N-1:0][`PR_BIT-1:0]          dispatch_destination_physical_register_index,
		input [`N-1:0]                       dispatch_todo,
		input [`N-1:0][`MASK_BIT-1:0]        dispatch_branch_mask,
		output logic [`N-1:0][`PR_BIT-1:0]   dispatch_destination_physical_register_old_index,      // COMB OUTPUT
		output logic [`N-1:0]                dispatch_destination_physical_register_old_index_valid,// COMB OUTPUT
		output logic [`N-1:0][`PR_BIT-1:0]   dispatch_operand1_physical_register_index,             // COMB OUTPUT
		output logic [`N-1:0]                dispatch_operand1_ready_bit,                           // COMB OUTPUT
		output logic [`N-1:0]                dispatch_operand1_valid_bit,                           // COMB OUTPUT
		output logic [`N-1:0][`PR_BIT-1:0]   dispatch_operand2_physical_register_index,             // COMB OUTPUT
		output logic [`N-1:0]                dispatch_operand2_ready_bit,                           // COMB OUTPUT
		output logic [`N-1:0]                dispatch_operand2_valid_bit,                           // COMB OUTPUT
		output logic [`N-1:0]                dispatch_valid,

		input [`N-1:0]                           complete_enable,
		input EXECUTION_COMPLETE_PACKET [`N-1:0] complete_execute_packet,
		//input [4:0]         complete_destination_architecture_register_index,
		//input [`PR_BIT-1:0] complete_destination_physical_register_index,
		output logic [`N-1:0]                    complete_valid,

		input               exception_enable,
		input [4:0]         exception_architecture_register_index,
		input [`PR_BIT-1:0] exception_old_physical_register_index,
		output logic        exception_valid,

		input	                             mispredict_branch_enable,
		input [`MASK_BIT-1:0]                target_branch_mask,
		input [`PHYS_REG_SZ_R10K-1:0]        not_complete_PR,
		input [`PHYS_REG_SZ_R10K-1:0]        not_retire_PR,
		output logic [`PHYS_REG_SZ_R10K-1:0] busy_PR,
		output logic                         mispredict_branch_valid
);
		logic [`N-1:0][4:0]         complete_destination_architecture_register_index;
		logic [`N-1:0][`PR_BIT-1:0] complete_destination_physical_register_index;

		always_comb begin
			for (int i = 0; i < `N; ++i) begin
				complete_destination_architecture_register_index[i] = complete_execute_packet[i].issue_packet.decoded_inst.dest_reg_idx;
				complete_destination_physical_register_index    [i] = complete_execute_packet[i].issue_packet.destination_tag; 
			end
		end

		logic [`PR_BIT-1:0] map_table_pair [32];
		logic [`PR_BIT-1:0] map_table_next_pair [32];
		logic [31:0]        map_table_pair_valid;
		logic [31:0]		map_table_next_pair_valid;
		logic [31:0]        map_table_pair_ready;
		logic [31:0]		map_table_next_pair_ready;

		MAPTABLE_SHADOW map_table_shadow [`MASK_BIT]; 
		MAPTABLE_SHADOW next_map_table_shadow [`MASK_BIT]; 
		
		// assign mispredict_branch_valid = mispredict_branch_enable;
		
		logic [`N-1:0][4:0]  dispatch_destination_architecture_register_index;
		logic [`N-1:0][4:0]  dispatch_operand1_architecture_register_index;
		logic [`N-1:0]		 dispatch_operand1_valid;
		logic [`N-1:0][4:0]  dispatch_operand2_architecture_register_index;
		logic [`N-1:0]		 dispatch_operand2_valid;

		
		always_comb begin
			for(int i = 0; i < `N; ++i) begin
				dispatch_destination_architecture_register_index[i] = dispatch_decoded_inst[i].dest_reg_idx;
		        dispatch_operand1_architecture_register_index[i]    = dispatch_decoded_inst[i].inst.r.rs1;
		        dispatch_operand1_valid[i]                          = dispatch_decoded_inst[i].rs1_valid;
		        dispatch_operand2_architecture_register_index[i]    = dispatch_decoded_inst[i].inst.r.rs2;
		        dispatch_operand2_valid[i]                          = dispatch_decoded_inst[i].rs2_valid;
			end
		end

		always_comb begin
			map_table_next_pair       = map_table_pair;
			map_table_next_pair_valid = map_table_pair_valid;
			map_table_next_pair_ready = map_table_pair_ready;
			next_map_table_shadow     = map_table_shadow;
			dispatch_destination_physical_register_old_index       = '{default: 0};
			dispatch_destination_physical_register_old_index_valid = '{default: 0};
			dispatch_valid            = 0;
 
		    dispatch_operand1_physical_register_index = '{default: 0};             
		    dispatch_operand1_ready_bit = '{default: 0};                        
		    dispatch_operand1_valid_bit = '{default: 0};                          
		    dispatch_operand2_physical_register_index = '{default: 0};           
		    dispatch_operand2_ready_bit = '{default: 0};                          
		    dispatch_operand2_valid_bit = '{default: 0};   

			busy_PR = '0;

			//Complete//
			for (int i = 0; i < `N; ++i) begin
				if(complete_enable[i]) begin
					// if destination_pr is in the map table
					if(map_table_next_pair[complete_destination_architecture_register_index[i]] === map_table_pair[complete_destination_architecture_register_index[i]] && map_table_pair[complete_destination_architecture_register_index[i]] === complete_destination_physical_register_index[i]) begin
						map_table_next_pair_ready[complete_destination_architecture_register_index[i]] = 1;
					end
					complete_valid[i] = 1;
				end
			end

			//Dispatch//
			for (int i = 0; i < dispatch_count; ++i) begin
				if(dispatch_enable[(dispatch_head+i)%`N] && dispatch_todo[(dispatch_head+i)%`N]) begin
					dispatch_destination_physical_register_old_index_valid[(dispatch_head+i)%`N] = (dispatch_todo[(dispatch_head+i)%`N] && dispatch_destination_architecture_register_index[(dispatch_head+i)%`N] !== `ZERO_REG);
					dispatch_destination_physical_register_old_index[(dispatch_head+i)%`N]       = dispatch_destination_physical_register_old_index_valid[(dispatch_head+i)%`N] ?
																			map_table_next_pair[dispatch_destination_architecture_register_index[(dispatch_head+i)%`N]] : 0;
					
					
					dispatch_valid[(dispatch_head+i)%`N] = dispatch_todo[(dispatch_head+i)%`N];
					if(dispatch_operand1_valid[(dispatch_head+i)%`N]) begin
						dispatch_operand1_physical_register_index[(dispatch_head+i)%`N] = map_table_next_pair      [dispatch_operand1_architecture_register_index[(dispatch_head+i)%`N]];
						dispatch_operand1_ready_bit[(dispatch_head+i)%`N]               = map_table_next_pair_ready[dispatch_operand1_architecture_register_index[(dispatch_head+i)%`N]];
					end
					dispatch_operand1_valid_bit[(dispatch_head+i)%`N] = dispatch_operand1_valid[(dispatch_head+i)%`N];
					if(dispatch_operand2_valid[(dispatch_head+i)%`N]) begin
						dispatch_operand2_physical_register_index[(dispatch_head+i)%`N] = map_table_next_pair      [dispatch_operand2_architecture_register_index[(dispatch_head+i)%`N]];
						dispatch_operand2_ready_bit[(dispatch_head+i)%`N]               = map_table_next_pair_ready[dispatch_operand2_architecture_register_index[(dispatch_head+i)%`N]];
					end
					dispatch_operand2_valid_bit[(dispatch_head+i)%`N] = dispatch_operand2_valid[(dispatch_head+i)%`N];

					map_table_next_pair[dispatch_destination_architecture_register_index[(dispatch_head+i)%`N]] = (dispatch_todo[(dispatch_head+i)%`N] && dispatch_destination_architecture_register_index[(dispatch_head+i)%`N] !== `ZERO_REG) ? 
																			dispatch_destination_physical_register_index[(dispatch_head+i)%`N] : 
																			map_table_next_pair[dispatch_destination_architecture_register_index[(dispatch_head+i)%`N]];
					map_table_next_pair_valid[dispatch_destination_architecture_register_index[(dispatch_head+i)%`N]] = 1;
					map_table_next_pair_ready[dispatch_destination_architecture_register_index[(dispatch_head+i)%`N]] = (dispatch_todo[(dispatch_head+i)%`N] && dispatch_destination_architecture_register_index[(dispatch_head+i)%`N] !== `ZERO_REG) ?
																			0 : map_table_next_pair_ready[dispatch_destination_architecture_register_index[(dispatch_head+i)%`N]];
					
					if(dispatch_branch_mask[(dispatch_head+i)%`N] !== 0) begin
						for (int j = 0; j < `MASK_BIT; ++j) begin
							if (dispatch_branch_mask[(dispatch_head+i)%`N][j] == 1) begin
								next_map_table_shadow[j] = '{
									map_table_next_pair,
									map_table_next_pair_valid,
									map_table_next_pair_ready
								};
								break;
							end
						end
					end					
				end	
			
			end

			// Mispredict
			if(mispredict_branch_enable) begin
				// map_table_next_pair = map_table_shadow[$clog2(target_branch_mask)].map_table_pair;
				// map_table_next_pair_valid = map_table_shadow[$clog2(target_branch_mask)].map_table_pair_valid;
				for (int j = 0; j < `MASK_BIT; ++j) begin
					if (target_branch_mask[j] == 1) begin
						map_table_next_pair       = map_table_shadow[j].map_table_pair;
						map_table_next_pair_valid = map_table_shadow[j].map_table_pair_valid;
						break;
					end
				end
				map_table_next_pair_ready = '1;
				for (int i = 0; i < 32; ++i) begin
					if (map_table_next_pair_valid[i] && not_complete_PR[map_table_next_pair[i]] && !(complete_enable && map_table_next_pair[i] === complete_destination_physical_register_index)) begin
						map_table_next_pair_ready[i] = 0;
					end
				end
				for (int i = 0; i < 32; ++i) begin
					if (map_table_next_pair_valid[i]) begin
						busy_PR[map_table_next_pair[i]] = 1;
					end
				end
				busy_PR |= not_retire_PR;
			end

		end

		always_ff @(posedge clock) begin
			if (reset) begin
				for(int i = 0; i < 32; ++i) begin
					map_table_pair[i] <= i;
					map_table_pair_valid[i] <= 1;
					map_table_pair_ready[i] <= 1;
				end
				map_table_shadow <= '{default: 0};
			end else begin
				map_table_pair       <= map_table_next_pair;
				map_table_pair_valid <= map_table_next_pair_valid;
				map_table_pair_ready <= map_table_next_pair_ready;
				map_table_shadow     <= next_map_table_shadow;

				// for(int i = 0; i < dispatch_count; ++i) begin
				// 	if(dispatch_enable[(dispatch_head+i)%`N] && dispatch_todo[(dispatch_head+i)%`N] && dispatch_branch_mask[(dispatch_head+i)%`N] !== 0) begin
				// 		for (int j = 0; j < `MASK_BIT; ++j) begin
				// 			if (dispatch_branch_mask[(dispatch_head+i)%`N][j] == 1) begin
				// 				map_table_shadow[j] <= '{
				// 					map_table_pair,
				// 					map_table_pair_valid,
				// 					map_table_pair_ready
				// 				};
				// 				break;
				// 			end
				// 		end
				// 	end
				// end
			end

		end

endmodule
