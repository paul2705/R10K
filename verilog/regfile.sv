/////////////////////////////////////////////////////////////////////////
//                                                                     //
//   Modulename :  regfile.sv                                          //
//                                                                     //
//  Description :  This module creates the Regfile used by the ID and  //
//                 WB Stages of the Pipeline.                          //
//                                                                     //
/////////////////////////////////////////////////////////////////////////

`include "sys_defs.svh"

// P4 TODO: update this with the new parameters from sys_defs
// namely: PHYS_REG_SZ_P6 or PHYS_REG_SZ_R10K

module regfile (
    input         clock, // system clock
    // note: no system reset, register values must be written before they can be read
    input [`N-1:0][`PR_BIT-1:0] read_idx_1,
	input [`N-1:0][`PR_BIT-1:0] read_idx_2,
	input [`N-1:0][`PR_BIT-1:0] write_idx,
    input [`N-1:0]              write_en,
    input DATA [`N-1:0]         write_data,

    output DATA [`N-1:0]        read_out_1,
	output DATA [`N-1:0]        read_out_2
);

    // Intermediate data before accounting for register 0
    DATA [`N-1:0] rdata_1, rdata_2;
    // Don't read or write when dealing with register 0
    logic [`N-1:0] re_1;
	logic [`N-1:0] re_2;
    logic [`N-1:0] we;
	
	logic [`PHYS_REG_SZ_R10K-1:0] re_bucket;
	logic [`PHYS_REG_SZ_R10K-1:0] we_bucket;
	DATA  [`PHYS_REG_SZ_R10K-1:0]  read_data_bucket;
	DATA  [`PHYS_REG_SZ_R10K-1:0] write_data_bucket;
	
	always_comb begin
		re_bucket = 0;
		we_bucket = 0;
		write_data_bucket = '0;
		for (int i = 0; i < `N; ++i) begin
			if (read_idx_1[i] !== `ZERO_REG) begin
				re_bucket[read_idx_1[i]] = 1;
			end
			if (read_idx_2[i] !== `ZERO_REG) begin
				re_bucket[read_idx_2[i]] = 1;
			end
			if (write_idx [i] !== `ZERO_REG) begin
				we_bucket[write_idx [i]] = 1;
				write_data_bucket[write_idx[i]] = write_data[i];
			end
		end
	end

    // Technically we only need 31 registers since reg 0 is hard wired to 0
    // But since we're not grading area, just set size to 32 to make interface
    // easier and avoid having to subtract 1 from all addresses
	generate 
		for (genvar i = 0; i < `PHYS_REG_SZ_R10K; ++i) begin
			memDP #(
				.WIDTH     ($bits(DATA)),
				.DEPTH     (1),
				.READ_PORTS(1),
				.BYPASS_EN (1))
			regfile_mem (
				.clock(clock),
				.reset(1'b0),
				.re   (re_bucket[i]),
				.raddr('0),
				.rdata(read_data_bucket[i]),
				.we   (we_bucket[i]),
				.waddr('0),
				.wdata(write_data_bucket[i])
			);
		end
	endgenerate

	always_comb begin
		for (int i = 0; i < `N; ++i) begin
			if (read_idx_1[i] === `ZERO_REG) begin
				read_out_1[i] = '0;
			end else begin
				read_out_1[i] = read_data_bucket[read_idx_1[i]];
			end
			if (read_idx_2[i] === `ZERO_REG) begin
				read_out_2[i] = '0;
			end else begin
				read_out_2[i] = read_data_bucket[read_idx_2[i]];
			end
		end
	end

endmodule // regfile
