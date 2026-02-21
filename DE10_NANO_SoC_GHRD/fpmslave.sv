module fpm_slave #(
    parameter int P = 8,
    parameter int Q = 8
) (
    input  logic        clk,
    input  logic        reset,

    input  logic [2:0]  avs_s0_address,
    input  logic        avs_s0_read,
    input  logic        avs_s0_write,
    input  logic        avs_s0_chipselect,   
    output logic        avs_s0_waitrequest,  
    output logic [31:0] avs_s0_readdata,
    input  logic [31:0] avs_s0_writedata,

    output logic [P+Q-1:0] p_out_export
);

    logic [P+Q-1:0] x_in, y_in;
    logic [1:0]     round_in;
    logic           start_in;
    logic [P+Q-1:0] p_out;
    logic [3:0]     oor_out;
    logic           valid_out;
    logic           ready_out;

    fpmult #(P, Q) dut (
        .rst_in_N(~reset), 
        .clk_in(clk),
        .x_in(x_in),
        .y_in(y_in),
        .round_in(round_in),
        .start_in(start_in),
        .p_out(p_out),
        .oor_out(oor_out),
        .valid_out(valid_out),
        .ready_out(ready_out)
    );

    assign p_out_export = p_out;
    assign avs_s0_waitrequest = 1'b0; 

    always_ff @(posedge clk) begin
        if (reset) begin
            x_in <= '0;
            y_in <= '0;
            round_in <= '0;
            start_in <= 1'b0;
        end else begin
            start_in <= 1'b0; 
           if (avs_s0_chipselect && avs_s0_write) begin
                case (avs_s0_address)
                    3'h0: x_in     <= avs_s0_writedata[15:0]; 
                    3'h1: y_in     <= avs_s0_writedata[15:0];
                    3'h2: round_in <= avs_s0_writedata[2:1]; // Moved Rounding here
                    3'h3: start_in <= avs_s0_writedata[0];   // Moved Start here
                endcase
            end
        end
    end

    always_comb begin
        avs_s0_readdata = 32'h0;
        if (avs_s0_chipselect && avs_s0_read) begin
            case (avs_s0_address)
                3'h0: avs_s0_readdata = {16'b0, x_in};      // Readback X
                3'h1: avs_s0_readdata = {16'b0, y_in};      // Readback Y
                3'h4: avs_s0_readdata = {30'b0, ready_out, valid_out};
                3'h5: avs_s0_readdata = {{(32-(P+Q)){1'b0}}, p_out};
                3'h6: avs_s0_readdata = {28'b0, oor_out};
                default: 32'hDEADBEEF;
            endcase
        end
    end

endmodule