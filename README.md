# FilmSim-FPAI Golden Model

这是 30TAI 胶片模拟项目的第一步：PC 端胶片模拟 Golden Model。

它用于在上板前固定算法定义、生成参考输出、统计 CPU baseline，并为后续 NPU 参数预测和 FPGA 自定义硬算子提供对齐标准。

## 快速开始

安装依赖：

```powershell
python -m pip install -r requirements.txt
```

如果当前终端提示找不到 `python`，可以先使用 Codex 工作区自带的 Python：

```powershell
& "C:\Users\xch14\.cache\codex-runtimes\codex-primary-runtime\dependencies\python\python.exe" scripts/run_reference.py --create-sample
```

生成一张合成测试图，并运行 4 种胶片风格：

```powershell
python scripts/run_reference.py --create-sample
```

对 `data/input` 中的图片进行重复 CPU benchmark：

```powershell
python scripts/benchmark_cpu.py --repeat 10
```

## 目录说明

```text
configs/film_styles.json    胶片风格参数，使用 Q8 定点表达
scripts/run_reference.py    PC 端参考算法和单次耗时统计
scripts/benchmark_cpu.py    CPU-only 重复性能测试
data/input/                 输入图片
data/output_ref/            参考输出图片
data/compare/               后续 FPGA/NPU 输出对比目录
reports/baseline.csv        单次运行耗时
reports/cpu_benchmark.csv   CPU baseline 重复测试耗时
docs/golden_model.md        算法和部署说明
```

## 当前风格

- `classic_chrome`：低饱和、偏冷、对比适中。
- `warm_negative`：暖色、高光柔和、暗部略抬升。
- `vintage_film`：复古泛黄、低对比、明显颗粒。
- `mono_high_contrast`：高对比黑白、强颗粒。
