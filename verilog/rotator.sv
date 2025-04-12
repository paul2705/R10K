
`include "sys_defs.svh"

module rotator #(
    parameter WIDTH      = `N
   )
   (
    input [WIDTH-1:0] in,
    input [$clog2(WIDTH):0] head,
    output logic [WIDTH-1:0] out
   );

   logic [$clog2(WIDTH):0] first;
   assign first = WIDTH - head;
   
   always_comb begin
        for (int i = 0; i < WIDTH; ++i) begin
            if (i < head) begin
                out[first+i] = in[i];
            end else begin
                out[i-head] = in[i];
            end
        end
   end

endmodule // mult_stage
