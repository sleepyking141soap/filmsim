# FilmSimCore FPGA 算子规格

## 1. 定位

`FilmSimCore` 是本项目的 PL 自定义胶片模拟硬算子。

它的输入是一帧 RGB888 图像流，输出是一帧 RGB888 风格化图像。CPU 负责图像缓存、寄存器配置和启动控制；NPU 后续负责预测风格参数；`FilmSimCore` 负责全分辨率逐像素渲染。

## 2. 第一版硬件目标

第一版 RTL 不追求完全复刻商业相机胶片模拟，而是复现 PC 端 Golden Model 中已经固定的 FPGA 友好算法：

```text
RGB input
→ RGB gain
→ 3x3 color matrix
→ contrast + brightness
→ saturation / monochrome blend
→ 1D tone curve LUT
→ deterministic grain
→ vignette
→ clip
→ RGB output
```

## 3. 像素格式

输入输出格式：

```text
RGB888
R[7:0], G[7:0], B[7:0]
```

测试向量 `.mem` 文件格式：

```text
每行一个像素
24-bit hex
RRGGBB
按行优先顺序排列
```

示例：

```text
FF0000
00FF00
0000FF
```

## 4. 定点格式

大多数系数使用 Q8：

```text
256 = 1.0
128 = 0.5
384 = 1.5
```

推荐 RTL 乘法形式：

```verilog
y = (x * coeff_q8 + 128) >>> 8;
```

有符号系数，例如 3x3 色彩矩阵中的负数，必须使用 signed 乘法和足够宽的中间位宽。

## 5. 推荐流水线级

建议按以下 pipeline stage 拆分，便于时序收敛：

| Stage | 功能 | 主要运算 |
|---|---|---|
| S0 | 输入寄存 | RGB、x、y、valid |
| S1 | RGB gain | 3 个 Q8 乘法 |
| S2 | 3x3 color matrix | 9 个 signed Q8 乘法 + 3 路加法树 |
| S3 | contrast + brightness | 3 个 signed Q8 乘法 |
| S4 | luminance | `Y=(77R+150G+29B)>>8` |
| S5 | saturation / mono | 3 路插值 |
| S6 | tone LUT | 3 个 256x8 ROM/RAM 查表，或共享 LUT 多端口复制 |
| S7 | grain | 坐标 hash/LFSR 噪声 + 暗部权重 |
| S8 | vignette | mask 查表或简化距离衰减 |
| S9 | clip + output | 饱和裁剪到 8-bit |

## 6. 中间位宽建议

为避免溢出，建议：

| 信号 | 推荐位宽 |
|---|---|
| 输入 RGB | unsigned 8-bit |
| gain 后 RGB | signed 16-bit |
| 3x3 matrix 累加 | signed 24-bit |
| contrast 中间值 | signed 24-bit |
| luminance Y | signed 16-bit |
| grain delta | signed 16-bit |
| vignette 中间值 | signed 24-bit |
| 输出 RGB | unsigned 8-bit |

所有输出前都需要 clip：

```text
if value < 0: output = 0
else if value > 255: output = 255
else output = value[7:0]
```

## 7. Tone Curve LUT

Golden Model 导出的 `tone_curve_lut.mem` 包含 256 行，每行一个 8-bit hex。

RTL 可实现为：

```text
tone_r = tone_lut[r_in]
tone_g = tone_lut[g_in]
tone_b = tone_lut[b_in]
```

为了每周期处理一个像素，推荐复制 3 份 256x8 ROM/RAM，避免单端口冲突。

## 8. Grain 设计建议

PC 端 Golden Model 当前使用坐标 hash：

```text
noise = hash(x, y, seed) - 128
shadow_weight = 1 + max(0, 160 - Y) * grain_shadow_q8 / 256
scaled = noise * grain_strength * shadow_weight
delta = round_signed(scaled / 32768)
RGB = RGB + delta
```

RTL 第一版可以选择两种方式：

| 方式 | 优点 | 风险 |
|---|---|---|
| 精确复现坐标 hash | 与 Python 更容易逐像素对齐 | 乘法资源较多 |
| LFSR 伪随机噪声 | 资源低，速度快 | 与 Python 不能逐像素完全一致 |

建议第一版为了验证方便，先复现 hash 或先关闭 grain；后续优化时再替换成 LFSR，并在文档中说明与 Golden Model 的差异。

## 9. Vignette 设计建议

Golden Model 使用浮点预计算 mask。为了让第一版 RTL 同时保留暗角效果并尽量与 Python 逐像素对齐，`export_test_vectors.py` 会导出 `vignette_mask.mem`，RTL 通过查表读取每个像素的 9-bit Q8 mask。

| 方案 | 说明 |
|---|---|
| 预计算 mask 存 BRAM | 第一版采用，最容易接近 Python 结果 |
| 行列分离 LUT | 使用 `x_weight * y_weight` 近似暗角，资源较低 |
| 简化距离函数 | 使用 `abs(x-cx)+abs(y-cy)` 近似圆形暗角 |

后续上板时，如果整帧 mask 占用 BRAM 过多，可以再优化成行列分离 LUT；但在 RTL 单元验证阶段，优先使用 `vignette_mask.mem` 保证功能完整和结果可比。

## 10. 验证标准

推荐验证顺序：

```text
Python export_test_vectors.py
→ Verilog testbench 读 input_rgb.mem、tone_curve_lut.mem、vignette_mask.mem 和 register_writes.mem
→ RTL 输出 actual_rgb.mem
→ Python compare_output.py
```

通过标准建议：

```text
max_abs_error <= 1
PSNR > 48 dB
```

如果后续 grain 或 vignette 改用近似实现，可以单独放宽标准，并分别验证关闭该模块时的主流水线误差。
