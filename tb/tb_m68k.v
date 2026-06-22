// tb_m68k.v
`timescale 1ns/1ps

module tb_m68k;

    reg clk;
    reg rst_n;
    
    // Core memory interface wires
    wire [31:0] mem_addr;
    wire [15:0] mem_data_in;
    wire mem_read_en;
    
    // Monitors
    wire [31:0] reg_D0, reg_D1;
    wire [31:0] reg_A0, reg_A1;
    wire [7:0] monitor_uPC;
    wire [31:0] monitor_PC;
    wire [15:0] monitor_IR;

    // Instantiate M68K microcoded core
    m68k_core uut (
        .clk(clk),
        .rst_n(rst_n),
        .mem_addr(mem_addr),
        .mem_data_in(mem_data_in),
        .mem_read_en(mem_read_en),
        .reg_D0(reg_D0), .reg_D1(reg_D1),
        .reg_A0(reg_A0), .reg_A1(reg_A1),
        .monitor_uPC(monitor_uPC),
        .monitor_PC(monitor_PC),
        .monitor_IR(monitor_IR)
    );

    // Mock 16-bit program memory (word addressable)
    reg [15:0] mem [0:31];
    assign mem_data_in = (mem_read_en && mem_addr[5:1] < 32) ? mem[mem_addr[5:1]] : 16'h0000;

    // Clock generation (50 MHz, 20ns period)
    always #10 clk = ~clk;

    always @(posedge clk) begin
        $display("[CYCLE] time=%0t uPC=%h pc=%h ir=%h temp=%h D0=%h D1=%h mem_data_in=%h mem_addr=%h mem_read_en=%b",
                 $time, monitor_uPC, monitor_PC, monitor_IR, uut.temp_reg, reg_D0, reg_D1, mem_data_in, mem_addr, mem_read_en);
    end

    initial begin
        // Set up VCD dumping
        $dumpfile("simulation.vcd");
        $dumpvars(0, tb_m68k);
        
        // Initialize memory with diagnostic program stream
        // PC = 0x00: MOVE.L #11112222, D1 (ir: 16'h223C, then 16'h1111, then 16'h2222)
        mem[0] = 16'h223C;
        mem[1] = 16'h1111;
        mem[2] = 16'h2222;
        
        // PC = 0x06: MOVE.L #12345678, D0 (ir: 16'h203C, then 16'h1234, then 16'h5678)
        mem[3] = 16'h203C;
        mem[4] = 16'h1234;
        mem[5] = 16'h5678;
        
        // PC = 0x0C: ADD.W D1, D0 (ir: 16'hD041)
        mem[6] = 16'hD041;
        
        // PC = 0x0E: NOP / End (ir: 16'h4E71)
        mem[7] = 16'h4E71;
        
        // Clear rest of memory
        begin : init_mem
            integer i;
            for (i = 8; i < 32; i = i + 1) begin
                mem[i] = 16'h0000;
            end
        end

        // Run Reset Sequence
        clk = 1'b0;
        rst_n = 1'b0;
        #40;
        rst_n = 1'b1;
        
        $display("[Time %0t] --- STARTING M68K DIAGNOSTIC PROGRAM ---", $time);
        
        // Run for 35 clock cycles to let the core execute the microprogrammed loops
        repeat (35) @(posedge clk);
        
        $display("[Time %0t] --- SIMULATION COMPLETE, CHECKING STATE ---", $time);
        
        // Verify D1 gets 32'h11112222
        if (reg_D1 == 32'h11112222) begin
            $display("SUCCESS: MOVE.L #0x11112222, D1 completed! D1 = 0x%h", reg_D1);
        end else begin
            $display("FAIL: MOVE.L to D1 failed! D1 = 0x%h (Expected: 11112222)", reg_D1);
            $finish;
        end
        
        // Verify D0 gets 32'h1234789A (12345678 + 2222)
        // Upper word remains 1234, lower word becomes 5678 + 2222 = 789A
        if (reg_D0 == 32'h1234789A) begin
            $display("SUCCESS: ADD.W D1, D0 completed! D0 = 0x%h (Expected: 1234789A)", reg_D0);
            $display("==================================================================");
            $display("  ALL M68K MICROCODED CISC VERIFICATION TESTS PASSED!");
            $display("==================================================================");
        end else begin
            $display("FAIL: ADD.W failed! D0 = 0x%h (Expected: 1234789A)", reg_D0);
            $finish;
        end

        #40;
        $finish;
    end

endmodule
