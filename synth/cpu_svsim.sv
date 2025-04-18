`ifndef SYNTHESIS

//
// This is an automatically generated file from 
// dc_shell Version V-2023.12-SP5 -- Jul 16, 2024
//

// For simulation only. Do not modify.

module cpu_svsim (
    input clock,     input reset, 
    input MEM_TAG   mem2proc_transaction_tag,     input MEM_BLOCK mem2proc_data,                input MEM_TAG   mem2proc_data_tag,        
    output MEM_COMMAND proc2mem_command,     output ADDR        proc2mem_addr,        output MEM_BLOCK   proc2mem_data,        output MEM_SIZE    proc2mem_size,    
        output COMMIT_PACKET [1-1:0] committed_insts,

                

	output ADDR  fetch_NPC_dbg,
	output DATA  fetch_inst_dbg,
	output logic fetch_valid_dbg,

	output ADDR  fetch_dispatch_NPC_dbg,
	output DATA  fetch_dispatch_inst_dbg,
	output logic fetch_dispatch_valid_dbg,

	output ADDR  dispatch_issue_NPC_dbg,
	output DATA  dispatch_issue_inst_dbg,
	output logic dispatch_issue_valid_dbg,

	output ADDR  issue_execute_NPC_dbg,
	output DATA  issue_execute_inst_dbg,
	output logic issue_execute_valid_dbg,

	output ADDR  execute_complete_NPC_dbg,
	output ADDR  execute_complete_PC_dbg,
	output DATA  execute_complete_inst_dbg,
	output DATA  execute_complete_result_dbg,
	output DATA  execute_complete_tag_dbg,
	output logic execute_complete_valid_dbg,

	output ADDR  complete_retire_NPC_dbg,
	output DATA  complete_retire_inst_dbg,
	output logic complete_retire_valid_dbg
);

                    
        	

  cpu cpu( {>>{ clock }}, {>>{ reset }}, {>>{ mem2proc_transaction_tag }}, 
        {>>{ mem2proc_data }}, {>>{ mem2proc_data_tag }}, 
        {>>{ proc2mem_command }}, {>>{ proc2mem_addr }}, {>>{ proc2mem_data }}, 
        {>>{ proc2mem_size }}, {>>{ committed_insts }}, {>>{ fetch_NPC_dbg }}, 
        {>>{ fetch_inst_dbg }}, {>>{ fetch_valid_dbg }}, 
        {>>{ fetch_dispatch_NPC_dbg }}, {>>{ fetch_dispatch_inst_dbg }}, 
        {>>{ fetch_dispatch_valid_dbg }}, {>>{ dispatch_issue_NPC_dbg }}, 
        {>>{ dispatch_issue_inst_dbg }}, {>>{ dispatch_issue_valid_dbg }}, 
        {>>{ issue_execute_NPC_dbg }}, {>>{ issue_execute_inst_dbg }}, 
        {>>{ issue_execute_valid_dbg }}, {>>{ execute_complete_NPC_dbg }}, 
        {>>{ execute_complete_PC_dbg }}, {>>{ execute_complete_inst_dbg }}, 
        {>>{ execute_complete_result_dbg }}, {>>{ execute_complete_tag_dbg }}, 
        {>>{ execute_complete_valid_dbg }}, {>>{ complete_retire_NPC_dbg }}, 
        {>>{ complete_retire_inst_dbg }}, {>>{ complete_retire_valid_dbg }} );
endmodule
`endif
