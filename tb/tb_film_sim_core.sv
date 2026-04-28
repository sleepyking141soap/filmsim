`timescale 1ns / 1ps

module tb_film_sim_core;
    parameter int IMG_WIDTH = 64;
    parameter int IMG_HEIGHT = 64;
    parameter int MAX_PIXELS = IMG_WIDTH * IMG_HEIGHT;

    string case_dir;
    string actual_path;
    string input_path;
    string tone_path;
    string vignette_path;
    string register_path;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic in_valid = 1'b0;
    wire in_ready;
    logic [7:0] in_r = 8'd0;
    logic [7:0] in_g = 8'd0;
    logic [7:0] in_b = 8'd0;
    wire out_valid;
    wire [7:0] out_r;
    wire [7:0] out_g;
    wire [7:0] out_b;
    wire frame_done;

    logic [23:0] input_pixels [0:MAX_PIXELS-1];

    logic signed [31:0] rgb_gain_r_q8 = 32'sd256;
    logic signed [31:0] rgb_gain_g_q8 = 32'sd256;
    logic signed [31:0] rgb_gain_b_q8 = 32'sd256;
    logic signed [31:0] brightness = 32'sd0;
    logic signed [31:0] contrast_q8 = 32'sd256;
    logic signed [31:0] saturation_q8 = 32'sd256;
    logic signed [31:0] monochrome_q8 = 32'sd0;
    logic signed [31:0] grain_strength = 32'sd0;
    logic signed [31:0] grain_shadow_q8 = 32'sd0;
    logic [31:0] grain_seed = 32'd1;

    logic signed [31:0] color_m00_q8 = 32'sd256;
    logic signed [31:0] color_m01_q8 = 32'sd0;
    logic signed [31:0] color_m02_q8 = 32'sd0;
    logic signed [31:0] color_m10_q8 = 32'sd0;
    logic signed [31:0] color_m11_q8 = 32'sd256;
    logic signed [31:0] color_m12_q8 = 32'sd0;
    logic signed [31:0] color_m20_q8 = 32'sd0;
    logic signed [31:0] color_m21_q8 = 32'sd0;
    logic signed [31:0] color_m22_q8 = 32'sd256;

    film_sim_core #(
        .IMG_WIDTH(IMG_WIDTH),
        .IMG_HEIGHT(IMG_HEIGHT),
        .MAX_PIXELS(MAX_PIXELS)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(in_valid),
        .in_ready(in_ready),
        .in_r(in_r),
        .in_g(in_g),
        .in_b(in_b),
        .rgb_gain_r_q8(rgb_gain_r_q8),
        .rgb_gain_g_q8(rgb_gain_g_q8),
        .rgb_gain_b_q8(rgb_gain_b_q8),
        .brightness(brightness),
        .contrast_q8(contrast_q8),
        .saturation_q8(saturation_q8),
        .monochrome_q8(monochrome_q8),
        .grain_strength(grain_strength),
        .grain_shadow_q8(grain_shadow_q8),
        .grain_seed(grain_seed),
        .vignette_lut_enable(1'b1),
        .vignette_strength_q8(32'sd0),
        .color_m00_q8(color_m00_q8),
        .color_m01_q8(color_m01_q8),
        .color_m02_q8(color_m02_q8),
        .color_m10_q8(color_m10_q8),
        .color_m11_q8(color_m11_q8),
        .color_m12_q8(color_m12_q8),
        .color_m20_q8(color_m20_q8),
        .color_m21_q8(color_m21_q8),
        .color_m22_q8(color_m22_q8),
        .out_valid(out_valid),
        .out_r(out_r),
        .out_g(out_g),
        .out_b(out_b),
        .frame_done(frame_done)
    );

    always #5 clk = ~clk;

    task automatic apply_register(input logic [31:0] addr, input logic [31:0] data);
        begin
            case (addr)
                32'h0000_0030: rgb_gain_r_q8 = $signed(data);
                32'h0000_0034: rgb_gain_g_q8 = $signed(data);
                32'h0000_0038: rgb_gain_b_q8 = $signed(data);
                32'h0000_003C: brightness = $signed(data);
                32'h0000_0040: contrast_q8 = $signed(data);
                32'h0000_0044: saturation_q8 = $signed(data);
                32'h0000_0048: monochrome_q8 = $signed(data);
                32'h0000_004C: grain_strength = $signed(data);
                32'h0000_0050: grain_shadow_q8 = $signed(data);
                32'h0000_0054: grain_seed = data;
                32'h0000_0060: color_m00_q8 = $signed(data);
                32'h0000_0064: color_m01_q8 = $signed(data);
                32'h0000_0068: color_m02_q8 = $signed(data);
                32'h0000_006C: color_m10_q8 = $signed(data);
                32'h0000_0070: color_m11_q8 = $signed(data);
                32'h0000_0074: color_m12_q8 = $signed(data);
                32'h0000_0078: color_m20_q8 = $signed(data);
                32'h0000_007C: color_m21_q8 = $signed(data);
                32'h0000_0080: color_m22_q8 = $signed(data);
                default: begin
                end
            endcase
        end
    endtask

    task automatic load_registers(input string path);
        int fd;
        int rc;
        logic [31:0] addr;
        logic [31:0] data;
        begin
            fd = $fopen(path, "r");
            if (fd == 0) begin
                $fatal(1, "Failed to open register file: %s", path);
            end

            while (!$feof(fd)) begin
                rc = $fscanf(fd, "%h %h\n", addr, data);
                if (rc == 2) begin
                    apply_register(addr, data);
                end
            end
            $fclose(fd);
        end
    endtask

    task automatic load_case_config(input string path);
        int fd;
        int rc;
        string key;
        string value;
        begin
            fd = $fopen(path, "r");
            if (fd != 0) begin
                while (!$feof(fd)) begin
                    rc = $fscanf(fd, "%s %s\n", key, value);
                    if (rc == 2) begin
                        if (key == "CASE_DIR") begin
                            case_dir = value;
                        end else if (key == "ACTUAL") begin
                            actual_path = value;
                        end
                    end
                end
                $fclose(fd);
            end
        end
    endtask

    initial begin
        int actual_fd;
        int i;
        int out_count;

        case_dir = "vectors/generated/1489774-20210424182908213-1752331467__classic_chrome__64x64_x0_y0";
        actual_path = "sim/actual_rgb.mem";
        load_case_config("sim/case_config.txt");

        if (!$value$plusargs("CASE_DIR=%s", case_dir)) begin
            case_dir = case_dir;
        end
        if (!$value$plusargs("ACTUAL=%s", actual_path)) begin
            actual_path = actual_path;
        end

        input_path = {case_dir, "/input_rgb.mem"};
        tone_path = {case_dir, "/tone_curve_lut.mem"};
        vignette_path = {case_dir, "/vignette_mask.mem"};
        register_path = {case_dir, "/register_writes.mem"};

        $display("CASE_DIR = %s", case_dir);
        $display("ACTUAL   = %s", actual_path);

        $readmemh(input_path, input_pixels);
        $readmemh(tone_path, dut.tone_lut);
        $readmemh(vignette_path, dut.vignette_mask);
        load_registers(register_path);

        actual_fd = $fopen(actual_path, "w");
        if (actual_fd == 0) begin
            $fatal(1, "Failed to open actual output: %s", actual_path);
        end

        repeat (5) @(posedge clk);
        rst_n <= 1'b1;
        repeat (2) @(posedge clk);

        out_count = 0;
        fork
            begin
                for (i = 0; i < MAX_PIXELS; i = i + 1) begin
                    @(negedge clk);
                    in_valid <= 1'b1;
                    in_r <= input_pixels[i][23:16];
                    in_g <= input_pixels[i][15:8];
                    in_b <= input_pixels[i][7:0];
                end
                @(negedge clk);
                in_valid <= 1'b0;
                in_r <= 8'd0;
                in_g <= 8'd0;
                in_b <= 8'd0;
            end

            begin
                while (out_count < MAX_PIXELS) begin
                    @(posedge clk);
                    if (out_valid) begin
                        $fwrite(actual_fd, "%02X%02X%02X\n", out_r, out_g, out_b);
                        out_count++;
                    end
                end
            end
        join

        $fclose(actual_fd);
        $display("Wrote %0d pixels to %s", out_count, actual_path);
        $finish;
    end

endmodule
