`include "sys_defs.svh"
module LSQ (
    input                                   clock,
	input                                   reset,

    input MEM_TAG   Dmem2proc_transaction_tag, // Should be zero unless there is a response
    input MEM_BLOCK Dmem2proc_data,
    input MEM_TAG   Dmem2proc_data_tag,
    
    // Dispatch
    input [`N-1:0]                       dispatch_enable,		
	input [`N-1:0]                       dispatch_todo,			
	input FETCH_DISPATCH_PACKET [`N-1:0] dispatch_inst,		
	input [`N_BIT-1:0]                   dispatch_head,
	input [`N_BIT-1:0]                   dispatch_tail,
	input [`N_BIT:0]		             dispatch_count,
    input [`ROB_ENTRY_BIT-1:0]           dispatch_rob_index,
    output logic [`N-1:0]                dispatch_valid,	

    input                            sq_retire_enable,
	output logic [`N-1:0]            retire_valid,	// Assert if successfully retire the SQ head
    output EXECUTION_COMPLETE_PACKET retire_packet,

    output MEM_COMMAND   Dmem_command,    // The memory command
    output MEM_SIZE      Dmem_size,       // Size of data to read or write
    output ADDR          Dmem_addr,       // Address sent to Data memory
    output MEM_BLOCK     Dmem_store_data, // Data sent to Data memory
    output logic         to_mem_lsq_valid,

	input EXECUTION_COMPLETE_PACKET [`N+`N-1:0] complete_execute_packet,

    // Branch
	input                        mispredict_branch_enable,
    input [`SQ_ENTRY_BIT-1:0]   branch_lsq_index,
    input [`MASK_BIT-1:0]        target_branch_mask,
    input [`ROB_ENTRY_BIT-1:0]   branch_rob_index,
    input [`ROB_ENTRY_BIT-1:0]   rob_head,

    input                 resolve_branch_enable,
    input [`MASK_BIT-1:0] resolve_branch_mask,

    output EXECUTION_COMPLETE_PACKET [`N-1:0] lq_output_packet,
    
    output logic [`SQ_ENTRY_BIT-1:0] tail,
    output logic [`ROB_ENTRY_BIT-1:0] sq_head_rob_index,
    output logic empty,
    output logic [`LQ_ENTRY_BIT:0] lq_empty_num
);

    logic [`SQ_ENTRY_BIT-1:0] head, next_head;
    logic [`SQ_ENTRY_BIT-1:0] next_tail;
    EXECUTION_COMPLETE_PACKET  entry_packet         [`SQ_SZ];
    EXECUTION_COMPLETE_PACKET  next_entry_packet    [`SQ_SZ];
    logic [`SQ_SZ-1:0]        valid_mem;
    logic [`SQ_SZ-1:0]        next_valid_mem;
    logic [`SQ_SZ-1:0]        ready_mem;
    logic [`SQ_SZ-1:0]        next_ready_mem;
    logic [`SQ_ENTRY_BIT:0]   entry_count;
    logic [`ROB_ENTRY_BIT-1:0] entry_rob_index      [`SQ_SZ];
    logic [`ROB_ENTRY_BIT-1:0] next_entry_rob_index [`SQ_SZ];

    assign entry_count       = $countones(valid_mem);
    assign empty             = entry_count == 0;
    assign sq_head_rob_index = empty ? '0 : entry_rob_index[head];
    int cnt_dispatch_enable;

    MEM_COMMAND   sq_Dmem_command;   // The memory command
    MEM_SIZE      sq_Dmem_size;      // Size of data to read or write
    ADDR          sq_Dmem_addr;      // Address sent to Data memory
    MEM_BLOCK     sq_Dmem_store_data; // Data sent to Data memory

    logic got_mem_data_lw;
    logic got_mem_data_sw;

    int tmp_dispatch_count;

    logic delay_lw_enable;
    logic delay_sw_enable, next_delay_sw_enable;

    logic Dcache_load_valid_out;
    logic Dcache_store_valid_out;

    logic [31:3] block_addr;
    logic [2:0] byte_addr;

    MEM_BLOCK mem_block_write_to_cache;
    MEM_BLOCK mem_block_read_sw;
    MEM_BLOCK mem_block_read_lw;

    logic temp_full;

    int temp_count;

    always_comb begin
        dispatch_valid          = '0;
        retire_valid            = '0;
        to_mem_lsq_valid        = '0;
        next_head               = head;
        next_tail               = tail;
        next_entry_packet       = entry_packet;
        next_valid_mem          = valid_mem;
        next_ready_mem          = ready_mem;
        next_entry_rob_index    = entry_rob_index;
        temp_full               = 0;

		// Retire SQ
        if (sq_retire_enable) begin
            for (int i = 0; i < 1; ++i) begin
                if (valid_mem[next_head] && !empty && ready_mem[next_head]) begin
                    if (Dcache_store_valid_out || delay_sw_enable) begin     
                        next_ready_mem          [next_head] = 0;
                        next_entry_packet       [next_head] = '{default: 0};
                        next_valid_mem          [next_head] = 0;
                        next_entry_rob_index    [next_head] = '0;
                        next_head                           = (next_head  + 1) % `SQ_SZ;
                        retire_valid[i]                     = 1;
                    end
                end else begin
					break;
				end
            end
        end

        sq_Dmem_command    = MEM_NONE;
        sq_Dmem_size       = '0;
        sq_Dmem_addr       = '0;
        sq_Dmem_store_data = '0;
        retire_packet      = '{default: 0};
        if (sq_retire_enable) begin
            for (int i = 0; i < 1; ++i) begin
                if (valid_mem[(head+i)%`SQ_SZ] && !empty && ready_mem[(head+i)%`SQ_SZ]) begin
                    if (Dcache_store_valid_out || delay_sw_enable) begin  
                        to_mem_lsq_valid   = 1;
                        retire_packet      = entry_packet[(head+i)%`SQ_SZ];
                    end
                    sq_Dmem_command    = (entry_packet[(head+i)%`SQ_SZ].valid && entry_packet[(head+i)%`SQ_SZ].issue_packet.decoded_inst.wr_mem) ? MEM_STORE :
                                         (entry_packet[(head+i)%`SQ_SZ].valid && entry_packet[(head+i)%`SQ_SZ].issue_packet.decoded_inst.rd_mem) ? MEM_LOAD : MEM_NONE;
                    sq_Dmem_size       = entry_packet[(head+i)%`SQ_SZ].mem_size;
                    sq_Dmem_addr       = entry_packet[(head+i)%`SQ_SZ].alu_result; // Memory address is calculated by the ALU
                    sq_Dmem_store_data = {32'b0, entry_packet[(head+i)%`SQ_SZ].rs2_value}; // for p3, just use low 32 bits
                    // $display("STORE DATA: %h",entry_packet[(head+i)%`SQ_SZ].rs2_value);
                end else begin
                    break;
                end
            end
        end

        cnt_dispatch_enable = dispatch_head;
        temp_count = 0;
        tmp_dispatch_count  = (`SQ_SZ - entry_count + $countones(retire_valid) < dispatch_count ? `SQ_SZ - entry_count + $countones(retire_valid) : dispatch_count);
		for (int i = 0; i < `SQ_SZ; ++i) begin
            if (temp_count >= tmp_dispatch_count) begin
                break;
            end
            if (dispatch_inst[cnt_dispatch_enable].wr_mem) begin
                temp_count = temp_count + 1;
            end
            dispatch_valid[cnt_dispatch_enable] = dispatch_enable[cnt_dispatch_enable];
            cnt_dispatch_enable                 = (cnt_dispatch_enable + 1) % `N; 
            if (cnt_dispatch_enable == dispatch_tail) begin
                break;
            end
        end

        // DISPATCH SQ
		//If ROB can accept dispatched inst, update entry count, valid and entry_next.
		for (int i = 0; i < dispatch_count ; ++i) begin
			if (dispatch_enable[(dispatch_head+i)%`N] && dispatch_todo[(dispatch_head+i)%`N] && dispatch_inst[(dispatch_head+i)%`N].wr_mem) begin	
                next_entry_packet       [next_tail] = '{default: 0};
                next_valid_mem          [next_tail] = 1;
                next_ready_mem          [next_tail] = 0;
                next_entry_rob_index    [next_tail] = (dispatch_rob_index+i)%`ROB_SZ;
				next_tail = (next_tail + 1) % `SQ_SZ;
			end
		end

        // COMPLETE SQ ADDRESS WORKOUT
		//update ROB Complete sign
		for(int i = 0; i < `N; ++i) begin
			if (complete_execute_packet[i].valid && complete_execute_packet[i].issue_packet.decoded_inst.wr_mem) begin
			    // $display("SQ: data;; head: %b, lsq_index: %b", head, complete_execute_packet[i].issue_packet.lsq_index);
				next_ready_mem    [complete_execute_packet[i].issue_packet.lsq_index] = 1;
				next_entry_packet [complete_execute_packet[i].issue_packet.lsq_index] = complete_execute_packet[i];
			end
		end

        temp_full = ($countones(next_valid_mem) == `SQ_SZ);
        
        // BRANCH RESOLVE
		if(resolve_branch_enable) begin
			//for (int i = next_head; i != next_tail; i = (i + 1) % `SQ_SZ) begin
            for (int i = 0; i < `SQ_SZ; ++i) begin
                if ((next_head+i)%`SQ_SZ == next_tail && !temp_full) begin
                    break;
                end
				if (next_valid_mem[(next_head+i)%`SQ_SZ] && next_ready_mem[(next_head+i)%`SQ_SZ] && (next_entry_packet[(next_head+i)%`SQ_SZ].issue_packet.branch_mask&resolve_branch_mask) !== 0) begin
					next_entry_packet[(next_head+i)%`SQ_SZ].issue_packet.branch_mask = next_entry_packet[(next_head+i)%`SQ_SZ].issue_packet.branch_mask & (~resolve_branch_mask);
				end
			end
		end

        // MISPREDICT
        if (mispredict_branch_enable) begin
            // $display("SQ DATA: MISPREDICT; head: %d, tail: %d", next_head, next_tail);
            next_valid_mem = '{default: 0};
            if (rob_head <= branch_rob_index) begin
				//for (int i = next_head; i != next_tail; i = (i + 1) % `SQ_SZ) begin
                for (int i = 0; i < `SQ_SZ; ++i) begin
                    if ((next_head+i)%`SQ_SZ == next_tail && !temp_full) begin
                        break;
                    end
				    // $display("SQ DATA: IF1: entry_rob_index: %d, rob_head: %d, branch_rob_index: %d", next_entry_rob_index[i], rob_head, branch_rob_index);
                    if ((next_entry_rob_index[(next_head+i)%`SQ_SZ] > branch_rob_index || next_entry_rob_index[(next_head+i)%`SQ_SZ] < rob_head)) begin
                        next_tail = (next_head+i)%`SQ_SZ;
                        break;
                    end
                    next_valid_mem[(next_head+i)%`SQ_SZ] = 1;
                end
            end else begin
                //for (int i = next_head; i != next_tail; i = (i + 1) % `SQ_SZ) begin
                for (int i = 0; i < `SQ_SZ; ++i) begin
                    if ((next_head+i)%`SQ_SZ == next_tail && !temp_full) begin
                        break;
                    end
					//$display("SQ DATA: IF2: entry_rob_index: %d, rob_head: %d, branch_rob_index: %d", next_entry_rob_index[i], rob_head, branch_rob_index);
                    if (next_entry_rob_index[(next_head+i)%`SQ_SZ] > branch_rob_index && next_entry_rob_index[(next_head+i)%`SQ_SZ] < rob_head) begin
                        next_tail = (next_head+i)%`SQ_SZ;
                        break;
                    end
                    next_valid_mem[(next_head+i)%`SQ_SZ] = 1;
                end
            end
		end
    end

    // always_comb begin
    //     // $display("SQ DATA: sq_entry_count: %d, valid_mem: %b, head: %d, tail: %d, ready_mem: %b", entry_count, valid_mem, head, tail, ready_mem);
    // end

    always_ff @( posedge clock ) begin : INPUT
        if (reset) begin
            head               <= 0;
            tail               <= 0;
            entry_packet       <= '{default: 0};
            valid_mem          <= '{default: 0};
            ready_mem          <= '{default: 0};
            entry_rob_index    <= '{default: 0};
        end else begin
            head               <= next_head;
            tail               <= next_tail;
            entry_packet       <= next_entry_packet;
            valid_mem          <= next_valid_mem;
            ready_mem          <= next_ready_mem;
            entry_rob_index    <= next_entry_rob_index;
        end
    end

    // LQ
    EXECUTION_COMPLETE_PACKET              lq_entry_packet [`LQ_SZ];
    EXECUTION_COMPLETE_PACKET              next_lq_entry_packet [`LQ_SZ];
    logic  [`LQ_SZ-1:0]                   lq_valid_mem ;
    logic  [`LQ_SZ-1:0]                   next_lq_valid_mem;
    logic  [`LQ_SZ-1:0]                   lq_ready_mem;
    logic  [`LQ_SZ-1:0]                   next_lq_ready_mem; 
    logic                                  lq_command_enable [`LQ_SZ];     
    logic                                  next_lq_command_enable [`LQ_SZ];    
	MEM_TAG [`LQ_SZ-1:0]                  lq_trans_tag;
	MEM_TAG [`LQ_SZ-1:0]                  next_lq_trans_tag;
    logic [`LQ_ENTRY_BIT:0]               lq_entry_count;

    // always_comb begin
    //     // $display("ROB head: %d", rob_head);
    // end
    
    // MEM REQUEST POOL
    int access_mem_index;

    MEM_TAG [`NUM_MEM_TAGS:1]                   current_mem_tag_list; // The current memory tag we might be waiting on
	logic   [`NUM_MEM_TAGS:1][`LQ_ENTRY_BIT:0] current_lq_mem_index_list;
    MEM_TAG [`NUM_MEM_TAGS:1]                   next_mem_tag_list; // The current memory tag we might be waiting on
	logic   [`NUM_MEM_TAGS:1][`LQ_ENTRY_BIT:0] next_lq_mem_index_list;

    ADDR [`NUM_MEM_TAGS:1]                   current_mem_tag_addr_list;
    ADDR [`NUM_MEM_TAGS:1]                   next_mem_tag_addr_list;

    // MEM_SIZE [`NUM_MEM_TAGS:1]                   current_mem_tag_memsize_list;
    // MEM_SIZE [`NUM_MEM_TAGS:1]                   next_mem_tag_memsize_list;


	logic [`LQ_ENTRY_BIT:0] current_lq_mem_index, last_lq_mem_index;

	assign current_lq_mem_index = access_mem_index !== -1 ? access_mem_index : `LQ_SZ;
    assign valid_out            = access_mem_index === -1;
	
	logic miss_outstanding; // Whether a miss has received its response tag to wait on
    logic changed_addr;
    logic update_mem_tag;
    logic unanswered_miss;

    MEM_TAG store_mem_tag, next_store_mem_tag;

	assign got_mem_data_lw = (current_mem_tag_list[Dmem2proc_data_tag] == Dmem2proc_data_tag) && Dmem2proc_data_tag != 0;
    assign changed_addr = (current_lq_mem_index != last_lq_mem_index);
    assign got_mem_data_sw = Dmem2proc_data_tag != 0 && store_mem_tag == Dmem2proc_data_tag;


    // Set mem tag to zero if we changed_addr, and keep resetting while there is
    // a miss_outstanding. Then set to zero when we got_mem_data.
    // (this relies on Dmem2proc_transaction_tag being zero when there is no request)
    assign update_mem_tag = changed_addr || miss_outstanding || got_mem_data_lw;

    // If we have a new miss or still waiting for the response tag, we might
    // need to wait for the response tag because dcache has priority over icache
    assign unanswered_miss = changed_addr ? !valid_out :
                                            miss_outstanding && (Dmem2proc_transaction_tag == 0);

    MEM_COMMAND   lq_Dmem_command;   // The memory command
    MEM_SIZE      lq_Dmem_size;      // Size of data to read or write
    ADDR          lq_Dmem_addr;      // Address sent to Data memory
    MEM_BLOCK     lq_Dmem_store_data; // Data sent to Data memory

    assign lq_Dmem_command    = !valid_out ? MEM_LOAD : MEM_NONE;
    assign lq_Dmem_size       = lq_entry_packet[access_mem_index].mem_size;
    assign lq_Dmem_addr       = lq_entry_packet[access_mem_index].alu_result; //{lq_entry_packet[access_mem_index].alu_result[31:3],3'b0}; // Memory address is calculated by the ALU
    assign lq_Dmem_store_data = {32'b0, lq_entry_packet[access_mem_index].rs2_value}; // for p3, just use low 32 bits

    MEM_BLOCK process_data;
    DATA load_data;
    ADDR process_addr;
    // Read data from memory and sign extend the proper bits
    always_comb begin
        process_data = '0;
        process_addr = lq_entry_packet[current_lq_mem_index_list[Dmem2proc_data_tag]].alu_result;
        case (lq_entry_packet[current_lq_mem_index_list[Dmem2proc_data_tag]].mem_size)
            BYTE:   process_data = {56'b0, Dmem2proc_data.byte_level[process_addr[2:0]]};
            HALF:   process_data = {48'b0, Dmem2proc_data.half_level[process_addr[2:1]]};
            WORD:   process_data = {32'b0, Dmem2proc_data.word_level[process_addr[2]]};
            DOUBLE: process_data = Dmem2proc_data;
        endcase
        load_data = process_data[31:0];
		// $display("DMEM DATA: %h, load_data: %h", Dmem2proc_data, load_data);
        if (lq_entry_packet[current_lq_mem_index_list[Dmem2proc_data_tag]].rd_unsigned) begin
            // unsigned: zero-extend the data
            if (lq_entry_packet[current_lq_mem_index_list[Dmem2proc_data_tag]].mem_size == BYTE) begin
                load_data[31:8]  = 0;
            end else if (lq_entry_packet[current_lq_mem_index_list[Dmem2proc_data_tag]].mem_size == HALF) begin
                load_data[31:16] = 0;
            end
        end else begin
            // signed: sign-extend the data
            if (lq_entry_packet[current_lq_mem_index_list[Dmem2proc_data_tag]].mem_size == BYTE) begin
                load_data[31:8]  = {(24){load_data[7]}};
            end else if (lq_entry_packet[current_lq_mem_index_list[Dmem2proc_data_tag]].mem_size == HALF) begin
                load_data[31:16] = {(16){load_data[15]}};
            end
        end
		// $display("AFTER PROCESS: %h", load_data);
    end

    assign lq_entry_count = $countones(lq_valid_mem);

    logic [`N_BIT:0]                 count_pick_index;
    logic [`N-1:0]                   lq_pick_index_valid;
    logic [`N-1:0][`LQ_ENTRY_BIT:0] lq_pick_index;
    DATA  [`N-1:0]                   lq_tmp_data;
    int flag;
    int temp;

    always_comb begin
        lq_empty_num = 0;
        lq_empty_num = `LQ_SZ - $countones(lq_valid_mem) + count_pick_index;
    end

    // always_comb begin
    //     // $display("LQ count: %d", lq_entry_count);
    // end

    always_comb begin
        lq_pick_index_valid = '0;
        lq_pick_index       = '{default: 0};
        count_pick_index    = 0;
        lq_tmp_data         = '{default: 0};
        access_mem_index    = -1;
        flag                = 0;
        temp                = 0;

		// $display("time: %d, mispredict: %b", $time, mispredict_branch_enable);
        for (int i = 0; i < `LQ_SZ; ++i) begin: LQ_loop
            // $display("@@@@ index: %d; lq_valid_mem: %d, lq_ready_mem: %d, lq_command_enable: %d", i, lq_valid_mem[i], lq_ready_mem[i], lq_command_enable[i]);
            if (lq_valid_mem[i] 
                && !lq_ready_mem[i] 
                && !lq_command_enable[i]
                && (!mispredict_branch_enable || (lq_entry_packet[i].issue_packet.branch_mask&target_branch_mask) === 0)) begin
				// $display("time: %d, LQ PICK LOGIC: i: %d, mispredict: %b, branch_mask: %b, target_branch_mask: %b", $time, i, mispredict_branch_enable, lq_entry_packet[i].issue_packet.branch_mask, target_branch_mask);
                flag = 0;
                temp = tail;
                //while (!empty) begin: SQ_loop
                for (int j = 0; j < `SQ_SZ; ++j) begin
                    if (empty) begin
                        break;
                    end
                    temp = (temp + `SQ_SZ - 1) % `SQ_SZ;
                    if (valid_mem[temp] && ready_mem[temp]) begin
                        if (entry_packet[temp].alu_result[15:3] === lq_entry_packet[i].alu_result[15:3]) begin
                            // $display("SQ QUERY: IF1: temp: %d, entry_rob_index: %d, rob_head: %d, lq_i: %d, lq_entry_rob_index: %d", temp, entry_rob_index[temp], rob_head, i, lq_entry_packet[i].rob_index);
                            if ((entry_rob_index[temp] >= rob_head && lq_entry_packet[i].rob_index > entry_rob_index[temp]) || 
								(lq_entry_packet[i].rob_index < rob_head && lq_entry_packet[i].rob_index > entry_rob_index[temp]) || 
								(lq_entry_packet[i].rob_index < rob_head && entry_rob_index[temp] >= rob_head)) begin
                                // $display("!!!!!!");
                                flag = 1;
                                break;
                            end
                        end 
                        // else if (entry_packet[temp].alu_result[15:3] === lq_entry_packet[i].alu_result[15:3]) begin
                        //     flag = 1;
                        //     break;
                        // end
                    end else if (valid_mem[temp] && !ready_mem[temp]) begin
                        // $display("SQ QUERY: IF2: temp: %d, entry_rob_index: %d, rob_head: %d, lq_i: %d, lq_entry_rob_index: %d", temp, entry_rob_index[temp], rob_head, i, lq_entry_packet[i].rob_index);
                        if ((entry_rob_index[temp] >= rob_head && lq_entry_packet[i].rob_index > entry_rob_index[temp]) || 
							(lq_entry_packet[i].rob_index < rob_head && lq_entry_packet[i].rob_index > entry_rob_index[temp]) ||
							(lq_entry_packet[i].rob_index < rob_head && entry_rob_index[temp] >= rob_head)) begin
                            flag = 1;
                            break;
                        end
                    end
                    if (temp == head) begin
                        break;
                    end
                end
                if (!flag || empty) begin
                    access_mem_index = i;
                    // $display("LQ DATA: MEMACCESS; index: %d, LOAD ADDR: %h, NPC: %h", access_mem_index, lq_entry_packet[i].alu_result, lq_entry_packet[i].issue_packet.decoded_inst.NPC);
                    break;
                end
            end
        end

        for (int i = 0; i < `LQ_SZ; ++i) begin: LQ_loop
            if (lq_valid_mem[i] && lq_ready_mem[i] && (!mispredict_branch_enable || (lq_entry_packet[i].issue_packet.branch_mask&target_branch_mask) === 0)) begin
                lq_pick_index_valid [count_pick_index] = 1;
                lq_pick_index       [count_pick_index] = i;
                count_pick_index = count_pick_index + 1;
            end else if (lq_valid_mem[i] && !lq_ready_mem[i] && (!mispredict_branch_enable || (lq_entry_packet[i].issue_packet.branch_mask&target_branch_mask) === 0)) begin
                temp = tail;
                //while (!empty) begin
                for (int j = 0; j < `SQ_SZ; ++j) begin
                    if (empty) begin
                        break;
                    end
                    temp = (temp + `SQ_SZ - 1) % `SQ_SZ;
                    if (valid_mem[temp] && 
							((entry_rob_index[temp] >= rob_head && lq_entry_packet[i].rob_index > entry_rob_index[temp]) || 
							 (lq_entry_packet[i].rob_index < rob_head && lq_entry_packet[i].rob_index > entry_rob_index[temp]) || 
							 (lq_entry_packet[i].rob_index < rob_head && entry_rob_index[temp] >= rob_head))) begin
                        if (ready_mem[temp]) begin
                            if (entry_packet[temp].alu_result === lq_entry_packet[i].alu_result) begin
                                // $display("LQ Data: store bypass: %b",entry_packet[temp].rs2_value);
                                lq_pick_index_valid[count_pick_index] = 1;
                                lq_pick_index      [count_pick_index] = i;
                                lq_tmp_data        [count_pick_index] = entry_packet[temp].rs2_value;
                                if (lq_entry_packet[i].rd_unsigned) begin
                                    // unsigned: zero-extend the data
                                    if (lq_entry_packet[i].mem_size == BYTE) begin
                                        lq_tmp_data[count_pick_index][31:8]  = 0;
                                    end else if (lq_entry_packet[i].mem_size == HALF) begin
                                        lq_tmp_data[count_pick_index][31:16] = 0;
                                    end
                                end else begin
                                    // signed: sign-extend the data
                                    if (lq_entry_packet[i].mem_size == BYTE) begin
                                        lq_tmp_data[count_pick_index][31:8]  = {(24){lq_tmp_data[count_pick_index][7]}};
                                    end else if (lq_entry_packet[i].mem_size == HALF) begin
                                        lq_tmp_data[count_pick_index][31:16] = {(16){lq_tmp_data[count_pick_index][15]}};
                                    end
                                end
                                count_pick_index = count_pick_index + 1;
                                break;
                            end
                            // else if (entry_packet[temp].alu_result[15:3] === lq_entry_packet[i].alu_result[15:3]) begin
                            //     break;
                            // end
                        end else begin
                            break;
                        end
                    end
                    if (temp == head) begin
                        break;
                    end
                end
            end
            if (count_pick_index >= `N) begin
                break;
            end
        end
        // $display("count_pick_index: %d", count_pick_index);
    end

    // always_comb begin
    //     for (int i = 0; i < count_pick_index; ++i) begin
    //         if (lq_pick_index_valid[i]) begin
    //             // $display("LQ DATA: bypass data: %b", lq_tmp_data[i]);
    //         end 
    //     end
    // end

    DATA Dcache_data_out;
    ADDR process_addr_dcache;
    MEM_BLOCK process_data_dcache;
    // Read data from memory and sign extend the proper bits
    always_comb begin
        process_data_dcache = '0;
        process_addr_dcache = lq_entry_packet[access_mem_index].alu_result;
        case (lq_entry_packet[access_mem_index].mem_size)
            BYTE:   process_data_dcache = {56'b0, mem_block_read_lw.byte_level[process_addr_dcache[2:0]]};
            HALF:   process_data_dcache = {48'b0, mem_block_read_lw.half_level[process_addr_dcache[2:1]]};
            WORD:   process_data_dcache = {32'b0, mem_block_read_lw.word_level[process_addr_dcache[2]]};
            DOUBLE: process_data_dcache = mem_block_read_lw;
        endcase
        Dcache_data_out = process_data_dcache[31:0];
		// $display("DMEM DATA: %h, Dcache_data_out: %h", Dmem2proc_data, Dcache_data_out);
        if (lq_entry_packet[access_mem_index].rd_unsigned) begin
            // unsigned: zero-extend the data
            if (lq_entry_packet[access_mem_index].mem_size == BYTE) begin
                Dcache_data_out[31:8]  = 0;
            end else if (lq_entry_packet[access_mem_index].mem_size == HALF) begin
                Dcache_data_out[31:16] = 0;
            end
        end else begin
            // signed: sign-extend the data
            if (lq_entry_packet[access_mem_index].mem_size == BYTE) begin
                Dcache_data_out[31:8]  = {(24){Dcache_data_out[7]}};
            end else if (lq_entry_packet[access_mem_index].mem_size == HALF) begin
                Dcache_data_out[31:16] = {(16){Dcache_data_out[15]}};
            end
        end
		// $display("AFTER PROCESS: %h", Dcache_data_out);
    end

    MEM_BLOCK delay_sw_data, next_delay_sw_data;

    
    
    always_comb begin
        next_lq_entry_packet   = lq_entry_packet;
        next_lq_valid_mem      = lq_valid_mem;
        next_lq_ready_mem      = lq_ready_mem; 
        next_lq_command_enable = lq_command_enable;
        lq_output_packet       = '{default: 0};
        next_lq_mem_index_list = current_lq_mem_index_list;
        next_mem_tag_list      = current_mem_tag_list;
		next_lq_trans_tag      = lq_trans_tag;

        next_mem_tag_addr_list = current_mem_tag_addr_list;
        // next_mem_tag_memsize_list = current_mem_tag_memsize_list;

        next_store_mem_tag = store_mem_tag;

        // RECEIVE DATA FROM MEM lw
        if (got_mem_data_lw) begin // If data came from memory, meaning tag matches
            // $display("LQ DATA: MEMRECEIVE; data_tag: %b, index: %b, NPC: %h", Dmem2proc_data_tag, current_lq_mem_index_list[Dmem2proc_data_tag], lq_entry_packet[current_lq_mem_index_list[Dmem2proc_data_tag]].issue_packet.decoded_inst.NPC); 
            // $display("@@@@@ lq_entry_count: %d, lq_valid_mem: %b, lq_ready_mem: %b", lq_entry_count, lq_valid_mem, lq_ready_mem);
        
            next_lq_entry_packet   [current_lq_mem_index_list[Dmem2proc_data_tag]].alu_result = load_data;
			// $display("LOAD DATA: %h", load_data);
            next_lq_ready_mem      [current_lq_mem_index_list[Dmem2proc_data_tag]] = 1;
            next_mem_tag_list      [Dmem2proc_data_tag] = 0;
            next_lq_mem_index_list [Dmem2proc_data_tag] = 0;
			next_lq_command_enable [current_lq_mem_index_list[Dmem2proc_data_tag]] = 0;
			next_lq_trans_tag      [current_lq_mem_index_list[Dmem2proc_data_tag]] = 0;

            next_mem_tag_addr_list[Dmem2proc_data_tag] = 0;
            // next_mem_tag_memsize_list[Dmem2proc_data_tag] = 0;
        end

        if (got_mem_data_sw) begin // If data came from memory, meaning tag matches
            next_store_mem_tag = 0;
        end

        if (Dcache_load_valid_out) begin
            next_lq_entry_packet[access_mem_index].alu_result = Dcache_data_out;
            next_lq_ready_mem      [access_mem_index] = 1;
        end

        // PICK COMPLETE LW
        for (int i = 0; i < count_pick_index; ++i) begin
            if (i >= `N) begin
				break;
			end
            if (lq_pick_index_valid[i]) begin
                lq_output_packet[i] = lq_entry_packet[lq_pick_index[i]];
                lq_output_packet[i].alu_result = lq_ready_mem[lq_pick_index[i]] ? lq_output_packet[i].alu_result : lq_tmp_data[i];
                next_lq_valid_mem   [lq_pick_index[i]] = 0;
                next_lq_ready_mem   [lq_pick_index[i]] = 0;
                next_lq_entry_packet[lq_pick_index[i]] = '{default: 0};
                // $display("LQ DATA: ISSUE; index: %d, instNPC: %h", lq_pick_index[i], lq_output_packet[i].issue_packet.decoded_inst.NPC);
				if (lq_command_enable[lq_pick_index[i]] && lq_trans_tag[lq_pick_index[i]] > 0) begin
					next_mem_tag_list     [lq_trans_tag[lq_pick_index[i]]] = 0;
					next_lq_mem_index_list[lq_trans_tag[lq_pick_index[i]]] = 0;
                    next_mem_tag_addr_list[lq_trans_tag[lq_pick_index[i]]] = 0;
                    // next_mem_tag_memsize_list[lq_trans_tag[lq_pick_index[i]]] = 0;
				end
				next_lq_trans_tag     [lq_pick_index[i]] = 0;
                next_lq_command_enable[lq_pick_index[i]] = 0;
            end
        end

        // RECORD MEM REQUEST
        if (sq_Dmem_command == MEM_STORE && store_mem_tag == 0 && !delay_sw_enable && !Dcache_store_valid_out) begin
            next_store_mem_tag = Dmem2proc_transaction_tag;
        end else if (Dmem_command == MEM_LOAD) begin
            // $display("Update MEM TAG: trans_tag: %b, tag: %b", Dmem2proc_transaction_tag, current_lq_mem_index);
            next_mem_tag_list      [Dmem2proc_transaction_tag] = Dmem2proc_transaction_tag;
            next_lq_mem_index_list [Dmem2proc_transaction_tag] = access_mem_index;
            next_mem_tag_addr_list [Dmem2proc_transaction_tag] = lq_entry_packet[access_mem_index].alu_result;
            // next_mem_tag_memsize_list[Dmem2proc_transaction_tag] = lq_entry_packet[access_mem_index].mem_size;
            next_lq_command_enable [access_mem_index]          = 1;
			next_lq_trans_tag      [access_mem_index]          = Dmem2proc_transaction_tag;
            // $display("@@@ %h", lq_entry_packet[access_mem_index].alu_result);
        end
        
        // GET LW PACKET
        for (int i = 0; i < `N ; ++i) begin
            if (complete_execute_packet[i].valid && complete_execute_packet[i].issue_packet.decoded_inst.rd_mem) begin
                for (int j = 0; j < `LQ_SZ; ++j) begin
                    if (!next_lq_valid_mem[j]) begin
                        next_lq_valid_mem     [j] = 1;
                        next_lq_entry_packet  [j] = complete_execute_packet[i];
                        next_lq_ready_mem     [j] = 0;
                        next_lq_command_enable[j] = 0;
                        // $display("LQ DATA: GET; index: %d, instNPC: %h", j, complete_execute_packet[i].issue_packet.decoded_inst.NPC);
                        break;
                    end
                end
            end
        end

        // BRANCH RESOLVE
		if(resolve_branch_enable) begin
			for (int i = 0; i < `LQ_SZ; ++i) begin
				if (next_lq_valid_mem[i] && (next_lq_entry_packet[i].issue_packet.branch_mask&resolve_branch_mask) !== 0) begin
					next_lq_entry_packet[i].issue_packet.branch_mask = next_lq_entry_packet[i].issue_packet.branch_mask & (~resolve_branch_mask);
				end
			end
		end

        // BRANCH MISPREDICT
        if (mispredict_branch_enable) begin
			// $display("time: %d, LQ DATA: MISPREDICT;", $time);
            for (int i = 0; i < `LQ_SZ; ++i) begin
                if (next_lq_valid_mem[i] && ((next_lq_entry_packet[i].issue_packet.branch_mask&target_branch_mask) !== 0)) begin
					// $display("LQ DATA: i: %d, LOAD ADDR: %h, ROB: %d", i, next_lq_entry_packet[i].alu_result, next_lq_entry_packet[i].rob_index);
                    next_lq_valid_mem     [i] = 0;
                    next_lq_ready_mem     [i] = 0;
					next_lq_command_enable[i] = 0;
                    next_lq_entry_packet  [i] = '{default: 0};
					if (next_lq_trans_tag[i] > 0) begin
						next_mem_tag_list     [next_lq_trans_tag[i]] = 0;
						next_lq_mem_index_list[next_lq_trans_tag[i]] = 0;
					end
					next_lq_trans_tag[i] = 0;
                end
            end
        end
    end

    // always_comb begin
	// 	// $display("DMEM_COMMAND: %d, DMEM_ADDR: %h", Dmem_command, Dmem_addr);
    //     for (int i = 0; i < `SQ_SZ; ++i) begin
    //         // $display("SQ DATA: ROB INDEX; head: %b, tail: %b, valid: %d, ready: %d, index: %d, ROB: %d, STORE ADDR: %h, STORE DATA: %d", i==head, i==tail, valid_mem[i], ready_mem[i], i, entry_rob_index[i], entry_packet[i].alu_result, entry_packet[i].rs2_value);
    //     end
    //     for (int i = 0; i < `LQ_SZ; ++i) begin
    //         // $display("LQ DATA: ROB INDEX; index: %d, LOAD ADDR: %h, ROB: %d, valid: %b, ready: %b, command_enable: %b", i, lq_entry_packet[i].alu_result, lq_entry_packet[i].rob_index, lq_valid_mem[i], lq_ready_mem[i], lq_command_enable[i]);
    //     end
    // end


    logic [12-`DCACHE_LINE_BITS:0] current_read_tag;
	logic [`DCACHE_LINE_BITS-1:0] current_read_index;
 
    logic [12-`DCACHE_LINE_BITS:0] current_write_tag;
    logic [`DCACHE_LINE_BITS -1:0] current_write_index;

    // assign {current_write_tag, current_write_index} = (sq_Dmem_command == MEM_STORE ? sq_Dmem_addr[15:3] : '0);
	// assign {current_read_tag , current_read_index}  = (lq_Dmem_command == MEM_LOAD  ? lq_Dmem_addr[15:3] : '0);
    // assign {current_write_tag, current_write_index} = sq_Dmem_addr[15:3];
    assign {current_write_tag, current_write_index} = entry_packet[head].alu_result[15:3];
    assign {current_read_tag , current_read_index}  = lq_Dmem_addr[15:3];

    DCACHE_TAG [`DCACHE_LINES-1:0] dcache_tags;
    DCACHE_TAG [`DCACHE_LINES-1:0] next_dcache_tags;

    logic [12-`DCACHE_LINE_BITS:0] temp_write_tag;
    logic [`DCACHE_LINE_BITS-1:0] temp_write_index;
    ADDR temp_addr;

    assign Dcache_load_valid_out =  access_mem_index != -1 &&
									dcache_tags[current_read_index].valid &&
								   (dcache_tags[current_read_index].tags == current_read_tag);

    assign Dcache_store_valid_out = valid_mem[head] && !empty && ready_mem[head] && dcache_tags[current_write_index].valid &&
								   (dcache_tags[current_write_index].tags == current_write_tag);

    logic we_enable;
    logic [`DCACHE_LINE_BITS -1:0] we_addr;


    logic [`DCACHE_LINE_BITS-1:0] delay_lw_index;
    MEM_BLOCK delay_lw_data;
    ADDR delay_lw_addr;
    MEM_SIZE delay_lw_size;
    MEM_TAG delay_lw_tag;

    logic next_delay_lw_enable;
    logic [`DCACHE_LINE_BITS-1:0] next_delay_lw_index;
    MEM_BLOCK next_delay_lw_data;
    ADDR next_delay_lw_addr;
    MEM_SIZE next_delay_lw_size;
    MEM_TAG next_delay_lw_tag;

    always_comb begin
        Dmem_command = MEM_NONE;
        Dmem_size = 0;
        Dmem_addr = 0;
        Dmem_store_data = '0;
        mem_block_write_to_cache = '0;
        we_enable = 0;
        we_addr = '0;
        byte_addr = '0;

        next_dcache_tags = dcache_tags;

        if (sq_Dmem_command == MEM_STORE && Dcache_store_valid_out) begin
            byte_addr = sq_Dmem_addr[2:0];
            mem_block_write_to_cache = mem_block_read_sw;
            case (sq_Dmem_size)
                BYTE:   mem_block_write_to_cache.byte_level[byte_addr[2:0]] = sq_Dmem_store_data[7:0];
                HALF:   mem_block_write_to_cache.half_level[byte_addr[2:1]] = sq_Dmem_store_data[15:0];
                WORD:   mem_block_write_to_cache.word_level[byte_addr[2]]   = sq_Dmem_store_data[31:0];
                DOUBLE: mem_block_write_to_cache                            = sq_Dmem_store_data;
            endcase
            we_enable = 1;
            we_addr = current_write_index;
            Dmem_command = MEM_STORE;
            Dmem_size = DOUBLE;
            Dmem_addr = {sq_Dmem_addr[15:3], 3'b0};
            Dmem_store_data = mem_block_write_to_cache;
        end else if (sq_Dmem_command == MEM_STORE && store_mem_tag == 0 && !delay_sw_enable) begin
            Dmem_command = MEM_LOAD;
            Dmem_size = DOUBLE;
            Dmem_addr = {sq_Dmem_addr[15:3], 3'b0};
        end else if (sq_Dmem_command == MEM_STORE && delay_sw_enable) begin
            Dmem_command = MEM_STORE;
            Dmem_size = DOUBLE;
            Dmem_addr = {sq_Dmem_addr[15:3], 3'b0};
            byte_addr = sq_Dmem_addr[2:0];
            mem_block_write_to_cache = delay_sw_data;
            case (sq_Dmem_size)
                BYTE:   mem_block_write_to_cache.byte_level[byte_addr[2:0]] = sq_Dmem_store_data[7:0];
                HALF:   mem_block_write_to_cache.half_level[byte_addr[2:1]] = sq_Dmem_store_data[15:0];
                WORD:   mem_block_write_to_cache.word_level[byte_addr[2]]   = sq_Dmem_store_data[31:0];
                DOUBLE: mem_block_write_to_cache                            = sq_Dmem_store_data;
            endcase
            we_enable = 1;
            we_addr = current_write_index;
            Dmem_store_data = mem_block_write_to_cache;
            // next_dcache_tags[current_write_index].addr = sq_Dmem_addr;
            next_dcache_tags[current_write_index].tags = current_write_tag;
            // next_dcache_tags[current_write_index].size = DOUBLE;
            next_dcache_tags[current_write_index].valid = 1'b1;
            // $display("MEM STORE: time: %d, ADDR: %h, DATA: %h, SIZE: %b", $time, sq_Dmem_addr, mem_block_write_to_cache, sq_Dmem_size);
        end else if (lq_Dmem_command == MEM_LOAD) begin
            if(!Dcache_load_valid_out) begin
                Dmem_command = MEM_LOAD;
                Dmem_size = DOUBLE;
                Dmem_addr = {lq_Dmem_addr[15:3], 3'b0};
            end
        end

        if (sq_Dmem_command != MEM_STORE && delay_lw_enable && !(dcache_tags[delay_lw_index].valid)) begin
            we_enable = 1'b1;
            we_addr = delay_lw_index;
            mem_block_write_to_cache = delay_lw_data;
            // s[delay_lw_index].addr = delay_lw_addr;
            next_dcache_tags[delay_lw_index].tags = delay_lw_tag;
            // next_dcache_tags[delay_lw_index].size = DOUBLE;
            next_dcache_tags[delay_lw_index].valid = 1'b1;
        end
    end

    always_comb begin
        temp_write_tag = 0;
        temp_write_index = 0;
        temp_addr = 0;

        next_delay_lw_enable = 0;
        next_delay_lw_index = 0;
        next_delay_lw_addr = 0;
        next_delay_lw_data = 0;
        next_delay_lw_size = 0;
        next_delay_lw_tag = 0;
        
        next_delay_sw_enable = 0;
        next_delay_sw_data = '0;

        if (got_mem_data_lw) begin
            temp_addr = current_mem_tag_addr_list[Dmem2proc_data_tag];
            {temp_write_tag, temp_write_index} = temp_addr[15:3];
            next_delay_lw_enable = 1'b1;
            next_delay_lw_index = temp_write_index;
            next_delay_lw_data = Dmem2proc_data;
            next_delay_lw_addr = temp_addr;
            next_delay_lw_size = DOUBLE;
            next_delay_lw_tag = temp_write_tag;
        end

        if (got_mem_data_sw) begin
            next_delay_sw_enable = 1'b1;
            next_delay_sw_data = Dmem2proc_data;
        end
    end



    // Cache
    memDP #(
        .WIDTH     ($bits(MEM_BLOCK)),
        .DEPTH     (`DCACHE_LINES),
        .READ_PORTS(2),
        .BYPASS_EN (0))
    dcache_mem (
        .clock(clock),
        .reset(reset),
        .re   ({1'b1, 1'b1}),
        .raddr({current_read_index, current_write_index}),
        .rdata({mem_block_read_lw, mem_block_read_sw}),
        .we   (we_enable),
        .waddr(we_addr),
        .wdata(mem_block_write_to_cache)
    );
    

    always_ff @(posedge clock) begin
        if (reset) begin
            lq_entry_packet   <= '{default: 0};
            lq_valid_mem      <= '{default: 0};
            lq_ready_mem      <= '{default: 0}; 
            lq_command_enable <= '{default: 0};
			lq_trans_tag      <= '{default: 0};
            last_lq_mem_index <= `LQ_SZ; // These are -1 to get ball rolling when
            miss_outstanding  <= '0;

			current_mem_tag_list      <= '{default: 0};
			current_lq_mem_index_list <= '{default: 0};
            dcache_tags <= '{default: 0};

            current_mem_tag_addr_list <= '{default: 0};
            // current_mem_tag_memsize_list <= '{default: BYTE};

            delay_lw_enable <= 0;
            delay_lw_index <= 0;
            delay_lw_addr <= 0;
            delay_lw_data <= 0;
            delay_lw_size <= 0;
            delay_lw_tag <= 0;

            delay_sw_enable <= 0;
            delay_sw_data <= 0;

            store_mem_tag <= 0;

        end else begin
            // $display("@@@@@ lq_entry_count: %d, lq_valid_mem: %b, lq_ready_mem: %b", lq_entry_count, lq_valid_mem, lq_ready_mem);
            // $display("LSQ: current_lq_mem_index: %b", current_lq_mem_index);
            // $display("delay_sw_enable: %b, store_mem_tag: %b, sq_Dmem_command: %b, Dmem2proc_transaction_tag: %b, Dmem2proc_data_tag: %b, hit: %b", delay_sw_enable, store_mem_tag, sq_Dmem_command, Dmem2proc_transaction_tag, Dmem2proc_data_tag, Dcache_store_valid_out);
            // $display("ROB head: %d", rob_head);
            last_lq_mem_index         <= sq_Dmem_command !== MEM_NONE ? `LQ_SZ : current_lq_mem_index;
            miss_outstanding          <= unanswered_miss;
            current_lq_mem_index_list <= next_lq_mem_index_list;
            current_mem_tag_list      <= next_mem_tag_list;

            lq_entry_packet   <= next_lq_entry_packet;
            lq_valid_mem      <= next_lq_valid_mem;
            lq_ready_mem      <= next_lq_ready_mem; 
            lq_command_enable <= next_lq_command_enable;
			lq_trans_tag      <= next_lq_trans_tag;

            dcache_tags <= next_dcache_tags;
            current_mem_tag_addr_list <= next_mem_tag_addr_list;
            // current_mem_tag_memsize_list <= next_mem_tag_memsize_list;


            delay_lw_enable <= next_delay_lw_enable;
            delay_lw_index <= next_delay_lw_index;
            delay_lw_addr <= next_delay_lw_addr;
            delay_lw_data <= next_delay_lw_data;
            delay_lw_size <= next_delay_lw_size;
            delay_lw_tag <= next_delay_lw_tag;

            delay_sw_enable <= next_delay_sw_enable;
            delay_sw_data <= next_delay_sw_data;

            store_mem_tag <= next_store_mem_tag;
        end
    end


	// always_comb begin
	// 	//$display("time: %d, clock: %b, command: %b, addr: %h, update_mem_tag: %b, sq_Dmem_command: %d, valid_out: %d, trans_tag: %d, rob_head: %d", $time, clock, Dmem_command, Dmem_addr, update_mem_tag, sq_Dmem_command, valid_out, Dmem2proc_transaction_tag, rob_head);
	// 	for (int i = 1; i <= `NUM_MEM_TAGS; ++i) begin
	// 		// $display("Proc: %d, trans_tag: %d, lq_index: %d, write_addr: %h", i, current_mem_tag_list[i], current_lq_mem_index_list[i], lq_entry_packet[current_lq_mem_index_list[i]].alu_result);
	// 	end
	// end
endmodule