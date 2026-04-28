# Vivado 工程集成说明

## 1. 当前 Vivado 工程信息

你当前的 Vivado 工程路径：

```text
C:\Vivado\project\test
```

复旦微示例 top 文件：

```text
C:\Vivado\fpai_demo_src_vivado\rtl\ai7030_edif_top.v
```

已有约束文件：

```text
C:\Vivado\fpai_demo_src_vivado\constrs_1\ai7030.xdc
C:\Vivado\fpai_demo_src_vivado\constrs_1\impl_constraints.xdc
```

## 2. 是否修改官方 top

当前不建议直接修改：

```text
ai7030_edif_top.v
```

原因：

- 该文件已经连接 PS、PL DDR、HDMI、SDI、CustomOp 总线和约束。
- 直接修改板级 top 容易引入 pin、时钟、复位、DDR 连接风险。
- 示例工程已经给了用户自定义算子的入口 `adder_top`，我们应该优先替换这个模块，而不是改板级 top。

我没有修改过这个文件。

## 3. 当前官方 top 中的用户算子入口

`ai7030_edif_top.v` 内部当前实例化：

```verilog
adder_top U_adder_top(
  .itf_ra_awaddr    (User_Reg_awwaddr),
  .itf_ra_awdata    (User_Reg_awwdata),
  .itf_ra_awvalid   (User_Reg_awwvalid),
  .itf_ra_awready   (User_Reg_awwready),
  .itf_ra_araddr    (User_Reg_araddr),
  .itf_ra_arvalid   (User_Reg_arvalid),
  .itf_ra_arready   (User_Reg_arready),
  .itf_ra_rdata     (User_Reg_rdata),
  .itf_ra_rvalid    (User_Reg_rvalid),
  .itf_ra_rready    (User_Reg_rready),
  .itf_awaddr       (User_Ddr_awwaddr),
  .itf_awdata       (User_Ddr_awwdata),
  .itf_awvalid      (User_Ddr_awwvalid),
  .itf_awready      (User_Ddr_awwready),
  .itf_araddr       (User_Ddr_araddr),
  .itf_arvalid      (User_Ddr_arvalid),
  .itf_arready      (User_Ddr_arready),
  .itf_rdata        (User_Ddr_rdata),
  .itf_rvalid       (User_Ddr_rvalid),
  .itf_rready       (User_Ddr_rready),
  .reset_reg        (),
  .clk              (hp_clk),
  .ra_clk           (gp_clk),
  .rst_n            (~hp_clk_rst),
  .ra_rst_n         (~gp_clk_rst)
);
```

因此我们的集成策略是：

```text
不改 ai7030_edif_top.v
→ 用新的 adder_top 实现替换原始 adder_top 示例
→ 新的 adder_top 内部调用 film_sim_customop_top
→ film_sim_customop_top 内部调用 film_sim_core
```

## 4. 需要加入 Vivado 的文件

把以下文件加入 Vivado 工程的 Design Sources：

```text
C:\Users\xch14\Documents\New project\rtl\film_sim_core.v
C:\Users\xch14\Documents\New project\rtl\film_sim_customop_top.v
```

其中：

- `film_sim_core.v` 是已经通过 Python Golden Model 对齐的像素级核心。
- `film_sim_customop_top.v` 是适配复旦微 CustomOp 总线的 wrapper。
- `film_sim_customop_top.v` 文件末尾提供了一个模块名为 `adder_top` 的兼容壳。

## 5. 需要从 Vivado 工程移除的文件

为了避免模块重名，需要从 Vivado 工程中移除原始示例文件：

```text
C:\Vivado\fpai_demo_src_vivado\rtl\adder_op\adder_top.v
```

注意：

```text
只从 Vivado 工程 Sources 中 Remove
不要从磁盘 Delete
```

如果不移除原始 `adder_top.v`，Vivado 会报 duplicate module definition，因为我们的 `film_sim_customop_top.v` 里也定义了 `adder_top`。

## 6. Vivado GUI 操作步骤

1. 打开工程：

```text
C:\Vivado\project\test\test.xpr
```

2. 在左侧 `Sources` 面板找到：

```text
adder_top.v
```

3. 右键该文件，选择：

