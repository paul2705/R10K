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

module dcache (
    input clock,
    input reset,

    // From memory
    input MEM_TAG   Dmem2proc_transaction_tag, // Should be zero unless there is a response
    input MEM_BLOCK Dmem2proc_data,
    input MEM_TAG   Dmem2proc_data_tag,

    // From LSQ
    input MEM_COMMAND        proc2Dcache_command,
	input MEM_SIZE           proc2Dcache_size, 
	input ADDR               proc2Dcache_addr,
	input MEM_BLOCK          proc2Dcache_store_data,
	input [`LSQ_ENTRY_BIT:0] lq_index,

    // To memory
    output MEM_COMMAND proc2Dmem_command,
	output MEM_SIZE    proc2Dmem_size,
    output ADDR        proc2Dmem_addr,
	output MEM_BLOCK   proc2Dmem_store_data,

    // To LSQ
    output MEM_BLOCK                Dcache_data_out, // Data is mem[proc2Icache_addr]
    output logic                    Dcache_load_valid_out, // When valid is high
	output logic [`LSQ_ENTRY_BIT:0] Dcache_to_lq_index,

	output MEM_BLOCK                Dcache_got_mem_data_out,
	output logic                    Dcache_got_mem_data,
	output logic [`LSQ_ENTRY_BIT:0] Dcache_got_mem_lq_index,    

	output logic                    Dcache_store_valid,
	output ADDR                     Dcache_store_addr
);

    // Note: cache tags, not memory tags
    logic [12-`ICACHE_LINE_BITS:0] current_write_tag;
    logic [`ICACHE_LINE_BITS -1:0] current_write_index;
    
	logic [12-`ICACHE_LINE_BITS:0] current_read_tag,   last_read_tag;
	logic [`ICACHE_LINE_BITS -1:0] current_read_index, last_read_index;
	logic                          got_mem_data;
	ADDR                           Dcache_store_addr;

	MEM_TAG [`NUM_MEM_TAGS:1] current_mem_tag_list; // The current memory tag we might be waiting on
	logic   [`NUM_MEM_TAGS:1][12-`ICACHE_LINE_BITS:0] current_read_tag_list;
	logic   [`NUM_MEM_TAGS:1][`ICACHE_LINE_BITS -1:0] current_read_index_list;
	logic   [`NUM_MEM_TAGS:1][`LSQ_ENTRY_BIT:0]       current_read_lq_index_list;

	MEM_TAG [`NUM_MEM_TAGS:1] next_current_mem_tag_list; // The current memory tag we might be waiting on
	logic   [`NUM_MEM_TAGS:1][12-`ICACHE_LINE_BITS:0] next_current_read_tag_list;
	logic   [`NUM_MEM_TAGS:1][`ICACHE_LINE_BITS -1:0] next_current_read_index_list;
	logic   [`NUM_MEM_TAGS:1][`LSQ_ENTRY_BIT:0]       next_current_read_lq_index_list;


    // ---- Cache data ---- //

    ICACHE_TAG [`ICACHE_LINES-1:0] dcache_tags;
    ICACHE_TAG [`ICACHE_LINES-1:0] next_dcache_tags;
	MEM_BLOCK Dcache_temp_line;

    memDP #(
        .WIDTH     ($bits(MEM_BLOCK)),
        .DEPTH     (`DCACHE_LINES),
        .READ_PORTS(2),
        .BYPASS_EN (0))
    icache_mem (
        .clock(clock),
        .reset(reset),
        .re   ('1),
        .raddr({current_read_index, current_write_index}),
        .rdata({Dcache_data_out   , Dcache_temp_line}),
        .we   (got_mem_data ? got_mem_data                                 : Dcache_store_valid),
        .waddr(got_mem_data ? current_write_index_list[Imem2proc_data_tag] : proc2Dcache_addr),
        .wdata(got_mem_data ? Dmem2proc_data                               : proc2Dcache_store_data)
    );
    

    // ---- Addresses and final outputs ---- //

    //assign {current_write_tag, current_write_index} = proc2Icache_prefetch_addr[15:3];
	assign {current_write_tag, current_write_index} = proc2Dcache_command == MEM_STORE ? proc2Dcache_addr[15:3] : 0;
	assign {current_read_tag , current_read_index}  = proc2Dcache_command == MEM_LOAD  ? proc2Dcache_addr[15:3] : 0;

    assign Dcache_load_valid_out =  proc2Dcache_command == MEM_LOAD &&
									dcache_tags[current_read_index].valid &&
								   (dcache_tags[current_read_index].tags == current_read_tag);
	assign Dcache_to_lq_index    = Dcache_load_valid_out ? lq_index : `LSQ_SZ;
	
	assign Dcache_store_valid    =  proc2Dcache_command == MEM_STORE &&
								   !dcache_tags[current_write_index].valid;
	assign Dcache_store_addr     = !Dcache_store_valid ? {dcache_tags[current_write_index].tags, current_write_index, 3'b0} : 0;

    // ---- Main cache logic ---- //
	assign got_mem_data = current_mem_tag_list[Dmem2proc_data_tag] == Dmem2proc_data_tag && Dmem2proc_data_tag != 0;
	assign Dcache_got_mem_data_out = Dmem2proc_data;
	assign Dcache_got_mem_lq_index = current_read_lq_index_list[Dmem2proc_data_tag];

	/*logic miss_outstanding; // Whether a miss has received its response tag to wait on

    logic changed_addr;
    logic update_mem_tag;
    logic unanswered_miss;

    //assign got_mem_data = (current_mem_tag == Imem2proc_data_tag) && (current_mem_tag != 0);
	assign got_mem_data = current_mem_tag_list[Imem2proc_data_tag] == Imem2proc_data_tag && Imem2proc_data_tag != 0;

    assign changed_addr = (current_write_index != last_write_index) || (current_write_tag != last_write_tag);

    // Set mem tag to zero if we changed_addr, and keep resetting while there is
    // a miss_outstanding. Then set to zero when we got_mem_data.
    // (this relies on Imem2proc_transaction_tag being zero when there is no request)
    assign update_mem_tag = changed_addr || miss_outstanding || got_mem_data;

    // If we have a new miss or still waiting for the response tag, we might
    // need to wait for the response tag because dcache has priority over icache
    assign unanswered_miss = changed_addr ? !Icache_prefetch_valid_out :
                                            miss_outstanding && (Imem2proc_transaction_tag == 0);

    // Keep sending memory requests until we receive a response tag or change addresses
    //assign proc2Imem_command = (miss_outstanding && !changed_addr) ? MEM_LOAD : MEM_NONE;
	assign proc2Imem_command = !Icache_prefetch_valid_out && prefetch_depth > 0 ? MEM_LOAD : MEM_NONE;
    //assign proc2Imem_addr    = {proc2Icache_prefetch_addr[31:3],3'b0};
	assign proc2Imem_addr    = {prefetch_PC_addr[31:3],3'b0};*/

	assign proc2Dmem_command    = proc2Dcache_command == MEM_LOAD  && !Dcache_load_valid_out ? MEM_LOAD :
							      proc2Dcache_command == MEM_STORE && !Dcache_store_valid    ? MEM_STORE : MEM_NONE;
	assign proc2Dmem_size       = proc2Dmem_command == MEM_STORE ? DOUBLE            : proc2Dcache_size;
	assign proc2Dmem_addr       = proc2Dmem_command == MEM_STORE ? Dcache_store_addr : proc2Dcache_addr;
	assign proc2Dmem_store_data = proc2Dmem_command == MEM_STORE ? Dcache_temp_line  : proc2Dcache_store_data;

    // ---- Cache state registers ---- //
	int tmp_pos;
	always_comb begin
		next_current_mem_tag_list       = current_mem_tag_list;
		next_current_write_tag_list     = current_write_tag_list;
		next_current_write_index_list   = current_write_index_list;
		next_current_read_lq_index_list = current_read_lq_index_list;
		next_dcache_tags                = dcache_tags;

		if (proc2Dmem_command == MEM_LOAD) begin
		// if (last_update_mem_tag && !last_mem_access_interupt) begin
			//current_mem_tag <= Imem2proc_transaction_tag;
			//$display("Update MEM TAG: trans_tag: %b, tag: %b, index: %b", Imem2proc_transaction_tag, current_write_tag, current_write_index);
			next_current_mem_tag_list       [Dmem2proc_transaction_tag] = Dmem2proc_transaction_tag;
			next_current_read_tag_list      [Dmem2proc_transaction_tag] = current_read_tag;
			next_current_read_index_list    [Dmem2proc_transaction_tag] = current_read_index;
			next_current_read_lq_index_list [Dmem2proc_transaction_tag] = lq_index;
		end
		if (got_mem_data) begin // If data came from memory, meaning tag matches
			//$display("Got MEM DATA: data_tag: %b, tag: %b, index: %b", Imem2proc_data_tag, current_write_tag_list[Imem2proc_data_tag], current_write_index_list[Imem2proc_data_tag]); 
			next_dcache_tags[current_read_index_list[Imem2proc_data_tag]].tags  = current_read_tag_list[Imem2proc_data_tag];
			next_dcache_tags[current_read_index_list[Imem2proc_data_tag]].valid = 1'b1;
			next_current_mem_tag_list[Imem2proc_data_tag] = 0;
		end else if (Dcache_store_valid) begin
			next_dcache_tags[current_write_index].tags  = current_write_tag;
			next_dcache_tags[current_write_index].valid = 1'b1;
		end
	end

    always_ff @(posedge clock) begin
        if (reset) begin
            last_read_index      <= -1; // These are -1 to get ball rolling when
            last_read_tag        <= -1; // reset goes low because addr "changes"
            dcache_tags          <= '0; // Set all cache tags and valid bits to 0

			current_mem_tag_list       <= '{default: 0};
			current_read_tag_list      <= '{default: 0};
			current_read_index_list    <= '{default: 0};
			current_read_lq_index_list <= '{default: 0};
			
        end else begin
            last_read_index <= current_read_index;
            last_read_tag   <= current_read_tag;

			current_mem_tag_list       <= next_current_mem_tag_list;
			current_read_tag_list      <= next_current_read_tag_list;
			current_read_index_list    <= next_current_read_index_list;
			current_read_lq_index_list <= next_current_read_lq_index_list; 
			dcache_tags                <= next_dcache_tags;
            
        end
    end
	always_comb begin
		// $display("time: %d, clock: %b, ICache data: command: %b, addr: %d, last_update_mem_tag: %b, trans_tag: %d", $time, clock, proc2Imem_command, proc2Imem_addr, last_update_mem_tag, Imem2proc_transaction_tag);
		// for (int i = 1; i < `NUM_MEM_TAGS; ++i) begin
		// 	$display("Proc: %d, trans_tag: %d, write_addr: %d", i, current_mem_tag_list[i], {current_write_tag_list[i], current_write_index_list[i], 3'b0});
		// end
	end

endmodule // icache
