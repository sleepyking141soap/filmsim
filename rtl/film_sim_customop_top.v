`timescale 1ns / 1ps

// CustomOp wrapper for the Fudan Micro 30TAI demo top.
//
// This module adapts the verified pixel-level film_sim_core to the demo
// User_Reg/User_Ddr interface. It keeps ai7030_edif_top.v unchanged.
//
// Data packing assumption for this integration scaffold:
// - DDR read/write bus is 512-bit.
// - Each 512-bit beat contains sixteen 32-bit words.
// - Each 32-bit word stores one RGB888 pixel in bits [23:0] as RRGGBB.
//
// Register addresses use itf_ra_awaddr[17:2], matching the vendor reg_ctrl.
module film_sim_customop_top #(
    parameter integer IMG_WIDTH  = 64,
    parameter integer IMG_HEIGHT = 64,
    parameter integer MAX_PIXELS = IMG_WIDTH * IMG_HEIGHT
) (
    // Register Access interface, gp_clk domain.
    input        [31:0]  itf_ra_awaddr,
    input        [31:0]  itf_ra_awdata,
    input                itf_ra_awvalid,
    output               itf_ra_awready,

    input        [31:0]  itf_ra_araddr,
    input                itf_ra_arvalid,
    output               itf_ra_arready,

    output reg   [31:0]  itf_ra_rdata,
    output reg           itf_ra_rvalid,
    input                itf_ra_rready,

    // DDR-like data interface, hp_clk domain.
    output reg   [31:0]  itf_awaddr,
    output reg  [511:0]  itf_awdata,
    output reg           itf_awvalid,
    input                itf_awready,

    output reg   [31:0]  itf_araddr,
    output reg           itf_arvalid,
    input                itf_arready,

    input       [511:0]  itf_rdata,
    input                itf_rvalid,
    output reg           itf_rready,

    output reg           reset_reg,

    input                clk,
    input                ra_clk,
    input                rst_n,
    input                ra_rst_n
);

    localparam [15:0] REG_START        = 16'h0000;
    localparam [15:0] REG_SRC_ADDR     = 16'h0001;
    localparam [15:0] REG_NUM_BEATS    = 16'h0002;
    localparam [15:0] REG_DST_ADDR     = 16'h0003;
    localparam [15:0] REG_WIDTH        = 16'h0004;
    localparam [15:0] REG_HEIGHT       = 16'h0005;
    localparam [15:0] REG_STATUS       = 16'h0020;
    localparam [15:0] REG_VERSION      = 16'h0030;
    localparam [15:0] REG_RESET        = 16'h0077;

    localparam [15:0] REG_GAIN_R       = 16'h0040;
    localparam [15:0] REG_GAIN_G       = 16'h0041;
    localparam [15:0] REG_GAIN_B       = 16'h0042;
    localparam [15:0] REG_BRIGHTNESS   = 16'h0043;
    localparam [15:0] REG_CONTRAST     = 16'h0044;
    localparam [15:0] REG_SATURATION   = 16'h0045;
    localparam [15:0] REG_MONOCHROME   = 16'h0046;
    localparam [15:0] REG_GRAIN        = 16'h0047;
    localparam [15:0] REG_GRAIN_SHADOW = 16'h0048;
    localparam [15:0] REG_GRAIN_SEED   = 16'h0049;
    localparam [15:0] REG_VIGNETTE     = 16'h004A;

    localparam [15:0] REG_M00          = 16'h0050;
    localparam [15:0] REG_M01          = 16'h0051;
    localparam [15:0] REG_M02          = 16'h0052;
    localparam [15:0] REG_M10          = 16'h0053;
    localparam [15:0] REG_M11          = 16'h0054;
    localparam [15:0] REG_M12          = 16'h0055;
    localparam [15:0] REG_M20          = 16'h0056;
    localparam [15:0] REG_M21          = 16'h0057;
    localparam [15:0] REG_M22          = 16'h0058;

    localparam [2:0] S_IDLE       = 3'd0;
    localparam [2:0] S_READ_REQ   = 3'd1;
    localparam [2:0] S_WAIT_RDATA = 3'd2;
    localparam [2:0] S_PROCESS    = 3'd3;
    localparam [2:0] S_DRAIN      = 3'd4;
    localparam [2:0] S_WRITE_REQ  = 3'd5;
    localparam [2:0] S_DONE       = 3'd6;

    wire [15:0] ra_awaddr_word = itf_ra_awaddr[17:2];
    wire [15:0] ra_araddr_word = itf_ra_araddr[17:2];
    wire        ra_write_event = itf_ra_awvalid && itf_ra_awready;

    assign itf_ra_awready = 1'b1;
    assign itf_ra_arready = (itf_ra_rvalid == 1'b0);

    reg [31:0] src_addr_ra;
    reg [31:0] dst_addr_ra;
    reg [31:0] num_beats_ra;
    reg [31:0] width_ra;
    reg [31:0] height_ra;

    reg signed [31:0] rgb_gain_r_q8_ra;
    reg signed [31:0] rgb_gain_g_q8_ra;
    reg signed [31:0] rgb_gain_b_q8_ra;
    reg signed [31:0] brightness_ra;
    reg signed [31:0] contrast_q8_ra;
    reg signed [31:0] saturation_q8_ra;
    reg signed [31:0] monochrome_q8_ra;
    reg signed [31:0] grain_strength_ra;
    reg signed [31:0] grain_shadow_q8_ra;
    reg        [31:0] grain_seed_ra;
    reg signed [31:0] vignette_strength_q8_ra;

    reg signed [31:0] color_m00_q8_ra;
    reg signed [31:0] color_m01_q8_ra;
    reg signed [31:0] color_m02_q8_ra;
    reg signed [31:0] color_m10_q8_ra;
    reg signed [31:0] color_m11_q8_ra;
    reg signed [31:0] color_m12_q8_ra;
    reg signed [31:0] color_m20_q8_ra;
    reg signed [31:0] color_m21_q8_ra;
    reg signed [31:0] color_m22_q8_ra;

    reg start_toggle_ra;
    reg done_toggle_clk;
    reg done_meta_ra;
    reg done_sync_ra;
    reg done_seen_ra;
    reg done_status_ra;
    wire done_pulse_ra = done_sync_ra ^ done_seen_ra;

    always @(posedge ra_clk or negedge ra_rst_n) begin
        if (!ra_rst_n) begin
            itf_ra_rvalid <= 1'b0;
            itf_ra_rdata <= 32'd0;
            reset_reg <= 1'b0;
            src_addr_ra <= 32'd0;
            dst_addr_ra <= 32'd0;
            num_beats_ra <= 32'd256;
            width_ra <= IMG_WIDTH;
            height_ra <= IMG_HEIGHT;

            rgb_gain_r_q8_ra <= 32'sd252;
            rgb_gain_g_q8_ra <= 32'sd252;
            rgb_gain_b_q8_ra <= 32'sd266;
            brightness_ra <= -32'sd4;
            contrast_q8_ra <= 32'sd276;
            saturation_q8_ra <= 32'sd184;
            monochrome_q8_ra <= 32'sd0;
            grain_strength_ra <= 32'sd5;
            grain_shadow_q8_ra <= 32'sd96;
            grain_seed_ra <= 32'd101;
            vignette_strength_q8_ra <= 32'sd22;

            color_m00_q8_ra <= 32'sd278;
            color_m01_q8_ra <= -32'sd14;
            color_m02_q8_ra <= -32'sd8;
            color_m10_q8_ra <= -32'sd8;
            color_m11_q8_ra <= 32'sd268;
            color_m12_q8_ra <= -32'sd4;
            color_m20_q8_ra <= -32'sd6;
            color_m21_q8_ra <= 32'sd10;
            color_m22_q8_ra <= 32'sd252;

            start_toggle_ra <= 1'b0;
            done_meta_ra <= 1'b0;
            done_sync_ra <= 1'b0;
            done_seen_ra <= 1'b0;
            done_status_ra <= 1'b0;
        end else begin
            done_meta_ra <= done_toggle_clk;
            done_sync_ra <= done_meta_ra;
            if (done_pulse_ra) begin
                done_seen_ra <= done_sync_ra;
                done_status_ra <= 1'b1;
            end

            if (ra_write_event) begin
                case (ra_awaddr_word)
                    REG_START: begin
                        if (itf_ra_awdata[0]) begin
                            start_toggle_ra <= ~start_toggle_ra;
                            done_seen_ra <= done_sync_ra;
                            done_status_ra <= 1'b0;
                        end
                    end
                    REG_SRC_ADDR:     src_addr_ra <= itf_ra_awdata;
                    REG_NUM_BEATS:    num_beats_ra <= itf_ra_awdata;
                    REG_DST_ADDR:     dst_addr_ra <= itf_ra_awdata;
                    REG_WIDTH:        width_ra <= itf_ra_awdata;
                    REG_HEIGHT:       height_ra <= itf_ra_awdata;
                    REG_RESET:        reset_reg <= itf_ra_awdata[0];

                    REG_GAIN_R:       rgb_gain_r_q8_ra <= $signed(itf_ra_awdata);
                    REG_GAIN_G:       rgb_gain_g_q8_ra <= $signed(itf_ra_awdata);
                    REG_GAIN_B:       rgb_gain_b_q8_ra <= $signed(itf_ra_awdata);
                    REG_BRIGHTNESS:   brightness_ra <= $signed(itf_ra_awdata);
                    REG_CONTRAST:     contrast_q8_ra <= $signed(itf_ra_awdata);
                    REG_SATURATION:   saturation_q8_ra <= $signed(itf_ra_awdata);
                    REG_MONOCHROME:   monochrome_q8_ra <= $signed(itf_ra_awdata);
                    REG_GRAIN:        grain_strength_ra <= $signed(itf_ra_awdata);
                    REG_GRAIN_SHADOW: grain_shadow_q8_ra <= $signed(itf_ra_awdata);
                    REG_GRAIN_SEED:   grain_seed_ra <= itf_ra_awdata;
                    REG_VIGNETTE:     vignette_strength_q8_ra <= $signed(itf_ra_awdata);

                    REG_M00:          color_m00_q8_ra <= $signed(itf_ra_awdata);
                    REG_M01:          color_m01_q8_ra <= $signed(itf_ra_awdata);
                    REG_M02:          color_m02_q8_ra <= $signed(itf_ra_awdata);
                    REG_M10:          color_m10_q8_ra <= $signed(itf_ra_awdata);
                    REG_M11:          color_m11_q8_ra <= $signed(itf_ra_awdata);
                    REG_M12:          color_m12_q8_ra <= $signed(itf_ra_awdata);
                    REG_M20:          color_m20_q8_ra <= $signed(itf_ra_awdata);
                    REG_M21:          color_m21_q8_ra <= $signed(itf_ra_awdata);
                    REG_M22:          color_m22_q8_ra <= $signed(itf_ra_awdata);
                    default: begin
                    end
                endcase
            end

            if (itf_ra_arvalid && itf_ra_arready) begin
                itf_ra_rvalid <= 1'b1;
                case (ra_araddr_word)
                    REG_SRC_ADDR:  itf_ra_rdata <= src_addr_ra;
                    REG_NUM_BEATS: itf_ra_rdata <= num_beats_ra;
                    REG_DST_ADDR:  itf_ra_rdata <= dst_addr_ra;
                    REG_WIDTH:     itf_ra_rdata <= width_ra;
                    REG_HEIGHT:    itf_ra_rdata <= height_ra;
                    REG_STATUS:    itf_ra_rdata <= {30'd0, done_status_ra, 1'b0};
                    REG_VERSION:   itf_ra_rdata <= 32'h20260422;
                    default:       itf_ra_rdata <= 32'hFFFF_FFFF;
                endcase
            end else if (itf_ra_rready) begin
                itf_ra_rvalid <= 1'b0;
            end
        end
    end

    reg start_meta_clk;
    reg start_sync_clk;
    reg start_seen_clk;
    wire start_pulse_clk = start_sync_clk ^ start_seen_clk;

    reg [2:0] state;
    reg [31:0] src_addr_clk;
    reg [31:0] dst_addr_clk;
    reg [31:0] beats_left;
    reg [511:0] input_beat;
    reg [511:0] output_beat;
    reg [4:0] feed_count;
    reg [4:0] out_count;
    reg core_in_valid;
    reg [7:0] core_in_r;
    reg [7:0] core_in_g;
    reg [7:0] core_in_b;

    wire core_in_ready;
    wire core_out_valid;
    wire [7:0] core_out_r;
    wire [7:0] core_out_g;
    wire [7:0] core_out_b;
    wire core_frame_done;

    film_sim_core #(
        .IMG_WIDTH(IMG_WIDTH),
        .IMG_HEIGHT(IMG_HEIGHT),
        .MAX_PIXELS(MAX_PIXELS)
    ) U_film_sim_core (
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(core_in_valid),
        .in_ready(core_in_ready),
        .in_r(core_in_r),
        .in_g(core_in_g),
        .in_b(core_in_b),

        .rgb_gain_r_q8(rgb_gain_r_q8_ra),
        .rgb_gain_g_q8(rgb_gain_g_q8_ra),
        .rgb_gain_b_q8(rgb_gain_b_q8_ra),
        .brightness(brightness_ra),
        .contrast_q8(contrast_q8_ra),
        .saturation_q8(saturation_q8_ra),
        .monochrome_q8(monochrome_q8_ra),
        .grain_strength(grain_strength_ra),
        .grain_shadow_q8(grain_shadow_q8_ra),
        .grain_seed(grain_seed_ra),
        .vignette_lut_enable(1'b0),
        .vignette_strength_q8(vignette_strength_q8_ra),

        .color_m00_q8(color_m00_q8_ra),
        .color_m01_q8(color_m01_q8_ra),
        .color_m02_q8(color_m02_q8_ra),
        .color_m10_q8(color_m10_q8_ra),
        .color_m11_q8(color_m11_q8_ra),
        .color_m12_q8(color_m12_q8_ra),
        .color_m20_q8(color_m20_q8_ra),
        .color_m21_q8(color_m21_q8_ra),
        .color_m22_q8(color_m22_q8_ra),

        .out_valid(core_out_valid),
        .out_r(core_out_r),
        .out_g(core_out_g),
        .out_b(core_out_b),
        .frame_done(core_frame_done)
    );

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            start_meta_clk <= 1'b0;
            start_sync_clk <= 1'b0;
            start_seen_clk <= 1'b0;
            done_toggle_clk <= 1'b0;
            state <= S_IDLE;
            src_addr_clk <= 32'd0;
            dst_addr_clk <= 32'd0;
            beats_left <= 32'd0;
            itf_araddr <= 32'd0;
            itf_arvalid <= 1'b0;
            itf_rready <= 1'b0;
            itf_awaddr <= 32'd0;
            itf_awdata <= 512'd0;
            itf_awvalid <= 1'b0;
            input_beat <= 512'd0;
            output_beat <= 512'd0;
            feed_count <= 5'd0;
            out_count <= 5'd0;
            core_in_valid <= 1'b0;
            core_in_r <= 8'd0;
            core_in_g <= 8'd0;
            core_in_b <= 8'd0;
        end else begin
            start_meta_clk <= start_toggle_ra;
            start_sync_clk <= start_meta_clk;
            core_in_valid <= 1'b0;

            case (state)
                S_IDLE: begin
                    itf_arvalid <= 1'b0;
                    itf_rready <= 1'b0;
                    itf_awvalid <= 1'b0;
                    if (start_pulse_clk) begin
                        start_seen_clk <= start_sync_clk;
                        src_addr_clk <= src_addr_ra;
                        dst_addr_clk <= dst_addr_ra;
                        beats_left <= num_beats_ra;
                        state <= (num_beats_ra == 0) ? S_DONE : S_READ_REQ;
                    end
                end

                S_READ_REQ: begin
                    itf_araddr <= src_addr_clk;
                    itf_arvalid <= 1'b1;
                    if (itf_arvalid && itf_arready) begin
                        itf_arvalid <= 1'b0;
                        itf_rready <= 1'b1;
                        state <= S_WAIT_RDATA;
                    end
                end

                S_WAIT_RDATA: begin
                    if (itf_rvalid && itf_rready) begin
                        input_beat <= itf_rdata;
                        itf_rready <= 1'b0;
                        feed_count <= 5'd0;
                        out_count <= 5'd0;
                        output_beat <= 512'd0;
                        state <= S_PROCESS;
                    end
                end

                S_PROCESS: begin
                    if (feed_count < 5'd16) begin
                        core_in_valid <= 1'b1;
                        core_in_r <= input_beat[(feed_count * 32) + 23 -: 8];
                        core_in_g <= input_beat[(feed_count * 32) + 15 -: 8];
                        core_in_b <= input_beat[(feed_count * 32) + 7  -: 8];
                        feed_count <= feed_count + 5'd1;
                    end else begin
                        state <= S_DRAIN;
                    end

                    if (core_out_valid) begin
                        output_beat[(out_count * 32) + 23 -: 8] <= core_out_r;
                        output_beat[(out_count * 32) + 15 -: 8] <= core_out_g;
                        output_beat[(out_count * 32) + 7  -: 8] <= core_out_b;
                        out_count <= out_count + 5'd1;
                    end
                end

                S_DRAIN: begin
                    if (core_out_valid) begin
                        output_beat[(out_count * 32) + 23 -: 8] <= core_out_r;
                        output_beat[(out_count * 32) + 15 -: 8] <= core_out_g;
                        output_beat[(out_count * 32) + 7  -: 8] <= core_out_b;
                        out_count <= out_count + 5'd1;
                    end

                    if (out_count == 5'd16) begin
                        state <= S_WRITE_REQ;
                    end
                end

                S_WRITE_REQ: begin
                    itf_awaddr <= dst_addr_clk;
                    itf_awdata <= output_beat;
                    itf_awvalid <= 1'b1;
                    if (itf_awvalid && itf_awready) begin
                        itf_awvalid <= 1'b0;
                        src_addr_clk <= src_addr_clk + 32'd64;
                        dst_addr_clk <= dst_addr_clk + 32'd64;
                        beats_left <= beats_left - 32'd1;
                        if (beats_left == 32'd1) begin
                            state <= S_DONE;
                        end else begin
                            state <= S_READ_REQ;
                        end
                    end
                end

                S_DONE: begin
                    done_toggle_clk <= ~done_toggle_clk;
                    state <= S_IDLE;
                end

                default: begin
                    state <= S_IDLE;
                end
            endcase
        end
    end

endmodule

// Optional drop-in replacement for the vendor demo instance.
//
// Use this module only if the original vendor adder_top.v is removed from the
// Vivado project, otherwise there will be a duplicate module-name error.
module adder_top(
    input        [31:0]  itf_ra_awaddr,
    input        [31:0]  itf_ra_awdata,
    input                itf_ra_awvalid,
    output               itf_ra_awready,
    input        [31:0]  itf_ra_araddr,
    input                itf_ra_arvalid,
    output               itf_ra_arready,
    output       [31:0]  itf_ra_rdata,
    output               itf_ra_rvalid,
    input                itf_ra_rready,
    output       [31:0]  itf_awaddr,
    output      [511:0]  itf_awdata,
    output               itf_awvalid,
    input                itf_awready,
    output       [31:0]  itf_araddr,
    output               itf_arvalid,
    input                itf_arready,
    input       [511:0]  itf_rdata,
    input                itf_rvalid,
    output               itf_rready,
    output               reset_reg,
    input                clk,
    input                ra_clk,
    input                rst_n,
    input                ra_rst_n
);

    film_sim_customop_top U_film_sim_customop_top (
        .itf_ra_awaddr(itf_ra_awaddr),
        .itf_ra_awdata(itf_ra_awdata),
        .itf_ra_awvalid(itf_ra_awvalid),
        .itf_ra_awready(itf_ra_awready),
        .itf_ra_araddr(itf_ra_araddr),
        .itf_ra_arvalid(itf_ra_arvalid),
        .itf_ra_arready(itf_ra_arready),
        .itf_ra_rdata(itf_ra_rdata),
        .itf_ra_rvalid(itf_ra_rvalid),
        .itf_ra_rready(itf_ra_rready),
        .itf_awaddr(itf_awaddr),
        .itf_awdata(itf_awdata),
        .itf_awvalid(itf_awvalid),
        .itf_awready(itf_awready),
        .itf_araddr(itf_araddr),
        .itf_arvalid(itf_arvalid),
        .itf_arready(itf_arready),
        .itf_rdata(itf_rdata),
        .itf_rvalid(itf_rvalid),
        .itf_rready(itf_rready),
        .reset_reg(reset_reg),
        .clk(clk),
        .ra_clk(ra_clk),
        .rst_n(rst_n),
        .ra_rst_n(ra_rst_n)
    );

endmodule
