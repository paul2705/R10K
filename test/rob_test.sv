// ROB testbench is fully implemented for Milestone 1
`include "sys_defs.svh"

module ROB_sva 
(
    input clock, 
	input reset,

	input               dispatch_enable,
	input INST          dispatch_inst,
	input [`PR_BIT-1:0] dispatch_destination_register_tag,
	input [`PR_BIT-1:0] dispatch_destination_register_old_tag,
    input               dispatch_valid,

	input                      complete_enable,
	input [`ROB_ENTRY_BIT-1:0] complete_rob_index,

	input logic            to_retire_rob_valid,
	input ROB_ENTRY_PACKET to_retire_rob_entry,

	input                  retire_enable,
    input                  retire_valid,

	input rob_full,
    input [$clog2(`ROB_SZ)-1:0] rob_tail
);

    int entry_count;
    int retire_count;
    logic  [`ROB_SZ-1:0] complete_c;

    logic dispatch_valid_c, retire_valid_c, to_retire_rob_valid_c;

    assign dispatch_valid_c = dispatch_enable && (entry_count != `ROB_SZ || retire_enable);
    assign retire_valid_c = retire_enable && (entry_count != 0) && (complete_c[retire_count % `ROB_SZ] == 1);
    assign to_retire_rob_valid_c = (complete_c[retire_count % `ROB_SZ] == 1);

    always_ff @(posedge clock) begin
        $display("to_retire_rob_entry.inst: %b, entry_count: %b, retire_count: %b", to_retire_rob_entry.inst, entry_count, retire_count);
        if (reset) begin
            entry_count  <= 0;
            retire_count <= 0;
            complete_c   <= '0;
        end else begin
            entry_count <= entry_count +
                       (dispatch_enable && entry_count != `ROB_SZ ? 1-retire_valid_c : 0) -
                       (retire_enable && entry_count != 0 ? 1-dispatch_valid_c : 0);
            retire_count <= retire_valid_c ? retire_count + 1 : retire_count;
            
            if (complete_enable) begin
                complete_c[complete_rob_index] <= 1;
            end
            if (retire_enable) begin
                complete_c        [retire_count % `ROB_SZ] <= 0;
            end
        end
    end

    task exit_on_error;
        begin
            $display("\n\033[31m@@@ Failed at time %4d\033[0m\n", $time);
            $finish;
        end
    endtask

    clocking cb @(posedge clock);
        // retire_valid asserted if and only if retire_en=1 and ROB is not empty
        property retire_valid_correct;
            retire_valid_c iff retire_valid;
        endproperty

        // dispatch_valid asserted if and only if dispatch_en=1 and ROB not full
        property dispatch_valid_correct;
            dispatch_valid_c iff dispatch_valid;
        endproperty


        // rob_to_retire_valid asserted if and only if there is an instruction ready to retire
        property rob_to_retire_valid_correct;
            to_retire_rob_valid_c iff to_retire_rob_valid;
        endproperty

        // full asserted if and only if ROB is full
        property full_correct;
            rob_full iff entry_count == `ROB_SZ;
        endproperty

        property dispatch_retire_correctly;
            
            INST inst;
            logic [`PR_BIT-1:0] tag;
            logic [`PR_BIT-1:0] old_tag;
            int idx;

            disable iff (reset) (dispatch_valid, inst=dispatch_inst, tag=dispatch_destination_register_tag,
             old_tag=dispatch_destination_register_old_tag, idx=(retire_count+entry_count)) // value is written
            ##[1:$] (retire_valid && retire_count === idx) // wait for previous entries to be retire
            |-> to_retire_rob_entry.inst === inst && to_retire_rob_entry.tag === tag 
                && to_retire_rob_entry.old_tag === old_tag && to_retire_rob_entry.complete === 1
                && complete_c[to_retire_rob_entry.index] === 1; // ensure correct value out
        endproperty

        property complete_correct;
            to_retire_rob_valid |-> complete_c[to_retire_rob_entry.index] === 1
                                    && to_retire_rob_entry.complete === 1;
        endproperty

        property retire_valid_live;
            disable iff (reset) retire_enable |-> s_eventually retire_valid;
        endproperty

        property dispatch_valid_live;
            disable iff (reset) dispatch_enable |-> s_eventually dispatch_valid;
        endproperty

    endclocking

    // Assert properties
    ValidRe:    assert property(cb.retire_valid_correct)          else exit_on_error;
    ValidDs:    assert property(cb.dispatch_valid_correct)        else exit_on_error;
    ValidFull:  assert property(cb.full_correct)                  else exit_on_error;
    ValidCm:    assert property(cb.complete_correct)              else exit_on_error;
    ValidRtr:   assert property(cb.rob_to_retire_valid_correct)   else exit_on_error;

    DispatchRetireFIFO: assert property(cb.dispatch_retire_correctly) else exit_on_error;

    // Liveness checks
    ReValidLiveness: assert property(cb.retire_valid_live)   else exit_on_error;
    DsValidLiveness: assert property(cb.dispatch_valid_live)   else exit_on_error;
    

endmodule



module testbench;

    logic clock; 
	logic reset;

	logic               dispatch_enable;
	INST                dispatch_inst;
	logic [`PR_BIT-1:0] dispatch_destination_register_tag;
	logic [`PR_BIT-1:0] dispatch_destination_register_old_tag;
    logic               dispatch_valid;

	logic                      complete_enable;
	logic [`ROB_ENTRY_BIT-1:0] complete_rob_index;

	logic            to_retire_rob_valid;
	ROB_ENTRY_PACKET to_retire_rob_entry;

	logic            retire_enable;
    logic            retire_valid;

	logic rob_full;
    logic [$clog2(`ROB_SZ)-1:0] rob_tail;
    int cnt;

    rob rob_test(
        .clock(clock), 
        .reset(reset),

        .dispatch_enable(dispatch_enable),
        .dispatch_inst(dispatch_inst),
        .dispatch_destination_register_tag(dispatch_destination_register_tag),
        .dispatch_destination_register_old_tag(dispatch_destination_register_old_tag),
        .dispatch_valid(dispatch_valid),

        .complete_enable(complete_enable),
        .complete_rob_index(complete_rob_index),

        .to_retire_rob_valid(to_retire_rob_valid),
        .to_retire_rob_entry(to_retire_rob_entry),

        .retire_enable(retire_enable),
        .retire_valid(retire_valid),

        .rob_full(rob_full),
        .rob_tail(rob_tail)
    );

    ROB_sva rob_test_sva (
        .clock(clock), 
        .reset(reset),
        .dispatch_enable(dispatch_enable),
        .dispatch_inst(dispatch_inst),
        .dispatch_destination_register_tag(dispatch_destination_register_tag),
        .dispatch_destination_register_old_tag(dispatch_destination_register_old_tag),
        .dispatch_valid(dispatch_valid),
        .complete_enable(complete_enable),
        .complete_rob_index(complete_rob_index),
        .to_retire_rob_valid(to_retire_rob_valid),
        .to_retire_rob_entry(to_retire_rob_entry),
        .retire_enable(retire_enable),
        .retire_valid(retire_valid),
        .rob_full(rob_full),
        .rob_tail(rob_tail)
    );

    always begin
        #(`CLOCK_PERIOD/2.0);
        clock = ~clock;
    end

    initial begin
        $monitor("Time:%4.0f, dispatch_enable:%b, complete_enable:%b, retire_enable:%b, dispatch_valid:%b, to_retire_rob_entry.complete:%b, FULL:%b",
         $time, dispatch_enable, complete_enable, retire_enable, dispatch_valid, to_retire_rob_entry.complete, rob_full);
        
        dispatch_enable  = 0;
        complete_enable  = 0; 
        retire_enable    = 0;
        clock = 0;
        reset = 0;

        @(negedge clock)
        reset = 1;

        // CASE 0: One instruction propogate through pipeline
        // Dispatch instruction 0
        @(negedge clock)
        reset = 0;
        dispatch_enable = 1;
        dispatch_inst = 32'b1;
        dispatch_destination_register_tag = 10;
        dispatch_destination_register_old_tag = 8;

        // Execute instruction 0
        @(negedge clock)
        dispatch_enable = 0;

        // Complete instruction 0
        @(negedge clock)
        complete_enable = 1;
        complete_rob_index = 0;

        // Retire instruction 0
        @(negedge clock)
        complete_enable = 0;
        retire_enable = 1;

        @(negedge clock)
        reset = 1;
        retire_enable = 0;

        // CASE 1: Dispatch and retire happen at the same cycle
        // Dispatch instruction 0
        @(negedge clock)
        reset = 0;
        dispatch_enable = 1;
        dispatch_inst = 32'b1;
        dispatch_destination_register_tag = 10;
        dispatch_destination_register_old_tag = 8;

        // Execute instruction 0
        @(negedge clock)
        dispatch_enable = 0;

        // Complete instruction 0
        @(negedge clock)
        complete_enable = 1;
        complete_rob_index = 0;

        // Retire instruction 0 and dispatch instruction 1
        @(negedge clock)
        complete_enable = 0;
        retire_enable = 1;
        dispatch_enable = 1;
        dispatch_inst = 32'b1;
        dispatch_destination_register_tag = 20;
        dispatch_destination_register_old_tag = 10;

        @(negedge clock)
        dispatch_enable = 0;
        retire_enable = 0;
        reset = 1;

        // CASE 2: Dispatch ROB untill full
        @(negedge clock)
        reset = 0;
        dispatch_enable = 1;
        dispatch_inst = 32'b1;
        dispatch_destination_register_tag = 10;
        dispatch_destination_register_old_tag = 8;
        while (!rob_full) begin
            @(negedge clock);
        end

        @(negedge clock)
        dispatch_enable = 0;
        retire_enable = 0;
        reset = 1;

        // CASE 3: Continuously dispatch, complete, and retire
        // Cycle 0
        @(negedge clock)
        cnt = 0;
        reset = 0;
        dispatch_enable = 1;
        dispatch_inst = 32'b0;
        dispatch_destination_register_tag = 10;
        dispatch_destination_register_old_tag = 8;

        // cycle 1
        @(negedge clock)
        cnt = 1;
        dispatch_inst = cnt;

        // cycle 2
        @(negedge clock)
        cnt = 2;
        complete_enable = 1;
        complete_rob_index = cnt - 2;
        dispatch_inst = cnt;

        // For loop
        for (int i = 0; i < 512; ++i) begin
            @(negedge clock)
            cnt = (cnt + 1) % `ROB_SZ;
            retire_enable = 1;
            complete_rob_index = (cnt - 2 + `ROB_SZ) % `ROB_SZ;
            dispatch_inst = cnt;
        end

        @(negedge clock)
        dispatch_enable = 0;
        retire_enable = 0;
        cnt = 0;
        reset = 1;


        @(negedge clock)
        dispatch_enable = 0;
        retire_enable = 0;
        cnt = 0;
        reset = 1;



        @(negedge clock)
        @(negedge clock)
        @(negedge clock)

        $display("@@@ Passed");
        $finish;
    end

endmodule
