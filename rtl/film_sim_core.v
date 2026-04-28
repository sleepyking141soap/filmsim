`timescale 1ns / 1ps

// FilmSimCore pixel pipeline.
//
// The first implementation computed the whole film algorithm in one clock
// cycle. That matched the Python model, but created a very long path through
// gain, matrix, contrast, tone, grain, vignette, and clip logic. This version
// keeps the same streaming interface while spreading the work across short
// pipeline stages so Vivado can close timing in the 30TAI demo top.
//
// Pipeline overview:
//   S0  : input pixel + coordinate capture
//   S1  : RGB gain, hash seed, vignette geometry
//   S2  : color-matrix partial products, radius partials
//   S3  : color-matrix sum
//   S4  : contrast products, hash/radius scaling
//   S5  : contrast result + base noise
//   S6  : luminance and vignette attenuation products
//   S7  : luminance result + vignette mask selection
//   S8  : saturation products
//   S9  : saturation result
//   S10 : monochrome blend products
//   S11 : monochrome blend result
//   S12 : tone LUT
//   S13 : tone-domain luminance products
//   S14 : tone-domain luminance result
//   S15 : shadow factor
//   S16 : grain partial products
//   S17 : grain weight + noise strength
//   S18 : final grain scaling
//   S19 : add grain
//   S20 : vignette products
//   S21 : clip and stream output
module film_sim_core #(
    parameter integer IMG_WIDTH = 64,
    parameter integer IMG_HEIGHT = 64,
    parameter integer MAX_PIXELS = 4096
) (
    input  wire               clk,
    input  wire               rst_n,

    input  wire               in_valid,
    output wire               in_ready,
    input  wire [7:0]         in_r,
    input  wire [7:0]         in_g,
    input  wire [7:0]         in_b,

    input  wire signed [31:0] rgb_gain_r_q8,
    input  wire signed [31:0] rgb_gain_g_q8,
    input  wire signed [31:0] rgb_gain_b_q8,
    input  wire signed [31:0] brightness,
    input  wire signed [31:0] contrast_q8,
    input  wire signed [31:0] saturation_q8,
    input  wire signed [31:0] monochrome_q8,
    input  wire signed [31:0] grain_strength,
    input  wire signed [31:0] grain_shadow_q8,
    input  wire        [31:0] grain_seed,
    input  wire               vignette_lut_enable,
    input  wire signed [31:0] vignette_strength_q8,

    input  wire signed [31:0] color_m00_q8,
    input  wire signed [31:0] color_m01_q8,
    input  wire signed [31:0] color_m02_q8,
    input  wire signed [31:0] color_m10_q8,
    input  wire signed [31:0] color_m11_q8,
    input  wire signed [31:0] color_m12_q8,
    input  wire signed [31:0] color_m20_q8,
    input  wire signed [31:0] color_m21_q8,
    input  wire signed [31:0] color_m22_q8,

    output reg                out_valid,
    output reg  [7:0]         out_r,
    output reg  [7:0]         out_g,
    output reg  [7:0]         out_b,
    output reg                frame_done
);

    localparam integer PIPE_LAST = 21;
    localparam [15:0] IMG_WIDTH_LAST  = (IMG_WIDTH  > 1) ? (IMG_WIDTH  - 1) : 1;
    localparam [15:0] IMG_HEIGHT_LAST = (IMG_HEIGHT > 1) ? (IMG_HEIGHT - 1) : 1;
    localparam [20:0] HASH_MUL_LOW21 = 21'd772727;
    localparam [8:0]  VIGNETTE_RADIUS_SCALE_Q9 = 9'd21;

    assign in_ready = 1'b1;

    (* rom_style = "distributed" *) reg [7:0] tone_lut [0:255];
    reg [8:0] vignette_mask [0:MAX_PIXELS-1];

    integer init_i;

    reg [15:0] x_count;
    reg [15:0] y_count;
    reg [31:0] pixel_index;

    reg [PIPE_LAST:0] valid_pipe;
    reg [PIPE_LAST:0] last_pipe;

    // Stage 0: input capture and coordinate bookkeeping.
    reg [7:0]  s0_r;
    reg [7:0]  s0_g;
    reg [7:0]  s0_b;
    reg [15:0] s0_x;
    reg [15:0] s0_y;
    reg [31:0] s0_index;

    // Stage 1: RGB gains, coordinate hash products, and vignette geometry.
    reg signed [31:0] s1_r_gain;
    reg signed [31:0] s1_g_gain;
    reg signed [31:0] s1_b_gain;
    reg [31:0]        s1_hash_x;
    reg [31:0]        s1_hash_y;
    reg [15:0]        s1_dx;
    reg [15:0]        s1_dy;
    reg [8:0]         s1_mask_lut;

    // Stage 2: matrix partial products and squared vignette distance terms.
    reg signed [47:0] s2_m00p;
    reg signed [47:0] s2_m01p;
    reg signed [47:0] s2_m02p;
    reg signed [47:0] s2_m10p;
    reg signed [47:0] s2_m11p;
    reg signed [47:0] s2_m12p;
    reg signed [47:0] s2_m20p;
    reg signed [47:0] s2_m21p;
    reg signed [47:0] s2_m22p;
    reg [31:0]        s2_hash_n0;
    reg [31:0]        s2_dx2;
    reg [31:0]        s2_dy2;
    reg [8:0]         s2_mask_lut;

    // Stage 3: matrix sums and first hash xor.
    reg signed [31:0] s3_r_mat;
    reg signed [31:0] s3_g_mat;
    reg signed [31:0] s3_b_mat;
    reg [31:0]        s3_hash_n1;
    reg [31:0]        s3_dist2;
    reg [8:0]         s3_mask_lut;

    // Stage 4: contrast products, compact hash multiply, and radius scale.
    reg signed [47:0] s4_r_con_prod;
    reg signed [47:0] s4_g_con_prod;
    reg signed [47:0] s4_b_con_prod;
    reg [41:0]        s4_hash_prod21;
    reg [31:0]        s4_radius_prod;
    reg [8:0]         s4_mask_lut;

    // Stage 5: contrast results, noise byte, and approximate radius.
    reg signed [31:0] s5_r_con;
    reg signed [31:0] s5_g_con;
    reg signed [31:0] s5_b_con;
    reg signed [31:0] s5_noise;
    reg [8:0]         s5_radius2_q8;
    reg [8:0]         s5_mask_lut;

    // Stage 6: luminance and vignette attenuation products.
    reg signed [31:0] s6_r_con;
    reg signed [31:0] s6_g_con;
    reg signed [31:0] s6_b_con;
    reg signed [47:0] s6_lum_r_prod;
    reg signed [47:0] s6_lum_g_prod;
    reg signed [47:0] s6_lum_b_prod;
    reg signed [47:0] s6_atten_prod;
    reg signed [15:0] s6_vignette_strength_q8;
    reg signed [31:0] s6_noise;
    reg [8:0]         s6_mask_lut;

    // Stage 7: luminance and final mask selection.
    reg signed [31:0] s7_r_con;
    reg signed [31:0] s7_g_con;
    reg signed [31:0] s7_b_con;
    reg signed [31:0] s7_lum_y;
    reg signed [31:0] s7_noise;
    reg [8:0]         s7_mask_q8;

    // Stage 8: saturation products.
    reg signed [31:0] s8_lum_y;
    reg signed [47:0] s8_r_sat_prod;
    reg signed [47:0] s8_g_sat_prod;
    reg signed [47:0] s8_b_sat_prod;
    reg signed [31:0] s8_noise;
    reg [8:0]         s8_mask_q8;

    // Stage 9: saturation results.
    reg signed [31:0] s9_lum_y;
    reg signed [31:0] s9_r_sat;
    reg signed [31:0] s9_g_sat;
    reg signed [31:0] s9_b_sat;
    reg signed [31:0] s9_noise;
    reg [8:0]         s9_mask_q8;

    // Stage 10: monochrome blend products.
    reg signed [47:0] s10_lum_mono_prod;
    reg signed [47:0] s10_r_inv_prod;
    reg signed [47:0] s10_g_inv_prod;
    reg signed [47:0] s10_b_inv_prod;
    reg signed [31:0] s10_noise;
    reg [8:0]         s10_mask_q8;

    // Stage 11: monochrome blend results.
    reg signed [31:0] s11_r_mono;
    reg signed [31:0] s11_g_mono;
    reg signed [31:0] s11_b_mono;
    reg signed [31:0] s11_noise;
    reg [8:0]         s11_mask_q8;

    // Stage 12: tone LUT.
    reg signed [31:0] s12_r_tone;
    reg signed [31:0] s12_g_tone;
    reg signed [31:0] s12_b_tone;
    reg signed [31:0] s12_noise;
    reg [8:0]         s12_mask_q8;

    // Stage 13: toned luminance products.
    reg signed [31:0] s13_r_tone;
    reg signed [31:0] s13_g_tone;
    reg signed [31:0] s13_b_tone;
    reg signed [47:0] s13_lum_r_prod;
    reg signed [47:0] s13_lum_g_prod;
    reg signed [47:0] s13_lum_b_prod;
    reg signed [31:0] s13_noise;
    reg [8:0]         s13_mask_q8;

    // Stage 14: tone-domain luminance result.
    reg signed [31:0] s14_r_tone;
    reg signed [31:0] s14_g_tone;
    reg signed [31:0] s14_b_tone;
    reg signed [31:0] s14_lum_tone;
    reg signed [31:0] s14_noise;
    reg [8:0]         s14_mask_q8;

    // Stage 15: shadow factor.
    reg signed [31:0] s15_r_tone;
    reg signed [31:0] s15_g_tone;
    reg signed [31:0] s15_b_tone;
    reg signed [31:0] s15_shadow;
    reg signed [31:0] s15_noise;
    reg [8:0]         s15_mask_q8;

    // Stage 16: grain partial products.
    reg signed [31:0] s16_r_tone;
    reg signed [31:0] s16_g_tone;
    reg signed [31:0] s16_b_tone;
    reg signed [47:0] s16_grain_weight_prod;
    reg signed [47:0] s16_noise_strength_prod;
    reg [8:0]         s16_mask_q8;

    // Stage 17: grain weight and noise-strength result.
    reg signed [31:0] s17_r_tone;
    reg signed [31:0] s17_g_tone;
    reg signed [31:0] s17_b_tone;
    reg signed [31:0] s17_grain_weight_q8;
    reg signed [31:0] s17_noise_strength;
    reg [8:0]         s17_mask_q8;

    // Stage 18: final grain scale.
    reg signed [31:0] s18_r_tone;
    reg signed [31:0] s18_g_tone;
    reg signed [31:0] s18_b_tone;
    reg signed [47:0] s18_grain_scaled;
    reg [8:0]         s18_mask_q8;

    // Stage 19: add grain.
    reg signed [31:0] s19_r_grain;
    reg signed [31:0] s19_g_grain;
    reg signed [31:0] s19_b_grain;
    reg [8:0]         s19_mask_q8;

    // Stage 20: vignette products.
    reg signed [47:0] s20_r_vignette_prod;
    reg signed [47:0] s20_g_vignette_prod;
    reg signed [47:0] s20_b_vignette_prod;

    function signed [47:0] mul_s24_s16;
        input signed [23:0] value;
        input signed [15:0] coeff;
        begin
            mul_s24_s16 = value * coeff;
        end
    endfunction

    function signed [31:0] round_shift8_s48;
        input signed [47:0] value;
        begin
            round_shift8_s48 = (value + 48'sd128) >>> 8;
        end
    endfunction

    function signed [31:0] round_shift15_sym_s48;
        input signed [47:0] value;
        begin
            if (value >= 0) begin
                round_shift15_sym_s48 = (value + 48'sd16384) >>> 15;
            end else begin
                round_shift15_sym_s48 = -(((-value) + 48'sd16384) >>> 15);
            end
        end
    endfunction

    function [7:0] clip_u8;
        input signed [31:0] value;
        begin
            if (value < 0) begin
                clip_u8 = 8'd0;
            end else if (value > 255) begin
                clip_u8 = 8'd255;
            end else begin
                clip_u8 = value[7:0];
            end
        end
    endfunction

    function [8:0] clip_mask_q8;
        input signed [31:0] value;
        begin
            if (value < 0) begin
                clip_mask_q8 = 9'd0;
            end else if (value > 256) begin
                clip_mask_q8 = 9'd256;
            end else begin
                clip_mask_q8 = value[8:0];
            end
        end
    endfunction

    function signed [23:0] to_s24;
        input signed [31:0] value;
        begin
            to_s24 = value[23:0];
        end
    endfunction

    function [8:0] scaled_radius_q8;
        input [31:0] radius_prod;
        reg [31:0] shifted;
        begin
            shifted = (radius_prod + 32'd256) >> 9;
            if (shifted > 32'd320) begin
                scaled_radius_q8 = 9'd320;
            end else begin
                scaled_radius_q8 = shifted[8:0];
            end
        end
    endfunction

    function [31:0] hash_x_product_low32;
        input [15:0] x;
        reg [47:0] product;
        begin
            product = x * 32'd1103515245;
            hash_x_product_low32 = product[31:0];
        end
    endfunction

    function [31:0] hash_y_product_low32;
        input [15:0] y;
        reg [47:0] product;
        begin
            product = y * 32'd12345;
            hash_y_product_low32 = product[31:0];
        end
    endfunction

    function [15:0] abs_center_delta;
        input [15:0] coord;
        input [15:0] span;
        reg signed [17:0] delta;
        begin
            delta = $signed({1'b0, coord, 1'b0}) - $signed({2'b0, span});
            if (delta < 0) begin
                abs_center_delta = -delta;
            end else begin
                abs_center_delta = delta[15:0];
            end
        end
    endfunction

    function [7:0] default_classic_chrome_tone;
        input [7:0] x;
        reg [31:0] y;
        begin
            if (x < 8'd32) begin
                y = 8 + (((x - 0) * (28 - 8) + 16) / 32);
            end else if (x < 8'd96) begin
                y = 28 + (((x - 32) * (92 - 28) + 32) / 64);
            end else if (x < 8'd160) begin
                y = 92 + (((x - 96) * (165 - 92) + 32) / 64);
            end else if (x < 8'd224) begin
                y = 165 + (((x - 160) * (228 - 165) + 32) / 64);
            end else begin
                y = 228 + (((x - 224) * (248 - 228) + 15) / 31);
            end

            if (y > 255) begin
                default_classic_chrome_tone = 8'd255;
            end else begin
                default_classic_chrome_tone = y[7:0];
            end
        end
    endfunction

    initial begin
        for (init_i = 0; init_i < 256; init_i = init_i + 1) begin
            tone_lut[init_i] = default_classic_chrome_tone(init_i[7:0]);
        end

        for (init_i = 0; init_i < MAX_PIXELS; init_i = init_i + 1) begin
            vignette_mask[init_i] = 9'd256;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            x_count <= 16'd0;
            y_count <= 16'd0;
            pixel_index <= 32'd0;
            valid_pipe <= {PIPE_LAST + 1{1'b0}};
            last_pipe <= {PIPE_LAST + 1{1'b0}};
            out_valid <= 1'b0;
            out_r <= 8'd0;
            out_g <= 8'd0;
            out_b <= 8'd0;
            frame_done <= 1'b0;
        end else begin
            valid_pipe <= {valid_pipe[PIPE_LAST-1:0], in_valid};
            last_pipe <= {last_pipe[PIPE_LAST-1:0], (in_valid && (pixel_index == (IMG_WIDTH * IMG_HEIGHT - 1)))};

            if (in_valid) begin
                s0_r <= in_r;
                s0_g <= in_g;
                s0_b <= in_b;
                s0_x <= x_count;
                s0_y <= y_count;
                s0_index <= pixel_index;

                if (pixel_index == (IMG_WIDTH * IMG_HEIGHT - 1)) begin
                    pixel_index <= 32'd0;
                    x_count <= 16'd0;
                    y_count <= 16'd0;
                end else begin
                    pixel_index <= pixel_index + 32'd1;
                    if (x_count == IMG_WIDTH - 1) begin
                        x_count <= 16'd0;
                        y_count <= y_count + 16'd1;
                    end else begin
                        x_count <= x_count + 16'd1;
                    end
                end
            end

            // Stage 1.
            s1_r_gain <= round_shift8_s48(mul_s24_s16({16'd0, s0_r}, rgb_gain_r_q8[15:0]));
            s1_g_gain <= round_shift8_s48(mul_s24_s16({16'd0, s0_g}, rgb_gain_g_q8[15:0]));
            s1_b_gain <= round_shift8_s48(mul_s24_s16({16'd0, s0_b}, rgb_gain_b_q8[15:0]));
            s1_hash_x <= hash_x_product_low32(s0_x);
            s1_hash_y <= hash_y_product_low32(s0_y);
            s1_dx <= abs_center_delta(s0_x, IMG_WIDTH_LAST);
            s1_dy <= abs_center_delta(s0_y, IMG_HEIGHT_LAST);
            s1_mask_lut <= vignette_mask[s0_index];

            // Stage 2.
            s2_m00p <= mul_s24_s16(s1_r_gain[23:0], color_m00_q8[15:0]);
            s2_m01p <= mul_s24_s16(s1_g_gain[23:0], color_m01_q8[15:0]);
            s2_m02p <= mul_s24_s16(s1_b_gain[23:0], color_m02_q8[15:0]);
            s2_m10p <= mul_s24_s16(s1_r_gain[23:0], color_m10_q8[15:0]);
            s2_m11p <= mul_s24_s16(s1_g_gain[23:0], color_m11_q8[15:0]);
            s2_m12p <= mul_s24_s16(s1_b_gain[23:0], color_m12_q8[15:0]);
            s2_m20p <= mul_s24_s16(s1_r_gain[23:0], color_m20_q8[15:0]);
            s2_m21p <= mul_s24_s16(s1_g_gain[23:0], color_m21_q8[15:0]);
            s2_m22p <= mul_s24_s16(s1_b_gain[23:0], color_m22_q8[15:0]);
            s2_hash_n0 <= s1_hash_x + s1_hash_y + grain_seed;
            s2_dx2 <= s1_dx * s1_dx;
            s2_dy2 <= s1_dy * s1_dy;
            s2_mask_lut <= s1_mask_lut;

            // Stage 3.
            s3_r_mat <= round_shift8_s48(s2_m00p + s2_m01p + s2_m02p);
            s3_g_mat <= round_shift8_s48(s2_m10p + s2_m11p + s2_m12p);
            s3_b_mat <= round_shift8_s48(s2_m20p + s2_m21p + s2_m22p);
            s3_hash_n1 <= s2_hash_n0 ^ (s2_hash_n0 >> 16);
            s3_dist2 <= s2_dx2 + s2_dy2;
            s3_mask_lut <= s2_mask_lut;

            // Stage 4.
            s4_r_con_prod <= mul_s24_s16(to_s24(s3_r_mat - 32'sd128), contrast_q8[15:0]);
            s4_g_con_prod <= mul_s24_s16(to_s24(s3_g_mat - 32'sd128), contrast_q8[15:0]);
            s4_b_con_prod <= mul_s24_s16(to_s24(s3_b_mat - 32'sd128), contrast_q8[15:0]);
            s4_hash_prod21 <= s3_hash_n1[20:0] * HASH_MUL_LOW21;
            s4_radius_prod <= s3_dist2 * VIGNETTE_RADIUS_SCALE_Q9;
            s4_mask_lut <= s3_mask_lut;

            // Stage 5.
            s5_r_con <= round_shift8_s48(s4_r_con_prod) + 32'sd128 + brightness;
            s5_g_con <= round_shift8_s48(s4_g_con_prod) + 32'sd128 + brightness;
            s5_b_con <= round_shift8_s48(s4_b_con_prod) + 32'sd128 + brightness;
            s5_noise <= {24'd0, (s4_hash_prod21[7:0] ^ s4_hash_prod21[20:13])} - 32'sd128;
            s5_radius2_q8 <= scaled_radius_q8(s4_radius_prod);
            s5_mask_lut <= s4_mask_lut;

            // Stage 6.
            s6_r_con <= s5_r_con;
            s6_g_con <= s5_g_con;
            s6_b_con <= s5_b_con;
            s6_lum_r_prod <= mul_s24_s16(s5_r_con[23:0], 16'sd77);
            s6_lum_g_prod <= mul_s24_s16(s5_g_con[23:0], 16'sd150);
            s6_lum_b_prod <= mul_s24_s16(s5_b_con[23:0], 16'sd29);
            s6_atten_prod <= mul_s24_s16({15'd0, s5_radius2_q8}, vignette_strength_q8[15:0]);
            s6_vignette_strength_q8 <= vignette_strength_q8[15:0];
            s6_noise <= s5_noise;
            s6_mask_lut <= s5_mask_lut;

            // Stage 7.
            s7_r_con <= s6_r_con;
            s7_g_con <= s6_g_con;
            s7_b_con <= s6_b_con;
            s7_lum_y <= round_shift8_s48(s6_lum_r_prod + s6_lum_g_prod + s6_lum_b_prod);
            s7_noise <= s6_noise;
            if (vignette_lut_enable) begin
                s7_mask_q8 <= s6_mask_lut;
            end else if (s6_vignette_strength_q8 <= 0) begin
                s7_mask_q8 <= 9'd256;
            end else begin
                s7_mask_q8 <= clip_mask_q8(32'sd256 - round_shift8_s48(s6_atten_prod));
            end

            // Stage 8.
            s8_lum_y <= s7_lum_y;
            s8_r_sat_prod <= mul_s24_s16(to_s24(s7_r_con - s7_lum_y), saturation_q8[15:0]);
            s8_g_sat_prod <= mul_s24_s16(to_s24(s7_g_con - s7_lum_y), saturation_q8[15:0]);
            s8_b_sat_prod <= mul_s24_s16(to_s24(s7_b_con - s7_lum_y), saturation_q8[15:0]);
            s8_noise <= s7_noise;
            s8_mask_q8 <= s7_mask_q8;

            // Stage 9.
            s9_lum_y <= s8_lum_y;
            s9_r_sat <= s8_lum_y + round_shift8_s48(s8_r_sat_prod);
            s9_g_sat <= s8_lum_y + round_shift8_s48(s8_g_sat_prod);
            s9_b_sat <= s8_lum_y + round_shift8_s48(s8_b_sat_prod);
            s9_noise <= s8_noise;
            s9_mask_q8 <= s8_mask_q8;

            // Stage 10.
            s10_lum_mono_prod <= mul_s24_s16(s9_lum_y[23:0], monochrome_q8[15:0]);
            s10_r_inv_prod <= mul_s24_s16(s9_r_sat[23:0], (16'sd256 - monochrome_q8[15:0]));
            s10_g_inv_prod <= mul_s24_s16(s9_g_sat[23:0], (16'sd256 - monochrome_q8[15:0]));
            s10_b_inv_prod <= mul_s24_s16(s9_b_sat[23:0], (16'sd256 - monochrome_q8[15:0]));
            s10_noise <= s9_noise;
            s10_mask_q8 <= s9_mask_q8;

            // Stage 11.
            s11_r_mono <= round_shift8_s48(s10_lum_mono_prod + s10_r_inv_prod);
            s11_g_mono <= round_shift8_s48(s10_lum_mono_prod + s10_g_inv_prod);
            s11_b_mono <= round_shift8_s48(s10_lum_mono_prod + s10_b_inv_prod);
            s11_noise <= s10_noise;
            s11_mask_q8 <= s10_mask_q8;

            // Stage 12.
            s12_r_tone <= {24'd0, tone_lut[clip_u8(s11_r_mono)]};
            s12_g_tone <= {24'd0, tone_lut[clip_u8(s11_g_mono)]};
            s12_b_tone <= {24'd0, tone_lut[clip_u8(s11_b_mono)]};
            s12_noise <= s11_noise;
            s12_mask_q8 <= s11_mask_q8;

            // Stage 13.
            s13_r_tone <= s12_r_tone;
            s13_g_tone <= s12_g_tone;
            s13_b_tone <= s12_b_tone;
            s13_lum_r_prod <= mul_s24_s16(s12_r_tone[23:0], 16'sd77);
            s13_lum_g_prod <= mul_s24_s16(s12_g_tone[23:0], 16'sd150);
            s13_lum_b_prod <= mul_s24_s16(s12_b_tone[23:0], 16'sd29);
            s13_noise <= s12_noise;
            s13_mask_q8 <= s12_mask_q8;

            // Stage 14.
            s14_r_tone <= s13_r_tone;
            s14_g_tone <= s13_g_tone;
            s14_b_tone <= s13_b_tone;
            s14_lum_tone <= round_shift8_s48(s13_lum_r_prod + s13_lum_g_prod + s13_lum_b_prod);
            s14_noise <= s13_noise;
            s14_mask_q8 <= s13_mask_q8;

            // Stage 15.
            s15_r_tone <= s14_r_tone;
            s15_g_tone <= s14_g_tone;
            s15_b_tone <= s14_b_tone;
            if ((32'sd160 - s14_lum_tone) > 0) begin
                s15_shadow <= 32'sd160 - s14_lum_tone;
            end else begin
                s15_shadow <= 32'sd0;
            end
            s15_noise <= s14_noise;
            s15_mask_q8 <= s14_mask_q8;

            // Stage 16.
            s16_r_tone <= s15_r_tone;
            s16_g_tone <= s15_g_tone;
            s16_b_tone <= s15_b_tone;
            s16_grain_weight_prod <= mul_s24_s16(s15_shadow[23:0], grain_shadow_q8[15:0]);
            s16_noise_strength_prod <= mul_s24_s16(s15_noise[23:0], grain_strength[15:0]);
            s16_mask_q8 <= s15_mask_q8;

            // Stage 17.
            s17_r_tone <= s16_r_tone;
            s17_g_tone <= s16_g_tone;
            s17_b_tone <= s16_b_tone;
            s17_grain_weight_q8 <= 32'sd256 + round_shift8_s48(s16_grain_weight_prod);
            s17_noise_strength <= s16_noise_strength_prod[31:0];
            s17_mask_q8 <= s16_mask_q8;

            // Stage 18.
            s18_r_tone <= s17_r_tone;
            s18_g_tone <= s17_g_tone;
            s18_b_tone <= s17_b_tone;
            s18_grain_scaled <= mul_s24_s16(s17_noise_strength[23:0], s17_grain_weight_q8[15:0]);
            s18_mask_q8 <= s17_mask_q8;

            // Stage 19.
            s19_r_grain <= s18_r_tone + round_shift15_sym_s48(s18_grain_scaled);
            s19_g_grain <= s18_g_tone + round_shift15_sym_s48(s18_grain_scaled);
            s19_b_grain <= s18_b_tone + round_shift15_sym_s48(s18_grain_scaled);
            s19_mask_q8 <= s18_mask_q8;

            // Stage 20.
            s20_r_vignette_prod <= mul_s24_s16(s19_r_grain[23:0], {7'd0, s19_mask_q8});
            s20_g_vignette_prod <= mul_s24_s16(s19_g_grain[23:0], {7'd0, s19_mask_q8});
            s20_b_vignette_prod <= mul_s24_s16(s19_b_grain[23:0], {7'd0, s19_mask_q8});

            // Stage 21.
            out_r <= clip_u8(round_shift8_s48(s20_r_vignette_prod));
            out_g <= clip_u8(round_shift8_s48(s20_g_vignette_prod));
            out_b <= clip_u8(round_shift8_s48(s20_b_vignette_prod));
            out_valid <= valid_pipe[PIPE_LAST-1];
            frame_done <= valid_pipe[PIPE_LAST-1] && last_pipe[PIPE_LAST-1];
        end
    end

endmodule
