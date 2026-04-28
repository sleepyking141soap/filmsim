# FilmSim-FPAI

基于复旦微 30TAI 平台的胶片模拟项目代码仓库。当前仓库同时保存：

- Python 参考算法与测试向量导出脚本
- FPGA 胶片模拟 RTL 与 testbench
- Vivado 集成辅助脚本与时序修复 hook
- 设计文档、寄存器说明和联调说明

## 当前状态

- Python 参考算法可正常运行，支持多种胶片风格配置。
- `rtl/film_sim_core.v` 已完成 22 级流水线化，避免单周期超长组合路径。
- RTL 对拍已通过，当前验证用例结果为 `max_abs_error=0`。
- 当前 FPGA 验证主路径为 `64x64` 的 `classic_chrome` 风格。
- 正式 Vivado 工程 `C:\Vivado\project\film_sim` 已同步 AI core PLL 修复，最新实现报告显示 `All user specified timing constraints are met.`。

## 仓库与工程关系

这个仓库位于：

```text
C:\Users\xch14\Documents\New project
```

正式 Vivado 工程位于：

```text
C:\Vivado\project\film_sim
```

Vivado 工程没有复制一份 RTL 到工程目录，而是直接引用本仓库里的源码：

- `rtl/film_sim_core.v`
- `rtl/film_sim_customop_top.v`

原厂 top 和约束仍在：

```text
C:\Vivado\fpai_demo_src_vivado
```

其中原厂 top 文件：

```text
C:\Vivado\fpai_demo_src_vivado\rtl\ai7030_edif_top.v
```

当前保持不修改。自定义算子通过 `film_sim_customop_top.v` 中的 `adder_top` 兼容封装接入原厂工程。

## 关键文件

- `rtl/film_sim_core.v`：像素级胶片模拟核心，包含 gain、颜色矩阵、contrast、saturation、tone LUT、grain、vignette。
- `rtl/film_sim_customop_top.v`：30TAI demo 接口封装，适配寄存器口和 512-bit 数据口。
- `tb/tb_film_sim_core.sv`：RTL 仿真 testbench。
- `scripts/run_reference.py`：Python 参考算法。
- `scripts/export_test_vectors.py`：从图片和风格配置导出 RTL 测试向量。
- `scripts/compare_output.py`：比较 RTL 输出与 Python 参考输出。
- `scripts/run_xsim.ps1`：运行 XSIM 仿真。
- `scripts/ai_core_pll_fix_hook.tcl`：正式工程通过时序所需的 AI core PLL 修复 hook。
- `scripts/vivado_integrate_filmsim.tcl`：将 FilmSim RTL 接入已打开 Vivado 工程的辅助脚本。

## 常用命令

安装依赖：

```powershell
python -m pip install -r requirements.txt
```

运行 Python 参考算法：

```powershell
python scripts/run_reference.py
```

导出 RTL 测试向量：

```powershell
python scripts/export_test_vectors.py --image 1489774-20210424182908213-1752331467.png --style classic_chrome --crop 64x64+0+0
```

运行 XSIM 仿真：

```powershell
powershell -ExecutionPolicy Bypass -File scripts/run_xsim.ps1
```

比较 RTL 输出与参考输出：

```powershell
python scripts/compare_output.py --metadata vectors/generated/1489774-20210424182908213-1752331467__classic_chrome__64x64_x0_y0/metadata.json --actual sim/actual_rgb.mem
```

## 当前时序结论

正式工程最新实现结果位于：

```text
C:\Vivado\project\film_sim\film_sim.runs\impl_1
```

最新 bit 文件：

```text
C:\Vivado\project\film_sim\film_sim.runs\impl_1\ai7030_edif_top.bit
```

最新 timing summary 结论：

- `All user specified timing constraints are met.`
- 全局：`WNS = 0.030ns`，`TNS = 0.000ns`，`WHS = 0.029ns`，`TPWS = 0.000ns`
- 胶片算子时钟域 `clk_out1_clk_wiz_0` 为正裕量
- 原先超时的 `clk_out1_AI_CORE_CLK_ST` 已修正为 `500MHz` 并通过约束

## 提交策略

仓库只保留源码、配置、文档和目录占位文件，不提交本地测试数据和生成结果。已忽略的内容包括：

- `data/input/*`
- `data/output_ref/*`
- `reports/*.csv`
- `reports/*.json`
- `vectors/generated/*` 中的实际测试向量
- `sim/*.mem`、`sim/*.wdb` 等仿真输出
- `vivado_validation/` 和 `.vivado_validation*/` 本地验证副本
- `__pycache__/`、`.Xil/`、`xsim.dir/`、`.jou/.log/.pb/.wdb`

## 目录说明

```text
configs/             风格参数
constraints/         约束与时序相关辅助文件
data/                本地输入图、输出图，不上传实际内容
docs/                设计说明和接口文档
reports/             本地报告，不上传实际结果
rtl/                 RTL 源码
scripts/             Python / Vivado 辅助脚本
sim/                 本地仿真输出，仅保留占位文件
tb/                  RTL testbench
vectors/generated/   本地测试向量，仅保留占位文件
```

后续继续只维护这个根目录 `README.md`，不新增新的 README 文件。
