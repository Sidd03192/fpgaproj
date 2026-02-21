`timescale 1ns/1ps

module fpmult #(parameter int P = 8, parameter int Q = 8) (
    input  logic rst_in_N,           // synchronous active-low reset
    input  logic clk_in,             // clock
    input  logic [P+Q-1:0] x_in,     // input X; x_in[P+Q-1] is the sign bit
    input  logic [P+Q-1:0] y_in,     // input Y: y_in[P+Q-1] is the sign bit
    input  logic [1:0] round_in,     // rounding mode specifier
    input  logic start_in,           // signal to start multiplication
    output logic [P+Q-1:0] p_out,    // output P: p_out[P+Q-1] is the sign bit
    output logic [3:0] oor_out,      // out-of-range indicator vector
    output logic valid_out,          // the outputs are valid
    output logic ready_out           // the FPM is ready to receive new inputs
);
    localparam int BIAS = (1<<(Q-1))-1;
    logic x_sign, y_sign;
    logic [Q-1:0] x_exponent, y_exponent;
    logic [P-1:0] x_val, y_val;


    logic [2:0] state ; // 5 states. 
    logic  [P-1: 0]multiplicand;
    logic [2*P-1:0] shift_add; // P and A in diagram
    logic [$clog2(P)-1:0] shift_add_counter; // # of multiplication we have to do
    logic sticky;
    logic guard;
    logic round;
    logic [1:0] rounding_mode;
    // results
    logic result_sign;
    logic [Q:0]result_exp; //TODO: edit that to make it bigger
    logic [P-1:0]product; // not final form
    logic [P:0] sum ;
    logic overflow;
 
    logic is_nan_result, is_inf_result;
    logic [P+Q-1:0] nan_value;  // Store NaN to propagate
    // sequential  code
    always@(posedge clk_in or negedge rst_in_N) begin

        if (!rst_in_N) begin
            // reset everything to default
            state <= 0;
            multiplicand <= 0;
            result_sign <= 0;
            result_exp <= 0;
            rounding_mode <= 0;
            product <= 0;
            shift_add <= 0;
            shift_add_counter <= 0;
            valid_out <= 0;
            sticky <= 0;
            sum <= 0;
            ready_out <= 1; //TODO: ask if thsi is good
            oor_out <= 4'b0000;
            is_nan_result <= 0;
            is_inf_result <= 0;
            nan_value <= 0;
            // add any other states / vars we make

        end 
        else begin
            case (state) 
                0: begin // wait for start_in
                    if (start_in) begin
                        x_sign <= x_in[P+Q-1];
                        y_sign <= y_in[P+Q-1];
                        x_exponent <= x_in[P+Q-2: P-1];
                        y_exponent <= y_in[P+Q-2: P-1];
                        result_sign <= x_in[P+Q-1] ^ y_in[P+Q-1];
                        ready_out <= 0;
                        valid_out <= 0;

                        if ((x_in[P+Q-2:P-1] == {Q{1'b1}} && x_in[P-2:0] != 0)) begin  // x is NaN
                            is_nan_result <= 1;
                            is_inf_result <= 0;
                            nan_value <= {x_in[P+Q-1], {Q{1'b1}}, 1'b1, x_in[P-3:0]};
                            state <= 5;
                        end
                        else if ((y_in[P+Q-2:P-1] == {Q{1'b1}} && y_in[P-2:0] != 0)) begin  // y is 
                            is_nan_result <= 1;
                            is_inf_result <= 0;
                            nan_value <= {y_in[P+Q-1], {Q{1'b1}}, 1'b1, y_in[P-3:0]};
                            state <= 5;
                        end
                        else if ((x_in[P+Q-2:P-1] == {Q{1'b1}} && x_in[P-2:0] == 0 && y_in[P+Q-2:0] == 0) ||
                                 (y_in[P+Q-2:P-1] == {Q{1'b1}} && y_in[P-2:0] == 0 && x_in[P+Q-2:0] == 0)) begin  // Inf×0
                            is_nan_result <= 1;
                            is_inf_result <= 0;
                            nan_value <= {x_in[P+Q-1] ^ y_in[P+Q-1], {Q{1'b1}}, 1'b1, {(P-2){1'b0}}};
                            state <= 5;
                        end
                        // Handle inf x fin
                        else if ((x_in[P+Q-2:P-1] == {Q{1'b1}} && x_in[P-2:0] == 0) ||
                                 (y_in[P+Q-2:P-1] == {Q{1'b1}} && y_in[P-2:0] == 0)) begin
                            is_nan_result <= 0;
                            is_inf_result <= 1;
                            state <= 5;
                        end
                        // Normal 
                        else begin
                            is_nan_result <= 0;
                            is_inf_result <= 0;
                            multiplicand <= {(y_in[P+Q-2:P-1] != 0), y_in[P-2:0]};
                            sticky <= 0;
                            sum <= 0;
                            shift_add_counter <= 0;
                            shift_add <= {{P{1'b0}}, (x_in[P+Q-2:P-1] != 0), x_in[P-2:0]};
                            state <= 1;
                            rounding_mode <= round_in;
                        end
                    end

                end
                1: begin
                    // do multiplication here for shift_add Counter times.
                        if (shift_add[0]) begin
                                    shift_add <= {{1'b0, shift_add[2*P-1:P]} + {1'b0, multiplicand}, shift_add[P-1:1]};
                                    // ask if this is chill 
                        end else begin
                            shift_add <= {1'b0, shift_add[2*P-1:1]}; // No add, LSB of multiplier is 0
                        end
                        sum <= 0;
                        if (shift_add_counter < $clog2(P)'(P-2)) begin
                            sticky <= sticky | shift_add[0];
                        end

                        shift_add_counter <= shift_add_counter + 1;

                        if (shift_add_counter >= $clog2(P)'(P-1)) begin
                            state <= 2;
                            guard <= shift_add[P-1]; // setting guard and round
                            round <= shift_add[P-2];
                        end


                end
                2: begin  // adding exponents & determining sign bit
                    // ask if thsi is good TODO
                    // Handle denormal exp specal case.
                    result_exp <= (((Q+1)'(x_exponent == 0 ? (Q+1)'(1) : (Q+1)'(x_exponent))) + ((Q+1)'(y_exponent == 0 ? (Q+1)'(1) : (Q+1)'(y_exponent))) - (Q+1)'(BIAS));
                    result_sign <= x_sign ^ y_sign;
                    state <= 3;
                end

                3: begin // normalize
                               if (result_exp == {1'b0, {Q{1'b1}}} || (result_exp[Q] == 1'b1 && result_exp[Q-1] == 1'b0)) begin
                    state <= 5;
                end
                else if (shift_add == 0) begin
                            product <= 0;
                            result_exp <= 0;
                            // rounding special cases set sticky and round to 0
                            if (rounding_mode == 2'b00 || rounding_mode == 2'b01) begin
                                sticky <= 0;
                                round <= 0;
                            end else if (rounding_mode == 2'b10 && result_sign == 1'b0) begin
                                sticky <= 0;
                                round <= 0;
                            end else if (rounding_mode == 2'b11 && result_sign == 1'b1) begin

                                sticky <= 0;
                                round <= 0;
                            end
                            // else: keep sticky
                            state <= 4;
                    end
                    else if ($signed(result_exp) < 1) begin 
                        // min exponent, need to shift mantissa right until we good.
                        shift_add <= {1'b0, shift_add[2*P-1:1]};
                        result_exp <= result_exp + 1;
                        sticky <= sticky | shift_add[0];
                    end
                    
                    else if (shift_add[2*P-1] == 1'b1) begin  // case 1
                        product <= shift_add[2*P-1:P];  
                        sticky <= |shift_add[P-2:0];
                        round <= shift_add[P-1];
                        result_exp <= result_exp + 1;
                        state <= 4;
                    end else if (shift_add[2*P-2] == 1'b1) begin 
                        product <= shift_add[2*P-2:P-1]; 
                        round <= shift_add[P-2];
                        sticky <= |shift_add[P-3:0];
                        state <= 4;
                    end else if (result_exp <=1) begin  // if exp = 1 and non normalized mantissa
                        product <= shift_add[2*P-2:P-1];
                        result_exp <= 0;
                        round <= shift_add[P-2];
                        sticky <= sticky | (|shift_add[P-3:0]);
                        state <= 4; // make srue no infinite loop between below and subnormal exp n
                    end
                    else begin
                        // if zero input
                        // if we have a even smaller number, keep shifting it 
                        shift_add <= {shift_add[2*P-2:0], 1'b0}; // shfit left
                        result_exp <= result_exp - 1;
                        // update guard and round and sticky every time shift
                        guard <= shift_add[P-2];
                        round <= shift_add[P-3];
                        sticky <= sticky | shift_add[P-4];                       
                        // don't move state 
                    end

                    // // expoennt over / underflow
                    // if ( x_exponent - BIAS >0 &&  y_exponent -BIAS >0 && result_exp - BIAS < 0)begin
                    //     // raise overflow flag

                    // end
                    // if (x_exponent - BIAS <0 &&  y_exponent -BIAS < 0 && result_exp - BIAS > 0)begin

                    // end
                end
                4: begin
                    // rounding logic
                    if (rounding_mode == 2'b00) begin
                        // RTN/E Rounding
                        if (round == 1'b1) begin
                            if (sticky == 1'b1) begin
                                if (product == {P{1'b1}}) begin
                                    // P + 1 is CRV
                                    product <= {1'b1, {(P-1){1'b0}}};
                                    result_exp <= result_exp + 1; // TODO: check exp overflow
                                end else begin
                                    product <= product + 1;
                                end
                                
                            end else begin
                                // Round based on P[0], round to even
                                if (product[0] == 1'b1) begin
                                    // P + 1 is CRV
                                    if (product == {P{1'b1}}) begin
                                        // P + 1 is CRV
                                        product <= {1'b1, {(P-1){1'b0}}};
                                        result_exp <= result_exp + 1; // TODO: check exp overflow
                                    end else begin
                                        product <= product + 1;
                                    end
                                end 
                            end
                        end
                    end else if (rounding_mode == 2'b01) begin
                        // Round towards 0
                        // P is already the correctly rounded value, just truncate
                    end else if (rounding_mode == 2'b10) begin
                        // Round down
                        if (result_sign == 1'b1) begin
                            if (round == 1'b1 || sticky == 1'b1) begin
                                // P + 1 is CRV
                                if (product == {P{1'b1}}) begin
                                    product <= {1'b1, {(P-1){1'b0}}};
                                    result_exp <= result_exp + 1; // TODO: check exp overflow
                                end else begin
                                    product <= product + 1;
                                end
                            end
                        end
                    end else begin
                        // Round up (round_in == 2'b11)
                        if (result_sign == 1'b0) begin
                            if (round == 1'b1 || sticky == 1'b1) begin
                                // P + 1 is CRV
                                if (product == {P{1'b1}}) begin
                                    product <= {1'b1, {(P-1){1'b0}}};
                                    result_exp <= result_exp + 1; // TODO: check exp overflow
                                end else begin
                                    product <= product + 1;
                                end
                            end
                        end
                    end
                    
                    state <= 5;
                end
                5: begin
                    if (is_nan_result) begin
                        p_out <= nan_value;
                        oor_out <= 4'b0010;  // nan flag
                    end else if (is_inf_result) begin
                        p_out <= {result_sign, {Q{1'b1}}, {(P-1){1'b0}}};
                        oor_out <= 4'b0100;  // inf flag
                    end else if (result_exp == {1'b0, {Q{1'b1}}} || (result_exp[Q] == 1'b1 && result_exp[Q-1] == 1'b0)) begin
                        // Overflow: infinity or max finite based on rounding mode
                        // RTN(00)->inf, RTZ(01)->max, RD(10)->inf if neg, RU(11)->inf if pos
                        if (rounding_mode == 2'b00 || (rounding_mode[1] && rounding_mode[0] != result_sign)) begin
                            p_out <= {result_sign, {Q{1'b1}}, {(P-1){1'b0}}};  // infinity
                            oor_out <= 4'b0100;  // set inf
                        end else begin
                            p_out <= {result_sign, {{(Q-1){1'b1}}, 1'b0}, {(P-1){1'b1}}};  // max finite
                            oor_out <= 4'b0000;  
                        end
                    end else begin
                        p_out <= {result_sign, result_exp[Q-1:0], product[P-2:0]};
                        // Check for zero, subnormal, or normal
                        if (result_exp == 0 && product[P-2:0] == 0)
                            oor_out <= 4'b1000;  // zero
                        else if (result_exp == 0)
                            oor_out <= 4'b0001;  // sub
                        else
                            oor_out <= 4'b0000;  // Normal number
                    end

                    ready_out <= 1;  // set to 1 for next
                    valid_out <= 1;
                    state <= 0;
                end
            endcase
        end

    end

endmodule


module fpmult_bridge #(parameter int P = 8, parameter int Q = 8) (
    // Avalon-MM Slave Signals
    input  logic        clk,
    input  logic        reset_n,
    input  logic [2:0]  address,    // 3-bit address for 5-8 registers
    input  logic        write,
    input  logic [31:0] writedata,
    input  logic        read,
    output logic [31:0] readdata
);

    // Internal wires to connect to your fpmult
    logic [P+Q-1:0] x_in, y_in, p_out;
    logic [1:0]     round_in;
    logic           start_in, valid_out, ready_out;
    logic [3:0]     oor_out;

    // 1. Instantiate your original FPM module
    fpmult #(P, Q) my_fpm (
        .clk_in(clk),
        .rst_in_N(reset_n),
        .x_in(x_in),
        .y_in(y_in),
        .round_in(round_in),
        .start_in(start_in),
        .p_out(p_out),
        .oor_out(oor_out),
        .valid_out(valid_out),
        .ready_out(ready_out)
    );

    // 2. Bus Write Logic (HPS -> FPGA)
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            x_in     <= 0;
            y_in     <= 0;
            start_in <= 0;
            round_in <= 0;
        end else begin
            start_in <= 0; // Pulse start_in only for one clock cycle
            if (write) begin
                case (address)
                    3'd0: x_in     <= writedata[P+Q-1:0];
                    3'd1: y_in     <= writedata[P+Q-1:0];
                    3'd2: begin
                        start_in <= writedata[0];
                        round_in <= writedata[2:1];
                    end
                endcase
            end
        end
    end

    // 3. Bus Read Logic (FPGA -> HPS)
    always_comb begin
        readdata = 32'h0;
        if (read) begin
            case (address)
                3'd3: readdata = { {(32-(P+Q)){1'b0}}, p_out };
                3'd4: readdata = { 26'b0, oor_out, valid_out, ready_out };
                default: readdata = 32'hDEADBEEF; // Debugging value
            endcase
        end
    end

endmodule