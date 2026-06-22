// m68k_core.v
// 16/32-bit Microcoded CISC Core (Motorola 68000 Subset)

// 16-bit Data ALU
module data_alu_16bit (
    input [15:0] a,
    input [15:0] b,
    input [2:0] op, // 0: ADD, 1: SUB, 2: AND, 3: OR, 4: XOR, 5: PASS_A
    output reg [15:0] out,
    output reg cout,
    output reg z_out,
    output reg s_out,
    output reg v_out
);
    reg [16:0] temp;
    always @(*) begin
        cout = 1'b0;
        v_out = 1'b0;
        case (op)
            3'd0: begin // ADD
                temp = a + b;
                out = temp[15:0];
                cout = temp[16];
                v_out = ((a[15] == b[15]) && (out[15] != a[15]));
            end
            3'd1: begin // SUB
                temp = a - b;
                out = temp[15:0];
                cout = temp[16];
                v_out = ((a[15] != b[15]) && (out[15] != a[15]));
            end
            3'd2: begin // AND
                out = a & b;
            end
            3'd3: begin // OR
                out = a | b;
            end
            3'd4: begin // XOR
                out = a ^ b;
            end
            default: begin // PASS A
                out = a;
            end
        endcase
        z_out = (out == 16'd0);
        s_out = out[15];
    end
endmodule

// 16-bit Address ALU (used in parallel for address calculations)
module addr_alu_16bit (
    input [15:0] base,
    input [15:0] offset,
    input cin,
    input op_sub, // 0: ADD, 1: SUB
    output reg [15:0] out,
    output reg cout
);
    reg [16:0] temp;
    always @(*) begin
        if (op_sub) begin
            temp = base - offset - cin;
            out = temp[15:0];
            cout = temp[16];
        end else begin
            temp = base + offset + cin;
            out = temp[15:0];
            cout = temp[16];
        end
    end
endmodule

// Main Microcoded Core
module m68k_core (
    input clk,
    input rst_n,
    
    // External Memory Interface (16-bit Word Addressable)
    output [31:0] mem_addr,
    input [15:0] mem_data_in,
    output mem_read_en,
    
    // Register Monitors (for debug & verification)
    output [31:0] reg_D0, output [31:0] reg_D1,
    output [31:0] reg_A0, output [31:0] reg_A1,
    output [7:0] monitor_uPC,
    output [31:0] monitor_PC,
    output [15:0] monitor_IR
);

    // Register File Storage (32-bit Data & Address Registers)
    reg [31:0] r_D0, r_D1, r_D2, r_D3, r_D4, r_D5, r_D6, r_D7;
    reg [31:0] r_A0, r_A1, r_A2, r_A3, r_A4, r_A5, r_A6, r_A7;

    // Architectural Program Counter & Instruction Register
    reg [31:0] pc;
    reg [15:0] ir;

    // Microprogram Counter (uPC)
    reg [7:0] uPC;

    // Temporary storage for multi-cycle intermediate results
    reg [31:0] temp_reg;

    // ALU output status registers
    reg flags_Z, flags_S, flags_C, flags_V;

    // Instruction Decode Logic (starting uPC addresses)
    reg [7:0] start_uaddr;
    always @(*) begin
        // Decode Opcode to find starting address in Microcode ROM
        if (ir[15:12] == 4'b0010 && ir[8:6] == 3'b000 && ir[5:0] == 6'b111100) begin
            // MOVE.L #imm32, Dn (M68K format: 0010_reg_000_111100)
            start_uaddr = 8'h10;
        end else if (ir[15:12] == 4'b1101 && ir[8] == 1'b0 && ir[7:6] == 2'b01 && ir[5:3] == 3'b000) begin
            // ADD.W Dn, Dm (M68K format: 1101_dest_0_01_000_src)
            start_uaddr = 8'h20;
        end else begin
            start_uaddr = 8'h00; // default to Fetch
        end
    end

    // Microcode Control Word Structure Fields
    reg [2:0]  ctrl_data_alu_op;
    reg [3:0]  ctrl_data_sel_a;
    reg [3:0]  ctrl_data_sel_b;
    reg        ctrl_write_reg_en;
    reg [3:0]  ctrl_write_reg_sel; // 0-7: D0-D7, 8-15: A0-A7
    reg [1:0]  ctrl_write_size;    // 0: byte, 1: word, 2: long
    reg        ctrl_pc_inc;
    reg        ctrl_ir_load;
    reg        ctrl_temp_hi_load;
    reg        ctrl_temp_lo_load;
    reg        ctrl_addr_alu_sub;
    reg        ctrl_addr_alu_en;
    reg [15:0] ctrl_addr_offset;
    reg        ctrl_end_of_inst;

    // Microcode ROM (defines actions at each uPC step)
    always @(*) begin
        // Defaults
        ctrl_data_alu_op   = 3'd5; // PASS_A
        ctrl_data_sel_a    = 4'd0;
        ctrl_data_sel_b    = 4'd0;
        ctrl_write_reg_en  = 1'b0;
        ctrl_write_reg_sel = 4'd0;
        ctrl_write_size    = 2'd2; // Long
        ctrl_pc_inc        = 1'b0;
        ctrl_ir_load       = 1'b0;
        ctrl_temp_hi_load  = 1'b0;
        ctrl_temp_lo_load  = 1'b0;
        ctrl_addr_alu_sub  = 1'b0;
        ctrl_addr_alu_en   = 1'b0;
        ctrl_addr_offset   = 16'd0;
        ctrl_end_of_inst   = 1'b0;

        case (uPC)
            // Fetch Sequence
            8'h00: begin
                ctrl_ir_load = 1'b1;
                ctrl_pc_inc  = 1'b1;
            end

            // Decode Sequence
            8'h01: begin
                // Wait/decode cycle
            end
            
            // MOVE.L #imm32, Dn Sequence
            8'h10: begin // Load Upper 16 bits of immediate
                ctrl_temp_hi_load = 1'b1;
                ctrl_pc_inc       = 1'b1;
            end
            8'h11: begin // Load Lower 16 bits of immediate
                ctrl_temp_lo_load = 1'b1;
                ctrl_pc_inc       = 1'b1;
            end
            8'h12: begin // Write Temp Reg to destination register
                ctrl_write_reg_en  = 1'b1;
                ctrl_write_reg_sel = {1'b0, ir[11:9]}; // Dn index from IR
                ctrl_write_size    = 2'd2; // Long (32-bit)
                ctrl_end_of_inst   = 1'b1;
            end

            // ADD.W Dn, Dm Sequence
            8'h20: begin // Compute Dn + Dm (lower 16 bits) and write back
                ctrl_data_alu_op   = 3'd0; // ADD
                ctrl_data_sel_a    = {1'b0, ir[2:0]};  // Dn (Source)
                ctrl_data_sel_b    = {1'b0, ir[11:9]}; // Dm (Destination)
                ctrl_write_reg_en  = 1'b1;
                ctrl_write_reg_sel = {1'b0, ir[11:9]}; // Dm (Destination)
                ctrl_write_size    = 2'd1; // Word (16-bit)
                ctrl_end_of_inst   = 1'b1;
            end

            default: begin
                ctrl_end_of_inst = 1'b1;
            end
        endcase
    end

    // Datapath Multiplexers for Data ALU Input
    reg [15:0] data_op_a;
    reg [15:0] data_op_b;
    always @(*) begin
        // Select register value for input A (lower 16 bits)
        case (ctrl_data_sel_a)
            4'd0: data_op_a = r_D0[15:0];
            4'd1: data_op_a = r_D1[15:0];
            4'd2: data_op_a = r_D2[15:0];
            4'd3: data_op_a = r_D3[15:0];
            4'd4: data_op_a = r_D4[15:0];
            4'd5: data_op_a = r_D5[15:0];
            4'd6: data_op_a = r_D6[15:0];
            4'd7: data_op_a = r_D7[15:0];
            default: data_op_a = 16'd0;
        endcase

        // Select register value for input B (lower 16 bits)
        case (ctrl_data_sel_b)
            4'd0: data_op_b = r_D0[15:0];
            4'd1: data_op_b = r_D1[15:0];
            4'd2: data_op_b = r_D2[15:0];
            4'd3: data_op_b = r_D3[15:0];
            4'd4: data_op_b = r_D4[15:0];
            4'd5: data_op_b = r_D5[15:0];
            4'd6: data_op_b = r_D6[15:0];
            4'd7: data_op_b = r_D7[15:0];
            default: data_op_b = 16'd0;
        endcase
    end

    // Instantiate 16-bit Data ALU
    wire [15:0] data_alu_out;
    wire data_alu_cout, data_alu_z, data_alu_s, data_alu_v;
    data_alu_16bit u_data_alu (
        .a(data_op_a),
        .b(data_op_b),
        .op(ctrl_data_alu_op),
        .out(data_alu_out),
        .cout(data_alu_cout),
        .z_out(data_alu_z),
        .s_out(data_alu_s),
        .v_out(data_alu_v)
    );

    // Parallel 16-bit Address ALUs (Upper & Lower halves acting concurrently as a 32-bit AU)
    reg [31:0] addr_base;
    always @(*) begin
        // Select base address register (e.g. default A0)
        case (ctrl_write_reg_sel[2:0])
            3'd0: addr_base = r_A0;
            3'd1: addr_base = r_A1;
            3'd2: addr_base = r_A2;
            3'd3: addr_base = r_A3;
            3'd4: addr_base = r_A4;
            3'd5: addr_base = r_A5;
            3'd6: addr_base = r_A6;
            3'd7: addr_base = r_A7;
            default: addr_base = 32'd0;
        endcase
    end

    wire [15:0] addr_alu_out_lo;
    wire addr_alu_cout_lo;
    // Lower Address ALU
    addr_alu_16bit u_addr_alu_lo (
        .base(addr_base[15:0]),
        .offset(ctrl_addr_offset[15:0]),
        .cin(1'b0),
        .op_sub(ctrl_addr_alu_sub),
        .out(addr_alu_out_lo),
        .cout(addr_alu_cout_lo)
    );

    wire [15:0] addr_alu_out_hi;
    wire addr_alu_cout_hi;
    // Upper Address ALU (propagates carry from lower AU)
    addr_alu_16bit u_addr_alu_hi (
        .base(addr_base[31:16]),
        .offset(16'd0),
        .cin(addr_alu_cout_lo),
        .op_sub(ctrl_addr_alu_sub),
        .out(addr_alu_out_hi),
        .cout(addr_alu_cout_hi)
    );

    wire [31:0] addr_alu_out_full = {addr_alu_out_hi, addr_alu_out_lo};

    // Sequential State Controller (Synchronous Resets)
    always @(posedge clk) begin
        if (!rst_n) begin
            uPC    <= 8'h00;
            pc     <= 32'd0;
            ir     <= 16'd0;
            temp_reg <= 32'd0;
            flags_Z <= 1'b0;
            flags_S <= 1'b0;
            flags_C <= 1'b0;
            flags_V <= 1'b0;
            
            // Clear general purpose registers
            r_D0 <= 32'd0; r_D1 <= 32'd0; r_D2 <= 32'd0; r_D3 <= 32'd0;
            r_D4 <= 32'd0; r_D5 <= 32'd0; r_D6 <= 32'd0; r_D7 <= 32'd0;
            r_A0 <= 32'd0; r_A1 <= 32'd0; r_A2 <= 32'd0; r_A3 <= 32'd0;
            r_A4 <= 32'd0; r_A5 <= 32'd0; r_A6 <= 32'd0; r_A7 <= 32'd0;
        end else begin
            // 1. Fetch & Pre-fetch controls
            if (ctrl_ir_load) begin
                ir <= mem_data_in;
            end
            if (ctrl_pc_inc) begin
                pc <= pc + 32'd2; // Word increment
            end

            // 2. Microcode Temp storage
            if (ctrl_temp_hi_load) begin
                temp_reg[31:16] <= mem_data_in;
            end
            if (ctrl_temp_lo_load) begin
                temp_reg[15:0]  <= mem_data_in;
            end

            // 3. Address Register modifications from Address ALU
            if (ctrl_addr_alu_en) begin
                case (ctrl_write_reg_sel[2:0])
                    3'd0: r_A0 <= addr_alu_out_full;
                    3'd1: r_A1 <= addr_alu_out_full;
                    3'd2: r_A2 <= addr_alu_out_full;
                    3'd3: r_A3 <= addr_alu_out_full;
                    3'd4: r_A4 <= addr_alu_out_full;
                    3'd5: r_A5 <= addr_alu_out_full;
                    3'd6: r_A6 <= addr_alu_out_full;
                    3'd7: r_A7 <= addr_alu_out_full;
                endcase
            end

            // 4. Register writebacks (Data and Address registers)
            if (ctrl_write_reg_en) begin
                if (ctrl_write_reg_sel[3] == 1'b0) begin // Write to Data Register (Dn)
                    case (ctrl_write_reg_sel[2:0])
                        3'd0: begin
                            if (ctrl_write_size == 2'd2) r_D0 <= temp_reg;
                            else if (ctrl_write_size == 2'd1) r_D0[15:0] <= data_alu_out;
                            else r_D0[7:0] <= data_alu_out[7:0];
                        end
                        3'd1: begin
                            if (ctrl_write_size == 2'd2) r_D1 <= temp_reg;
                            else if (ctrl_write_size == 2'd1) r_D1[15:0] <= data_alu_out;
                            else r_D1[7:0] <= data_alu_out[7:0];
                        end
                        3'd2: begin
                            if (ctrl_write_size == 2'd2) r_D2 <= temp_reg;
                            else if (ctrl_write_size == 2'd1) r_D2[15:0] <= data_alu_out;
                            else r_D2[7:0] <= data_alu_out[7:0];
                        end
                        3'd3: begin
                            if (ctrl_write_size == 2'd2) r_D3 <= temp_reg;
                            else if (ctrl_write_size == 2'd1) r_D3[15:0] <= data_alu_out;
                            else r_D3[7:0] <= data_alu_out[7:0];
                        end
                        3'd4: begin
                            if (ctrl_write_size == 2'd2) r_D4 <= temp_reg;
                            else if (ctrl_write_size == 2'd1) r_D4[15:0] <= data_alu_out;
                            else r_D4[7:0] <= data_alu_out[7:0];
                        end
                        3'd5: begin
                            if (ctrl_write_size == 2'd2) r_D5 <= temp_reg;
                            else if (ctrl_write_size == 2'd1) r_D5[15:0] <= data_alu_out;
                            else r_D5[7:0] <= data_alu_out[7:0];
                        end
                        3'd6: begin
                            if (ctrl_write_size == 2'd2) r_D6 <= temp_reg;
                            else if (ctrl_write_size == 2'd1) r_D6[15:0] <= data_alu_out;
                            else r_D6[7:0] <= data_alu_out[7:0];
                        end
                        3'd7: begin
                            if (ctrl_write_size == 2'd2) r_D7 <= temp_reg;
                            else if (ctrl_write_size == 2'd1) r_D7[15:0] <= data_alu_out;
                            else r_D7[7:0] <= data_alu_out[7:0];
                        end
                    endcase
                end else begin // Write to Address Register (An)
                    case (ctrl_write_reg_sel[2:0])
                        3'd0: r_A0 <= temp_reg;
                        3'd1: r_A1 <= temp_reg;
                        3'd2: r_A2 <= temp_reg;
                        3'd3: r_A3 <= temp_reg;
                        3'd4: r_A4 <= temp_reg;
                        3'd5: r_A5 <= temp_reg;
                        3'd6: r_A6 <= temp_reg;
                        3'd7: r_A7 <= temp_reg;
                    endcase
                end

                // Update ALU flags on Data ALU operations
                if (ctrl_data_alu_op != 3'd5) begin
                    flags_Z <= data_alu_z;
                    flags_S <= data_alu_s;
                    flags_C <= data_alu_cout;
                    flags_V <= data_alu_v;
                end
            end

            // 5. uPC Sequencing Control
            if (ctrl_end_of_inst) begin
                uPC <= 8'h00; // Reset to Fetch cycle
            end else if (uPC == 8'h00) begin
                uPC <= 8'h01; // Transition to Decode cycle
            end else if (uPC == 8'h01) begin
                uPC <= start_uaddr; // Load decoded start address
            end else begin
                uPC <= uPC + 8'd1; // Sequential increment
            end
        end
    end

    // Interface Connections
    assign mem_addr     = pc;
    assign mem_read_en  = (uPC == 8'h00 || uPC == 8'h10 || uPC == 8'h11);
    
    // Outputs for verification and debug monitoring
    assign reg_D0       = r_D0;
    assign reg_D1       = r_D1;
    assign reg_A0       = r_A0;
    assign reg_A1       = r_A1;
    assign monitor_uPC  = uPC;
    assign monitor_PC   = pc;
    assign monitor_IR   = ir;

endmodule
