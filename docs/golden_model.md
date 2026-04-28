# 胶片模拟 Golden Model 设计说明

## 1. 当前阶段目标

第一阶段只做 PC 端参考模型，不直接写 Verilog，也不依赖 30TAI 开发板。

该模型有三个作用：

- 固定胶片模拟算法定义。
- 生成 FPGA 输出需要对齐的参考图像。
- 记录 CPU-only baseline，为后续展示 NPU + FPGA 加速比做准备。

## 2. 输入输出

输入：

```text
data/input/*.jpg
data/input/*.png
data/input/*.bmp
data/input/*.tif
```

输出：

```text
data/output_ref/<style>/<image>__<style>.png
reports/baseline.csv
reports/cpu_benchmark.csv
```

## 3. 算法流水线

当前 Golden Model 的流水线为：

```text
RGB 输入
→ RGB gain
→ 3x3 color matrix
→ contrast + brightness
→ saturation / monochrome blend
→ 1D tone curve LUT
→ deterministic film grain
→ vignette mask
→ RGB 输出
```

这条链路刻意避开复杂浮点网络后处理，方便后续映射到 FPGA 流水线。

## 4. 定点参数规范

配置文件 `configs/film_styles.json` 中大多数增益参数使用 Q8 表示：

```text
256 = 1.0
128 = 0.5
384 = 1.5
```

例如：

```json
"contrast_q8": 276
```

表示对比度系数约为：

```text
276 / 256 = 1.078125
```

这种表示方式可以直接转成 Verilog 中的乘法和右移：

```verilog
out = (in * coeff_q8 + 8'd128) >> 8;
```

## 5. 各级处理公式

RGB 增益：

```text
R1 = R0 * gain_r_q8 / 256
G1 = G0 * gain_g_q8 / 256
B1 = B0 * gain_b_q8 / 256
```

3x3 色彩矩阵：

```text
R2 = (m00 * R1 + m01 * G1 + m02 * B1) / 256
G2 = (m10 * R1 + m11 * G1 + m12 * B1) / 256
B2 = (m20 * R1 + m21 * G1 + m22 * B1) / 256
```

亮度和对比度：

```text
C = contrast_q8
R3 = (R2 - 128) * C / 256 + 128 + brightness
G3 = (G2 - 128) * C / 256 + 128 + brightness
B3 = (B2 - 128) * C / 256 + 128 + brightness
```

亮度估计：

```text
Y = (77 * R + 150 * G + 29 * B) / 256
```

饱和度：

```text
R4 = Y + (R3 - Y) * saturation_q8 / 256
G4 = Y + (G3 - Y) * saturation_q8 / 256
B4 = Y + (B3 - Y) * saturation_q8 / 256
```

黑白混合：

```text
RGB5 = Gray * monochrome_q8 / 256 + RGB4 * (256 - monochrome_q8) / 256
```

Tone Curve：

```text
RGB6 = tone_lut[RGB5]
```

胶片颗粒：

```text
noise = hash(x, y, seed) - 128
shadow_weight = 1 + max(0, 160 - Y) * grain_shadow_q8 / 256
scaled = noise * grain_strength * shadow_weight
delta = round_signed(scaled / 32768)
RGB7 = RGB6 + delta
```

暗角：

```text
RGB8 = RGB7 * vignette_mask(x, y) / 256
```

## 6. 为什么这一步对后续重要

后续 FPGA 自定义算子 `FilmSimCore` 应该优先复现这套流水线。

建议验证流程：

```text
Python Golden Model 输出
→ Verilog testbench 输出
→ Python 脚本逐像素比较
→ 上板 FPGA 输出
→ 与 Golden Model 比较 PSNR / SSIM / 最大误差
```

如果 FPGA 为了节省资源修改了某一级算法，例如暗角改为查表或颗粒改为 LFSR，应在文档中说明差异，并用图像指标证明结果接近。

## 7. 与 NPU 的关系

当前 `film_styles.json` 中的风格参数可以先看成“人工设定的 NPU 输出”。

第二阶段可以训练一个轻量模型 `FilmParamNet`：

```text
输入 224x224 缩略图
输出 exposure / contrast / saturation / grain / vignette / style_weight
```

在系统部署时：

```text
CPU 读取图片
→ 缩放后送入 NPU
→ NPU 输出参数
→ CPU 将参数写入 FPGA IP 寄存器或参数 RAM
→ FPGA 对原始分辨率图像执行 FilmSimCore
```

这样答辩时可以说明：

- NPU 负责图像内容理解和风格参数预测。
- FPGA 负责全分辨率逐像素渲染。
- CPU 只做调度和 IO。

## 8. 操作命令

首次安装依赖：

```powershell
python -m pip install -r requirements.txt
```

如果 Windows 终端提示找不到 `python`，当前 Codex 工作区可先使用：

```powershell
& "C:\Users\xch14\.cache\codex-runtimes\codex-primary-runtime\dependencies\python\python.exe" scripts/run_reference.py --create-sample
```

生成合成样例并运行参考算法：

```powershell
python scripts/run_reference.py --create-sample
```

如果已经把真实图片放入 `data/input`：

```powershell
python scripts/run_reference.py
```

重复测试 CPU baseline：

```powershell
python scripts/benchmark_cpu.py --repeat 10
```

## 9. 第一阶段完成标准

完成第一阶段时，应至少得到：

- `data/output_ref` 下每种风格的输出图片。
- `reports/baseline.csv` 单次处理耗时。
- `reports/cpu_benchmark.csv` 多次重复 CPU baseline。
- 一组你们认为效果比较好的风格参数。

这些材料会直接进入后续 FPGA 算子设计文档和最终答辩 PPT。
