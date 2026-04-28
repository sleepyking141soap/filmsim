# FilmSimCore 寄存器与参数表

## 1. 接口建议

`FilmSimCore` 第一版推荐使用：

| 接口 | 用途 |
|---|---|
| AXI4-Lite slave | CPU 配置控制寄存器和风格参数 |
| AXI4-Stream slave | 输入 RGB888 像素流 |
| AXI4-Stream master | 输出 RGB888 像素流 |
| IRQ | 可选，通知 CPU 一帧处理完成 |

如果后续直接读写 DDR，可在 AXI4-Lite 中增加源地址、目标地址和 stride，并接入 AXI DMA 或 AXI master。

## 1.1 30TAI 示例工程中的地址约定

复旦微示例 top 中的 CustomOp 寄存器接口不是标准 AXI-Lite 命名，而是：

```text
User_Reg_awwaddr
User_Reg_awwdata
User_Reg_awwvalid
User_Reg_awwready
User_Reg_araddr
User_Reg_arvalid
User_Reg_arready
User_Reg_rdata
User_Reg_rvalid
User_Reg_rready
```

示例 `reg_ctrl.v` 使用：

```text
itf_ra_awaddr[17:2]
itf_ra_araddr[17:2]
```

作为 32-bit word 地址。

因此，接入 `film_sim_customop_top.v` 时，软件侧写地址需要按 word address 左移 2 位变成 byte address。例如：

```text
word address 0x0040 → bus byte address 0x0100
```

详细 30TAI wrapper 地址表见：

```text
docs/vivado_fpai_integration.md
```

## 2. 控制寄存器

| 地址 | 名称 | 方向 | 说明 |
|---:|---|---|---|
| `0x0000` | `CTRL` | R/W | bit0=start，bit1=soft_reset，bit2=irq_enable |
| `0x0004` | `STATUS` | R | bit0=busy，bit1=done，bit2=error |
| `0x0008` | `WIDTH` | R/W | 当前帧宽度，单位 pixel |
| `0x000C` | `HEIGHT` | R/W | 当前帧高度，单位 pixel |
| `0x0010` | `SRC_ADDR_L` | R/W | 可选，DDR 输入地址低 32 位 |
| `0x0014` | `SRC_ADDR_H` | R/W | 可选，DDR 输入地址高 32 位 |
| `0x0018` | `DST_ADDR_L` | R/W | 可选，DDR 输出地址低 32 位 |
| `0x001C` | `DST_ADDR_H` | R/W | 可选，DDR 输出地址高 32 位 |
| `0x0020` | `PARAM_ADDR_L` | R/W | 可选，参数区地址低 32 位 |
| `0x0024` | `PARAM_ADDR_H` | R/W | 可选，参数区地址高 32 位 |
| `0x0028` | `STRIDE_BYTES` | R/W | 一行图像字节数，RGB888 时通常为 `width * 3` |
| `0x002C` | `STYLE_ID` | R/W | 软件生成的风格 ID，便于日志记录 |

## 3. 风格参数寄存器

| 地址 | 名称 | 格式 | 说明 |
|---:|---|---|---|
| `0x0030` | `RGB_GAIN_R_Q8` | unsigned Q8 | R 通道增益 |
| `0x0034` | `RGB_GAIN_G_Q8` | unsigned Q8 | G 通道增益 |
| `0x0038` | `RGB_GAIN_B_Q8` | unsigned Q8 | B 通道增益 |
| `0x003C` | `BRIGHTNESS` | signed int32 | 亮度偏移 |
| `0x0040` | `CONTRAST_Q8` | unsigned Q8 | 对比度 |
| `0x0044` | `SATURATION_Q8` | unsigned Q8 | 饱和度 |
| `0x0048` | `MONOCHROME_Q8` | unsigned Q8 | 黑白混合比例 |
| `0x004C` | `GRAIN_STRENGTH` | signed int32 | 颗粒强度 |
| `0x0050` | `GRAIN_SHADOW_Q8` | unsigned Q8 | 暗部颗粒增强 |
| `0x0054` | `GRAIN_SEED` | unsigned int32 | 颗粒随机种子 |
| `0x0058` | `VIGNETTE_STRENGTH_Q8` | unsigned Q8 | 暗角强度 |

## 4. 色彩矩阵寄存器

色彩矩阵为 signed Q8：

```text
[ M00 M01 M02 ]
[ M10 M11 M12 ]
[ M20 M21 M22 ]
```

| 地址 | 名称 |
|---:|---|
| `0x0060` | `COLOR_M00_Q8` |
| `0x0064` | `COLOR_M01_Q8` |
| `0x0068` | `COLOR_M02_Q8` |
| `0x006C` | `COLOR_M10_Q8` |
| `0x0070` | `COLOR_M11_Q8` |
| `0x0074` | `COLOR_M12_Q8` |
| `0x0078` | `COLOR_M20_Q8` |
| `0x007C` | `COLOR_M21_Q8` |
| `0x0080` | `COLOR_M22_Q8` |

## 5. Tone Curve LUT

从 `0x0100` 开始存放 1D Tone Curve。

为了减少 AXI-Lite 写次数，每个 32-bit word 打包 4 个 LUT entry：

```text
word[7:0]   = lut[i + 0]
word[15:8]  = lut[i + 1]
word[23:16] = lut[i + 2]
word[31:24] = lut[i + 3]
```

地址规则：

```text
addr = 0x0100 + i
i = 0, 4, 8, ..., 252
```

因此 Tone Curve 共 64 个 32-bit word，占用地址范围：

```text
0x0100 ~ 0x01FC
```

## 6. 性能计数器

| 地址 | 名称 | 方向 | 说明 |
|---:|---|---|---|
| `0x0200` | `CYCLE_COUNT_LO` | R | 最近一帧处理周期低 32 位 |
| `0x0204` | `CYCLE_COUNT_HI` | R | 最近一帧处理周期高 32 位 |
| `0x0208` | `PIXEL_COUNT` | R | 最近一帧处理像素数 |
| `0x020C` | `STALL_COUNT` | R | 因输入/输出 backpressure 产生的停顿周期 |

这些计数器对答辩很重要，可以证明 FPGA 自定义算子的真实性能，而不是只看软件计时。

## 7. 测试向量文件对应关系

`scripts/export_test_vectors.py` 会为每个 case 生成：

| 文件 | 说明 |
|---|---|
| `metadata.json` | 图像尺寸、裁剪区域、文件格式 |
| `input_rgb.mem` | Verilog testbench 输入像素 |
| `expected_rgb.mem` | Golden Model 期望输出像素 |
| `tone_curve_lut.mem` | 256 行 8-bit LUT |
| `tone_curve_lut.coe` | Vivado COE 格式 LUT |
| `vignette_mask.mem` | 每像素 9-bit Q8 暗角 mask |
| `registers.csv` | 人类可读寄存器表 |
| `register_writes.mem` | 每行 `ADDR DATA`，适合 testbench 读取 |
| `register_values.mem` | 仅 value，适合 `$readmemh` |
