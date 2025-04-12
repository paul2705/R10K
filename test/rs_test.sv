// RS test bench is partially implemented, only see the interface for Milestone 1
`include "sys_defs.svh"

module RS_sva 
(
    input clock,
	input reset,

	input                      dispatch_enable,
	input FETCH_DISPATCH_PACKET  dispatch_decoded_inst,
	input [`PR_BIT-1:0]        dispatch_destination_register_tag,
	input [`PR_BIT-1:0]        dispatch_operand1_register_tag,
	input                      dispatch_operand1_ready,
	input                      dispatch_operand1_valid,
	input [`PR_BIT-1:0]        dispatch_operand2_register_tag,
	input                      dispatch_operand2_ready,
	input                      dispatch_operand2_valid,
	input [`ROB_ENTRY_BIT-1:0] dispatch_rob_index,
	input                      dispatch_valid,

	input                 issue_enable,
	input RS_ENTRY_PACKET to_execute_rs_entry,
	input                            issue_valid,
		
	input               cdb_broadcast_enable,
	input [`PR_BIT-1:0] cdb_broadcast_register_tag,
	input               cdb_broadcast_valid,
	
	input        exception_enable,
	input        exception_valid,

    input rs_full
);

    int entry_count;

    logic  [`PR_BIT-1:0] T_c [`ROB_SZ];
    logic  [`PR_BIT-1:0] T1_c [`ROB_SZ];
    logic  [`PR_BIT-1:0] T2_c [`ROB_SZ];
    logic  [`ROB_SZ-1:0] T1_ready_c;
    logic  [`ROB_SZ-1:0] T2_ready_c;
    logic  [`ROB_SZ-1:0] T1_valid_c;
    logic  [`ROB_SZ-1:0] T2_valid_c;
    logic  [`ROB_SZ-1:0] ready_c;
    logic  [`ROB_SZ-1:0] valid_c;

    generate
    	genvar i;
    	for (i = 0; i < `ROB_SZ; i++) begin
    	    assign ready_c[i] = valid_c 
             && (((T1_ready_c[i] || (cdb_broadcast_enable && T1_c[i] === cdb_broadcast_register_tag)) || !T1_valid_c[i])
             && ((T2_ready_c[i] || (cdb_broadcast_enable && T2_c[i] === cdb_broadcast_register_tag)) || !T2_valid_c[i]));
    	end
	endgenerate

    logic dispatch_valid_c, issue_valid_c, cdb_broadcast_valid_c, exception_valid_c;

    assign exception_valid_c = exception_enable;
    assign dispatch_valid_c = dispatch_enable && (entry_count != `RS_SZ || issue_valid_c);
    assign issue_valid_c = issue_enable && (| ready_c);
    assign cdb_broadcast_valid_c = cdb_broadcast_enable;

    always_ff @(posedge clock) begin
        if (reset) begin
            entry_count  <= 0;
            T_c <= '{default: 0};
            T1_c <= '{default: 0};
            T2_c <= '{default: 0};
            T1_ready_c <= 0;
            T2_ready_c <= 0;
            T1_valid_c <= 0;
            T2_valid_c <= 0;
            valid_c <= 0;
            
        end else begin
            entry_count <= entry_count +
                       (dispatch_enable && entry_count != `RS_SZ ? 1-issue_valid_c : 0) -
                       (issue_enable && entry_count != 0 ? 1-dispatch_valid_c : 0);
            
            if (dispatch_enable) begin
                T_c[dispatch_rob_index] = dispatch_destination_register_tag;
                valid_c[dispatch_rob_index] = 1;
                T1_c[dispatch_rob_index] = dispatch_operand1_register_tag;
                T2_c[dispatch_rob_index] = dispatch_operand2_register_tag;
                T1_ready_c[dispatch_rob_index] = dispatch_operand1_ready;
                T2_ready_c[dispatch_rob_index] = dispatch_operand2_ready;
                T1_valid_c[dispatch_rob_index] = dispatch_operand1_valid;
                T2_valid_c[dispatch_rob_index] = dispatch_operand2_valid;
            end
            
            if (issue_enable) begin
                for (int j = 0; j < `ROB_SZ; ++j) begin
                    if(ready_c[j]) begin
                        valid_c[j] <= 0;
                        break;
                    end
                end
            end
            if (cdb_broadcast_enable) begin
                for(int j = 0; j < `ROB_SZ; ++j) begin
                    if(valid_c[j] && T1_valid_c[j] && T1_c[j] === cdb_broadcast_register_tag) begin
                        T1_ready_c[j] <= 1;
                    end

                    if(valid_c[j] && T2_valid_c[j] && T2_c[j] === cdb_broadcast_register_tag) begin
                        T2_ready_c[j] <= 1;
                    end
                end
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
        // issue_valid asserted if and only if there is something can be issued in RS
        property issue_valid_correct;
            issue_valid_c iff issue_valid;
        endproperty

        // dispatch_valid asserted if and only if dispatch_en=1 and RS has space (or bypass)
        property dispatch_valid_correct;
            dispatch_valid_c iff dispatch_valid;
        endproperty

        // full asserted if and only if RS is full
        property full_correct;
            rs_full iff entry_count == `RS_SZ;
        endproperty

        property dispatch_issue_correctly;
            FETCH_DISPATCH_PACKET decoded_inst;
            logic [`PR_BIT-1:0] tag;
            logic [`PR_BIT-1:0] old_tag;
			logic [`PR_BIT-1:0] t1, t2;
			logic               t1_valid, t2_valid;
            int idx;
        
            disable iff (reset) (dispatch_valid, decoded_inst=dispatch_decoded_inst, 
			    tag=dispatch_destination_register_tag,
			    t1=dispatch_operand1_register_tag, t1_valid=dispatch_operand1_valid, 
			    t2=dispatch_operand2_register_tag, t2_valid=dispatch_operand2_valid, 
			    idx=(dispatch_rob_index)) // value is written
                ##[1:$] (issue_valid && to_execute_rs_entry.rob_index === idx) // wait for previous entries to be retire
                |-> to_execute_rs_entry.decoded_inst === decoded_inst && to_execute_rs_entry.destination_tag === tag 
                    && (to_execute_rs_entry.operand1_tag == t1 || !t1_valid)
					&& (to_execute_rs_entry.operand1_valid == t1_valid)
					&& (to_execute_rs_entry.operand2_tag == t2 || !t2_valid)
					&& (to_execute_rs_entry.operand2_valid == t2_valid)
					&& T1_ready_c[idx] && T2_ready_c[idx]; // ensure correct value out
        endproperty

        // property execute_correctly;
        //     complete_rob_enable |-> executed_c[complete_rob_entry.index] === 1
        //                             && complete_rob_entry.execution_end === 1
        //                             && complete_rob_entry.value === execution_result_c[complete_rob_entry.index]
        //                             && complete_c[complete_rob_entry.index] === 0
        //                             && complete_rob_entry.complete === 0;
        // endproperty

        // property complete_correctly;
        //     retire_rob_enable |-> complete_c[retire_rob_entry.index] === 1
        //                             && retire_rob_entry.complete === 1
        //                             && executed_c[retire_rob_entry.index] === 0
        //                             && retire_rob_entry.execution_end === 0
        //                             && retire_rob_entry.value === execution_result_c[retire_rob_entry.index];
        // endproperty

        // property issue_valid_live;
        //     issue_enable |-> s_eventually issue_valid;
        // endproperty

        // property dispatch_valid_live;
        //     dispatch_enable |-> s_eventually dispatch_valid;
        // endproperty

    endclocking

    // Assert properties
    ValidIs:    assert property(cb.issue_valid_correct)     else exit_on_error;
    ValidDs:    assert property(cb.dispatch_valid_correct)     else exit_on_error;
    ValidFull:  assert property(cb.full_correct)         else exit_on_error;
    DispatchIssue: assert property(cb.dispatch_issue_correctly) else exit_on_error;

    // Liveness checks
    // ReValidLiveness: assert property(cb.retire_valid_live)   else exit_on_error;
    // DsValidLiveness: assert property(cb.dispatch_valid_live)   else exit_on_error;
    

endmodule



module testbench;

    logic clock;
	logic reset;

	logic                      dispatch_enable;
	FETCH_DISPATCH_PACKET      dispatch_decoded_inst;
	logic [`PR_BIT-1:0]        dispatch_destination_register_tag;
	logic [`PR_BIT-1:0]        dispatch_operand1_register_tag;
	logic                      dispatch_operand1_ready;
	logic                      dispatch_operand1_valid;
	logic [`PR_BIT-1:0]        dispatch_operand2_register_tag;
	logic                      dispatch_operand2_ready;
	logic                      dispatch_operand2_valid;
	logic [`ROB_ENTRY_BIT-1:0] dispatch_rob_index;
	logic                      dispatch_valid;

	logic                            issue_enable;
	RS_ENTRY_PACKET                  to_execute_rs_entry;
	logic                            issue_valid;
		
	logic               cdb_broadcast_enable;
	logic [`PR_BIT-1:0] cdb_broadcast_register_tag;
	logic               cdb_broadcast_valid;
	
	logic        exception_enable;
	logic        exception_valid;

    logic rs_full;
    
    int cnt;

    rs rs_test(
        .clock(clock), 
        .reset(reset),

        .dispatch_enable(dispatch_enable),
        .dispatch_decoded_inst(dispatch_decoded_inst),
        .dispatch_destination_register_tag(dispatch_destination_register_tag),
        .dispatch_operand1_register_tag(dispatch_operand1_register_tag),
        .dispatch_operand1_ready(dispatch_operand1_ready),
        .dispatch_operand1_valid(dispatch_operand1_valid),
        .dispatch_operand2_register_tag(dispatch_operand2_register_tag),
        .dispatch_operand2_ready(dispatch_operand2_ready),
        .dispatch_operand2_valid(dispatch_operand2_valid),
        .dispatch_rob_index(dispatch_rob_index),
        .dispatch_valid(dispatch_valid),

        .issue_enable(issue_enable),
		.to_execute_rs_entry(to_execute_rs_entry),
        .issue_valid(issue_valid),

        .cdb_broadcast_enable(cdb_broadcast_enable),
        .cdb_broadcast_register_tag(cdb_broadcast_register_tag),
        .cdb_broadcast_valid(cdb_broadcast_valid),
        
        .exception_enable(exception_enable),
        .exception_valid(exception_valid),

        .rs_full(rs_full)
    );

    RS_sva rs_test_sva (
        .clock(clock), 
        .reset(reset),

        .dispatch_enable(dispatch_enable),
        .dispatch_decoded_inst(dispatch_decoded_inst),
        .dispatch_destination_register_tag(dispatch_destination_register_tag),
        .dispatch_operand1_register_tag(dispatch_operand1_register_tag),
        .dispatch_operand1_ready(dispatch_operand1_ready),
        .dispatch_operand1_valid(dispatch_operand1_valid),
        .dispatch_operand2_register_tag(dispatch_operand2_register_tag),
        .dispatch_operand2_ready(dispatch_operand2_ready),
        .dispatch_operand2_valid(dispatch_operand2_valid),
        .dispatch_rob_index(dispatch_rob_index),
        .dispatch_valid(dispatch_valid),

        .issue_enable(issue_enable),
		.to_execute_rs_entry(to_execute_rs_entry),
        .issue_valid(issue_valid),

        .cdb_broadcast_enable(cdb_broadcast_enable),
        .cdb_broadcast_register_tag(cdb_broadcast_register_tag),
        .cdb_broadcast_valid(cdb_broadcast_valid),
        
        .exception_enable(exception_enable),
        .exception_valid(exception_valid),

        .rs_full(rs_full)
    );

    always begin
        #(`CLOCK_PERIOD/2.0);
        clock = ~clock;
    end

    initial begin
        $monitor("Time:%4.0f, dispatch_enable:%b, issue_enable:%b, dispatch_valid:%b, issue_valid:%b, rs_full:%b",
         $time, dispatch_enable, issue_enable, dispatch_valid, issue_valid, rs_full);
        
        dispatch_enable  = 0;
        issue_enable = 0;
        cdb_broadcast_enable = 0;
        exception_enable = 0;
        clock = 0;
        reset = 0;

        @(negedge clock)
        reset = 1;

        // CASE 0: One instruction propogate through pipeline
        // Dispatch instruction 0
        @(negedge clock)
        reset = 0;
        dispatch_enable  = 1;
        dispatch_decoded_inst = 1;
        dispatch_destination_register_tag = 1;
        dispatch_operand1_register_tag = 2;
        dispatch_operand1_ready = 1;
        dispatch_operand1_valid = 1;
        dispatch_operand2_register_tag = 2;
        dispatch_operand2_ready = 1;
        dispatch_operand2_valid = 1;
        dispatch_rob_index = 0;

        // issue instruction 0
        @(negedge clock)
        dispatch_enable = 0;
        issue_enable = 1;

        @(negedge clock)
        reset = 1;
        issue_enable = 0;

        @(negedge clock)
        @(negedge clock)
        @(negedge clock)

        $display("@@@ Passed");
        $finish;
    end

endmodule
