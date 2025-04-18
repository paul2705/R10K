/////////////////////////////////////////////////////////////////////////
//                                                                     //
//   Modulename :  icache.sv                                           //
//                                                                     //
//  Description :  The instruction cache module that reroutes memory   //
//                 accesses to decrease misses.                        //
//                                                                     //
/////////////////////////////////////////////////////////////////////////

`include "verilog/sys_defs.svh"

/**
 * A quick overview of the cache and memory:
 *
 * We've increased the memory latency from 1 cycle to 100ns. which will be
 * multiple cycles for any reasonable processor. Thus, memory can have multiple
 * transactions pending and coordinates them via memory tags (different meaning
 * than cache tags) which represent a transaction it's working on. Memory tags
 * are 4 bits long since 15 mem accesses can be live at one time, and only one
 * access happens per cycle.
 *
 * On a request, memory responds with the tag it will use for that transaction.
 * Then, ceiling(100ns/clock period) cycles later, it will return the data with
 * the corresponding tag. The 0 tag is a sentinel value and unused. It would be
 * very difficult to push your clock period past 100ns/15=6.66ns, so 15 tags is
 * sufficient.
 *
 * This cache coordinates those memory tags to speed up fetching reused data.
 *
 * Note that this cache is blocking, and will wait on one memory request before
 * sending another (unless the input address changes, in which case it abandons
 * that request). Implementing a non-blocking cache can count towards simple
 * feature points, but will require careful management of memory tags.
 */

module icache (
    input clock,
    input reset,

    // From memory
    input MEM_TAG   Imem2proc_transaction_tag, // Should be zero unless there is a response
    input MEM_BLOCK Imem2proc_data,
    input MEM_TAG   Imem2proc_data_tag,

    // From fetch stage
    input ADDR [`N-1:0] proc2Icache_addr,

	// From Prefetch stage
	input               take_branch,
	input ADDR          branch_target,
	input               mem_access_interupt,
	//input ADDR          proc2Icache_prefetch_addr,

    // To memory
    output MEM_COMMAND proc2Imem_command,
    output ADDR        proc2Imem_addr,

    // To fetch stage
    output MEM_BLOCK [`N-1:0] Icache_data_out, // Data is mem[proc2Icache_addr]
    output logic [`N-1:0] Icache_valid_out, // When valid is high
	output logic Icache_prefetch_valid_out
);

    // Note: cache tags, not memory tags
    logic [`N-1:0][12-`ICACHE_LINE_BITS:0] current_read_tag;
    logic [`N-1:0][`ICACHE_LINE_BITS -1:0] current_read_index;
    
	logic [12-`ICACHE_LINE_BITS:0] current_write_tag,   last_write_tag;
	logic [`ICACHE_LINE_BITS -1:0] current_write_index, last_write_index;
	logic                          got_mem_data;

	MEM_TAG [`NUM_MEM_TAGS:1] current_mem_tag_list; // The current memory tag we might be waiting on
	logic   [`NUM_MEM_TAGS:1][12-`ICACHE_LINE_BITS:0] current_write_tag_list;
	logic   [`NUM_MEM_TAGS:1][`ICACHE_LINE_BITS -1:0] current_write_index_list;

	MEM_TAG [`NUM_MEM_TAGS:1] next_current_mem_tag_list; // The current memory tag we might be waiting on
	logic   [`NUM_MEM_TAGS:1][12-`ICACHE_LINE_BITS:0] next_current_write_tag_list;
	logic   [`NUM_MEM_TAGS:1][`ICACHE_LINE_BITS -1:0] next_current_write_index_list;

	ADDR      prefetch_PC_addr;
	ADDR next_prefetch_PC_addr;
	int       prefetch_depth;
	int  next_prefetch_depth;

	logic last_mem_access_interupt;


    // ---- Cache data ---- //

    ICACHE_TAG [`ICACHE_LINES-1:0] icache_tags;
    ICACHE_TAG [`ICACHE_LINES-1:0] next_icache_tags;

    memDP #(
        .WIDTH     ($bits(MEM_BLOCK)),
        .DEPTH     (`ICACHE_LINES),
        .READ_PORTS(`N),
        .BYPASS_EN (0))
    icache_mem (
        .clock(clock),
        .reset(reset),
        .re   ({`N{1'b1}}),
        .raddr(current_read_index),
        .rdata(Icache_data_out),
        .we   (got_mem_data),
        .waddr(current_write_index_list[Imem2proc_data_tag]),
        .wdata(Imem2proc_data)
    );
    

    // ---- Addresses and final outputs ---- //

    //assign {current_write_tag, current_write_index} = proc2Icache_prefetch_addr[15:3];
	assign {current_write_tag, current_write_index} = prefetch_PC_addr[15:3];
	generate
		for (genvar i = 0; i < `N; ++i) begin
			assign {current_read_tag[i], current_read_index[i]} = proc2Icache_addr[i][15:3];
		end
	endgenerate

    assign Icache_prefetch_valid_out =  icache_tags[current_write_index].valid &&
                                       (icache_tags[current_write_index].tags == current_write_tag);
	generate
		for (genvar i = 0; i < `N; ++i) begin
			assign Icache_valid_out[i] = icache_tags[current_read_index[i]].valid && 
			                            (icache_tags[current_read_index[i]].tags == current_read_tag[i]);
		end
	endgenerate

    // ---- Main cache logic ---- //
	
	logic miss_outstanding; // Whether a miss has received its response tag to wait on

    logic changed_addr;
    logic update_mem_tag;
    logic unanswered_miss;
	logic change_miss_interupt;

    //assign got_mem_data = (current_mem_tag == Imem2proc_data_tag) && (current_mem_tag != 0);
	assign got_mem_data = current_mem_tag_list[Imem2proc_data_tag] == Imem2proc_data_tag && Imem2proc_data_tag != 0;

    assign changed_addr = (current_write_index != last_write_index) || (current_write_tag != last_write_tag);
	assign change_miss_interupt = (mem_access_interupt != last_mem_access_interupt);

    // Set mem tag to zero if we changed_addr, and keep resetting while there is
    // a miss_outstanding. Then set to zero when we got_mem_data.
    // (this relies on Imem2proc_transaction_tag being zero when there is no request)
    assign update_mem_tag = changed_addr || miss_outstanding || got_mem_data || change_miss_interupt;

    // If we have a new miss or still waiting for the response tag, we might
    // need to wait for the response tag because dcache has priority over icache
    assign unanswered_miss = changed_addr ? !Icache_prefetch_valid_out :
                                            miss_outstanding && (Imem2proc_transaction_tag == 0);

    // Keep sending memory requests until we receive a response tag or change addresses
    //assign proc2Imem_command = (miss_outstanding && !changed_addr) ? MEM_LOAD : MEM_NONE;
	assign proc2Imem_command = !Icache_prefetch_valid_out && prefetch_depth > 0 ? MEM_LOAD : MEM_NONE;
    //assign proc2Imem_addr    = {proc2Icache_prefetch_addr[31:3],3'b0};
	assign proc2Imem_addr    = {prefetch_PC_addr[31:3],3'b0};

    // ---- Cache state registers ---- //
	int tmp_pos;
	always_comb begin
		next_current_mem_tag_list = current_mem_tag_list;
		next_current_write_tag_list = current_write_tag_list;
		next_current_write_index_list = current_write_index_list;
		next_icache_tags = icache_tags;

		if (update_mem_tag && /*last_cycle_Imem_command &&*/ !mem_access_interupt) begin
		// if (last_update_mem_tag && !last_mem_access_interupt) begin
			//current_mem_tag <= Imem2proc_transaction_tag;
			//$display("Update MEM TAG: trans_tag: %b, tag: %b, index: %b", Imem2proc_transaction_tag, current_write_tag, current_write_index);
			next_current_mem_tag_list     [Imem2proc_transaction_tag] = Imem2proc_transaction_tag;
			next_current_write_tag_list   [Imem2proc_transaction_tag] = current_write_tag;
			next_current_write_index_list [Imem2proc_transaction_tag] = current_write_index;
		end
		if (got_mem_data) begin // If data came from memory, meaning tag matches
			//$display("Got MEM DATA: data_tag: %b, tag: %b, index: %b", Imem2proc_data_tag, current_write_tag_list[Imem2proc_data_tag], current_write_index_list[Imem2proc_data_tag]); 
			next_icache_tags[current_write_index_list[Imem2proc_data_tag]].tags  = current_write_tag_list[Imem2proc_data_tag];
			next_icache_tags[current_write_index_list[Imem2proc_data_tag]].valid = 1'b1;
			next_current_mem_tag_list[Imem2proc_data_tag] = 0;
		end

		next_prefetch_PC_addr = prefetch_PC_addr;
		next_prefetch_depth   = prefetch_depth;
		tmp_pos = 0;
		if (take_branch) begin
			next_prefetch_PC_addr = branch_target;
			next_prefetch_depth   = `PREFETCH_DEPTH_INST;
		end else if (mem_access_interupt) begin
			next_prefetch_PC_addr = prefetch_PC_addr;
			//next_prefetch_depth   = `PREFETCH_DEPTH_INST;
		end else begin
			if (prefetch_depth > 0) begin
				next_prefetch_PC_addr = prefetch_PC_addr + 8;
				next_prefetch_depth   = prefetch_depth - 2;
				// $display("ICACHE: PREFETCH, addr: %h, depth: %d",next_prefetch_PC_addr, next_prefetch_depth);
			end
			for (int i = 0; i < `N; ++i) begin
				if (!Icache_valid_out[i]) begin
					for (int j = 1; j <= `NUM_MEM_TAGS; ++j) begin
						if (next_current_mem_tag_list[j] != 0 &&
							next_current_write_tag_list  [j] == current_read_tag  [i] &&
							next_current_write_index_list[j] == current_read_index[i]) begin
							tmp_pos = j;
							break;
						end
					end
					if (tmp_pos == 0) begin
						// $display("ICACHE: FETCH MISS, addr: %h",proc2Icache_addr[i]);
						next_prefetch_PC_addr = proc2Icache_addr[i];
						next_prefetch_depth   = `PREFETCH_DEPTH_INST;
						break;
					end
				end
			end
		end
	end

	logic [12-`ICACHE_LINE_BITS:0] old_write_tag;
	logic [`ICACHE_LINE_BITS -1:0] old_write_index;
	logic last_cycle_Imem_command;
	logic last_update_mem_tag;
    always_ff @(posedge clock) begin
        if (reset) begin
			prefetch_PC_addr <= 0;
			prefetch_depth   <= `PREFETCH_DEPTH_INST;

            last_write_index      <= -1; // These are -1 to get ball rolling when
            last_write_tag        <= -1; // reset goes low because addr "changes"
			old_write_tag         <= -1;
			old_write_index       <= -1;
			last_cycle_Imem_command <= 0;
            miss_outstanding      <= '0;
            icache_tags           <= '0; // Set all cache tags and valid bits to 0
			last_update_mem_tag   <= 0;

			current_mem_tag_list        <= '{default: 0};
			current_write_tag_list      <= '{default: 0};
			current_write_index_list    <= '{default: 0};
			last_mem_access_interupt <= 0;
			
        end else begin
			prefetch_PC_addr <= next_prefetch_PC_addr;
			prefetch_depth   <= next_prefetch_depth;
			last_mem_access_interupt <= mem_access_interupt;
			last_update_mem_tag	  <= update_mem_tag;

            last_write_index <= mem_access_interupt ? -1 : current_write_index;
            last_write_tag   <= mem_access_interupt ? -1 : current_write_tag;
			old_write_tag    <= current_write_tag;
			old_write_index  <= current_write_index;
			last_cycle_Imem_command <= proc2Imem_command != MEM_NONE;
            miss_outstanding <= unanswered_miss;

			current_mem_tag_list <= next_current_mem_tag_list;
			current_write_tag_list <= next_current_write_tag_list;
			current_write_index_list <= next_current_write_index_list;
			icache_tags <= next_icache_tags;
            
        end
    end
	// always_comb begin
	// 	// $display("time: %d, clock: %b, ICache data: command: %b, addr: %d, last_update_mem_tag: %b, trans_tag: %d", $time, clock, proc2Imem_command, proc2Imem_addr, last_update_mem_tag, Imem2proc_transaction_tag);
	// 	// for (int i = 1; i < `NUM_MEM_TAGS; ++i) begin
	// 	// 	$display("Proc: %d, trans_tag: %d, write_addr: %d", i, current_mem_tag_list[i], {current_write_tag_list[i], current_write_index_list[i], 3'b0});
	// 	// end
	// end

endmodule // icache