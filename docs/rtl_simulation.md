# RTL 仿真操作说明

## 1. 本阶段目标

第三阶段新增了：

```text
rtl/film_sim_core.v
tb/tb_film_sim_core.sv
```

`film_sim_core.v` 保留完整 Golden Model 功能：

```text
RGB gain
→ 3x3 color matrix
→ contrast + brightness
→ saturation / monochrome
→ tone curve LUT
→ grain hash
→ vignette mask lookup
→ clip
```

其中：

- `grain` 在 RTL 中直接实现坐标 hash。
- `vignette` 通过 `vignette_mask.mem` 查表实现，避免在 FPGA 中实时复现浮点 mask 计算。

## 2. 先导出测试向量

```powershell
python scripts/export_test_vectors.py --image 1489774-20210424182908213-1752331467.png --style classic_chrome --crop 64x64+0+0
```

输出目录类似：

```text
vectors/generated/1489774-20210424182908213-1752331467__classic_chrome__64x64_x0_y0
```

## 3. Vivado XSIM 仿真思路

如果 Vivado 命令行工具已加入 PATH，推荐在项目根目录直接运行：

```powershell
powershell -ExecutionPolicy Bypass -File scripts/run_xsim.ps1 -CaseDir vectors/generated/1489774-20210424182908213-1752331467__classic_chrome__64x64_x0_y0 -Actual sim/actual_rgb.mem
```

这个脚本会依次调用：

```powershell
xvlog -sv rtl/film_sim_core.v tb/tb_film_sim_core.sv
xelab tb_film_sim_core -debug typical
xsim tb_film_sim_core -runall -testplusarg CASE_DIR=vectors/generated/1489774-20210424182908213-1752331467__classic_chrome__64x64_x0_y0 -testplusarg ACTUAL=sim/actual_rgb.mem
```

仿真完成后，testbench 会生成：

```text
sim/actual_rgb.mem
```

## 4. 对比 RTL 输出

```powershell
python scripts/compare_output.py --metadata vectors/generated/1489774-20210424182908213-1752331467__classic_chrome__64x64_x0_y0/metadata.json --actual sim/actual_rgb.mem
```

理想结果：

```text
PASS: max_abs_error=0 或 max_abs_error<=1
```

如果出现较大误差，优先排查：

- RGB 通道顺序是否为 `RRGGBB`。
- signed/unsigned 是否写错。
- Q8 乘法是否加了 `+128` 再右移。
- Tone LUT 是否加载到 `dut.tone_lut`。
- Vignette mask 是否加载到 `dut.vignette_mask`。
- `register_writes.mem` 是否正确写入所有参数。