```text
Remove File from Project
```

不要勾选删除磁盘文件。

4. 添加我们的两个 RTL 文件：

```text
Add Sources
→ Add or Create Design Sources
→ Add Files
```

选择：

```text
C:\Users\xch14\Documents\New project\rtl\film_sim_core.v
C:\Users\xch14\Documents\New project\rtl\film_sim_customop_top.v
```

5. 确认顶层仍然是：

```text
ai7030_edif_top
```

6. 点击：

```text
Run Synthesis
```

## 6.1 可选 Tcl 自动集成

如果你熟悉 Vivado Tcl Console，也可以打开 Vivado 工程后运行：

```tcl
source {C:/Users/xch14/Documents/New project/scripts/vivado_integrate_filmsim.tcl}
```

这个脚本会：

- 从工程 Sources 中移除原始 `adder_top.v`。
- 加入 `film_sim_core.v`。
- 加入 `film_sim_customop_top.v`。
- 保持顶层为 `ai7030_edif_top`。
- 不删除磁盘上的任何官方文件。

## 7. 当前 CustomOp wrapper 的数据格式

当前 wrapper 假设 DDR 数据格式为：

```text
512-bit 一个 beat
每个 beat 包含 16 个 32-bit word
每个 32-bit word 的低 24 bit 是 RGB888
word[23:16] = R
word[15:8]  = G
word[7:0]   = B
word[31:24] 保留
```

也就是：

```text
512-bit beat = pixel15 ... pixel1 pixel0
pixelN = {8'h00, R, G, B}
```

## 8. CustomOp 控制寄存器

复旦微示例使用：

```text
itf_ra_awaddr[17:2]
```

作为 32-bit word 地址。

当前 wrapper 的关键寄存器：

| Word 地址 | 名称 | 说明 |
|---:|---|---|
| `0x0000` | START | 写 bit0=1 启动 |
| `0x0001` | SRC_ADDR | 输入 DDR 起始地址 |
| `0x0002` | NUM_BEATS | 处理多少个 512-bit beat |
| `0x0003` | DST_ADDR | 输出 DDR 起始地址 |
| `0x0004` | WIDTH | 图像宽度 |
| `0x0005` | HEIGHT | 图像高度 |
| `0x0020` | STATUS | bit1=done |
| `0x0030` | VERSION | 当前返回 `0x20260422` |
| `0x0040` | RGB_GAIN_R_Q8 | R 增益 |
| `0x0041` | RGB_GAIN_G_Q8 | G 增益 |
| `0x0042` | RGB_GAIN_B_Q8 | B 增益 |
| `0x0043` | BRIGHTNESS | 亮度偏移 |
| `0x0044` | CONTRAST_Q8 | 对比度 |
| `0x0045` | SATURATION_Q8 | 饱和度 |
| `0x0046` | MONOCHROME_Q8 | 黑白混合 |
| `0x0047` | GRAIN_STRENGTH | 颗粒强度 |
| `0x0048` | GRAIN_SHADOW_Q8 | 暗部颗粒增强 |
| `0x0049` | GRAIN_SEED | 颗粒 seed |
| `0x004A` | VIGNETTE_Q8 | 暗角强度 |
| `0x0050~0x0058` | COLOR_Mxx_Q8 | 3x3 色彩矩阵 |
| `0x0077` | RESET | 写 bit0=1 软件复位 |

## 9. 当前实现边界

当前 wrapper 是第一版工程适配层，已经做到：

- 保持官方 top 不变。
- 对齐 `User_Reg_*` 控制接口。
- 对齐 `User_Ddr_*` 512-bit 数据接口。
- 内部调用已经验证通过的 `film_sim_core`。
- 支持默认 Classic Chrome-like 风格参数。
- 支持 CPU 后续通过寄存器修改主要风格参数。

后续还要继续增强：

- 增加更完整的 CPU Runtime 驱动。
- 明确板端 DDR 图像缓存地址和数据 packing。
- 根据实际 FPAI SDK 调整 `SRC_ADDR`、`DST_ADDR`、`NUM_BEATS` 的单位。
- 做综合资源和时序分析。
- 结合 NPU 输出参数写入这些寄存器。
