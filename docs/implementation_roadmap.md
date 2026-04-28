# 实现路线说明

## 1. 原始十步路线

最初的高层路线是：

```text
1. PC 端 Golden Model
2. FilmParamNet 标签或模型
3. Icraft 编译 NPU 模型
4. Verilog/SystemVerilog 写 FilmSimCore 并 testbench 对齐
5. Procise 封装 FPGA IP
6. 生成 bitstream/BOOT.bin
7. 板端 Ubuntu + icraft serve
8. C++ Runtime App
9. CPU-only 对照程序
10. 演示界面和性能展示
```

这条路线仍然是最终目标，没有被推翻。

## 2. 当前实际执行路线

当前我们实际执行成：

```text
1. PC 端 Golden Model
2. 测试向量、算子规格、寄存器表
3. RTL FilmSimCore + testbench
4. RTL 与 Python 对齐
5. 再进入 NPU 参数预测和 Icraft 部署
6. 再进入 AXI 封装、Procise 工程、上板和 C++ Runtime
```

也就是说，我们把原始第 4 步的一部分提前拆成了“第 2 步测试向量/规格”，同时把 NPU 训练和 Icraft 编译后移。

## 3. 为什么做这个调整

主要原因是降低返工风险。

NPU 在本项目中的职责不是直接输出整张图，而是输出胶片模拟参数，例如：

```text
contrast
saturation
grain_strength
vignette_strength
tone curve
style weight
```

这些参数最终要写入 FPGA 的寄存器或参数 RAM。如果 FPGA 算子的参数格式、寄存器表、定点格式还没有固定，就先训练 NPU，会导致后续频繁改标签、改模型输出维度、改板端解析代码。

因此更稳的顺序是：

```text
先固定 Golden Model
→ 再固定 FPGA 参数 ABI
→ 再实现 RTL 并验证
→ 最后让 NPU 学会输出这些已经固定的参数
```

这里的“参数 ABI”指 CPU/NPU/FPGA 之间约定好的参数接口，包括：

```text
Q8 定点格式
寄存器地址
tone LUT 格式
vignette mask 格式
RGB mem 格式
```

## 4. 对评分是否有影响

这个调整对评分是正向的。

评分标准强调：

- 方案设计清晰。
- 数据流与自定义算子说明明确。
- 自定义硬算子正确完整。
- 与 NPU/CPU 协同合理。
- 性能对比可复现。

测试向量和寄存器表可以证明：

```text
Python 标准答案明确
RTL 输出可自动对比
CPU/NPU/FPGA 参数接口可复用
后续 AXI 封装不是拍脑袋接线
```

这会让答辩更像一个完整工程，而不是只展示几张效果图。

## 5. 后续如何回到 NPU 路线

当 RTL `FilmSimCore` 与 Python 对齐后，我们会回到原始路线中的 NPU 部分：

```text
1. 从 film_styles.json 生成训练标签
2. 写 FilmParamNet，输入 224x224 缩略图
3. 输出与 register_map.md 对齐的参数
4. 导出 ONNX
5. 用 Icraft 编译 json + raw
6. 板端 Runtime 读取 NPU 输出并写入 FPGA 寄存器
```

这样 NPU 的输出不再是抽象的“风格”，而是可以直接驱动 `FilmSimCore` 的硬件参数。

