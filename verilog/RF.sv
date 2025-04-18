/////////////////////////////////////////////////////////////////////////
//                                                                     //
//   Modulename :  stage_issue.sv                                      //
//                                                                     //
//  Description :             //
//                                                                     //
/////////////////////////////////////////////////////////////////////////

`include "sys_defs.svh"
`include "ISA.svh"

module RF(
    input              clock,           // system clock
    input              reset,           // system reset

    input [`N-1:0]                 rs_issue_valid,
    input RS_ENTRY_PACKET [`N-1:0] issue_packet,

    input [`N-1:0]                           wb_regfile_en,   // Reg write enable from WB Stage
	input EXECUTION_COMPLETE_PACKET [`N-1:0] wb_execute_packet,
    //input [`PR_BIT-1:0]  wb_regfile_idx,  // Reg write index from WB Stage
    //input DATA           wb_regfile_data, // Reg write data from WB Stage

    output ISSUE_EXECUTION_PACKET [`N-1:0] rf_packet
);

	logic [`N-1:0][`PR_BIT-1:0] wb_regfile_idx;
	DATA  [`N-1:0]              wb_regfile_data;

	generate
		for (genvar i = 0; i < `N; ++i) begin
			assign wb_regfile_idx [i] = wb_execute_packet[i].issue_packet.destination_tag;
			assign wb_regfile_data[i] = wb_execute_packet[i].issue_packet.decoded_inst.uncond_branch ? wb_execute_packet[i].issue_packet.decoded_inst.NPC : wb_execute_packet[i].alu_result;
		end
	endgenerate

	DATA  [`N-1:0]              read_out_rs1_data, read_out_rs2_data;
	logic [`N-1:0][`PR_BIT-1:0] read_idx_rs1, read_idx_rs2;
	generate 
		for (genvar i = 0; i < `N; ++i) begin
			assign read_idx_rs1[i] = issue_packet[i].operand1_tag;
			assign read_idx_rs2[i] = issue_packet[i].operand2_tag;
			assign rf_packet[i].issue_packet = issue_packet[i];
			assign rf_packet[i].valid        = issue_packet[i].busy && rs_issue_valid[i];
			assign rf_packet[i].rs1_value    = read_out_rs1_data[i];
			assign rf_packet[i].rs2_value    = read_out_rs2_data[i];

			// always_comb begin
			//     $display("RF data: rf_packet.valid: %b", rf_packet.valid);
			// end
		end
	endgenerate

		// Instantiate the register file
	regfile regfile_0 (
	    .clock  (clock),
		.read_idx_1 (read_idx_rs1),
		.read_idx_2 (read_idx_rs2),
        
		.write_en   (wb_regfile_en),
	    .write_idx  (wb_regfile_idx),
		.write_data (wb_regfile_data),

		.read_out_1 (read_out_rs1_data),
		.read_out_2 (read_out_rs2_data)
	);


endmodule // stage_id
