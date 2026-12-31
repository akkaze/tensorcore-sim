# 图源与复现

> 每一张图都能从页面上读到的数字一路对回生成它的文件。Typst（`.typ`）与 drawsvg（`.py`）
> 的源码放在 `docs/figures/` 里，构建时会原样发布到站点的 `figures/` 目录，下面直接给链接；
> 写在正文里的 d2 代码没有独立文件，由构建钩子导出成每页一份的文本，同样可以下载。

图的产物都在 `assets/` 下，浅色版 `<name>.svg` 与深色版 `<name>-dark.svg` 成对出现。

## d2：内嵌在正文里的图

d2 代码块直接写在页面里，渲染由 `mkdocs-d2-plugin` 完成（`layout: tala`，浅色 theme 5、
深色 theme 200，`pad: 20`）。构建时 `hooks/export_sources.py` 会把每页的块顺序导出成一份
文本文件，块与块之间用 `# ===== 第 n 张（d2）=====` 分开——同一页的多张图会复用节点名，
合成一个 `.d2` 文件是编译不过的。

| 页面 | 内嵌图示源码（构建时导出） |
|------|--------------|
| 总览 | <a href="../figures/inline-index.txt">inline-index.txt</a> |
| 命令行：批量、topology 与输出 | <a href="../figures/inline-cli-batch.txt">inline-cli-batch.txt</a> |
| Rust API：模板、卷积与类型 | <a href="../figures/inline-api-templates.txt">inline-api-templates.txt</a> |
| 设计 | <a href="../figures/inline-design.txt">inline-design.txt</a> |
| 设计：缓冲、位宽与地址 | <a href="../figures/inline-design-memory.txt">inline-design-memory.txt</a> |
| 片上对齐粒度与带宽 | <a href="../figures/inline-onchip-alignment.txt">inline-onchip-alignment.txt</a> |
| 通道化张量格式 | <a href="../figures/inline-onchip-layout-formats.txt">inline-onchip-layout-formats.txt</a> |
| 算子图与建模局限 | <a href="../figures/inline-onchip-epilogue.txt">inline-onchip-epilogue.txt</a> |

## Typst：结构图与结果曲线

结构图与曲线图共用一个底座：`arch-kit.typ`（框、线、树的图元）与 `chart-kit.typ`
（配色、页面、缩放），它们本身不出图，被下面的文件 `#import`。

```bash
typst compile docs/figures/<name>.typ docs/assets/<name>.svg -f svg
typst compile --input dark=1 docs/figures/<name>.typ docs/assets/<name>-dark.svg -f svg
```

| 图源 | 产物 | 内容 |
|------|------|------|
| [pe-datapath.typ](figures/pe-datapath.typ) | `pe-datapath` | 混合精度 PE 的数据通路 |
| [mx-pe.typ](figures/mx-pe.typ) · [mx-array.typ](figures/mx-array.typ) | `mx-pe` / `mx-array` | MX 点积单元与阵列层 |
| [systolic-pe](figures/systolic-pe.typ) · [outer-array.typ](figures/outer-array.typ) | `systolic-pe` / `outer-array` | 脉动与外积的阵列层 |
| [cluster-split.typ](figures/cluster-split.typ) | `cluster-split` | 集群切分与 partial 归约 |
| [startup-pipeline.typ](figures/startup-pipeline.typ) | `startup-pipeline` | 三族换 tile 的流水线占用 |
| [family-layers.typ](figures/family-layers.typ) | `family-layers` | family / variant 两层树（根 → 三条族枝 → 族内 variant） |
| [addr-slice.typ](figures/addr-slice.typ) | `addr-slice` | 地址位切分与通道译码 |
| [elem-addr-channel.typ](figures/elem-addr-channel.typ) | `elem-addr-channel` | 元素 → 行 → 通道 → 通道内地址 |
| [arch-cycles.typ](figures/arch-cycles.typ) · [arch-throughput.typ](figures/arch-throughput.typ) · [arch-smallk.typ](figures/arch-smallk.typ) | `arch-*` | 周期构成、吞吐与启动代价 |
| [roofline.typ](figures/roofline.typ) · [roofline-ridge.typ](figures/roofline-ridge.typ) | `roofline*` | Roofline 与脊点 |
| [gemm-scale.typ](figures/gemm-scale.typ) · [decode-batch.typ](figures/decode-batch.typ) · [mtp-sweep.typ](figures/mtp-sweep.typ) | 同名 | 规模、批大小与 MTP 扫描 |
| [dataflow-bars.typ](figures/dataflow-bars.typ) · [precision-bars.typ](figures/precision-bars.typ) · [elem-format.typ](figures/elem-format.typ) | 同名 | 数据流、精度与元素格式对比 |
| [cluster-split-cycles.typ](figures/cluster-split-cycles.typ) · [cluster-split-traffic.typ](figures/cluster-split-traffic.typ) · [cluster-scaling.typ](figures/cluster-scaling.typ) | 同名 | 集群切分的周期、流量与缩放曲线 |
| [interleave-bits.typ](figures/interleave-bits.typ) · [dram-channels.typ](figures/dram-channels.typ) | 同名 | 交错粒度与通道数的扫描曲线 |
| [layout-compare.typ](figures/layout-compare.typ) | `layout-compare` | 三种地址生成器的 bank 冲突与总周期 |
| [sram-phase.typ](figures/sram-phase.typ) | `sram-phase` | 一拍落 bank 的四种情形：组内 / 同相位 / 错相位 / 数量 |
| [channels-ctrls.typ](figures/channels-ctrls.typ) | `channels-ctrls` | 16 通道配 1 个控制器 vs 16 个控制器各带一条 |
| [skew-rect.typ](figures/skew-rect.typ) | `skew-rect` | 矩形阵列上的波前剖面（6×4） |
| [utilization-shape.typ](figures/utilization-shape.typ) | `utilization-shape` | 等面积下阵列形状 × GEMM 形状的利用率曲线 |
| [shape-flex.typ](figures/shape-flex.typ) | `shape-flex` | 七种 GEMM 形状下三族的 compute utilization（族内几何调优后） |
| [design-ledger.typ](figures/design-ledger.typ) | `design-ledger` | 一次求值的五层账本（分层色带） |
| [family-bands.typ](figures/family-bands.typ) | `family-bands` | 三族并列（族色带 + 三列卡片） |

## drawsvg：版图与落位

坐标全部手写，浅色/深色共用一份坐标，靠 `--dark` 切换主题。

```bash
PYTHONPATH=<skill>/scripts python3.10 docs/figures/<name>.py docs/assets/<name>.svg
PYTHONPATH=<skill>/scripts python3.10 docs/figures/<name>.py docs/assets/<name>-dark.svg --dark
```

`<skill>` 指 `drawsvg-figures` 技能的 `scripts/` 目录（提供 `drawsvg_layout` 与
`drawsvg_grid` 两个模块）；模块只负责文字量宽、总线折线与双主题，坐标不参与。

| 图源 | 产物 | 内容 |
|------|------|------|
| [chip-floorplan.py](figures/chip-floorplan.py) | `chip-floorplan` | 一颗芯片的版图与旋钮落位 |
| [sram-bank-layout.py](figures/sram-bank-layout.py) | `sram-bank-layout` | 三种宽度的访问落 bank 与冲突 |
| [onchip-path.py](figures/onchip-path.py) | `onchip-path` | 片上片外的六级并行单元 |
| [cluster-split-layout.py](figures/cluster-split-layout.py) | `cluster-split-layout` | 共享带宽与三种切分轴 |
| [wave-bank-map.py](figures/wave-bank-map.py) | `wave-bank-map` | 对角波前落 bank |
| [dataflows-arrays.py](figures/dataflows-arrays.py) | `df-*`（10 张，各出浅/深两版） | 七种数据流的阵列、fold 划分、demand 矩阵与广播展开 |

`dataflows-arrays.py` 是这张表里的例外：一个脚本出全部 10 张，参数给输出目录而不是
单个文件名，跑完浅色与深色两套一起落盘。

```bash
PYTHONPATH=<skill>/scripts python3.10 docs/figures/dataflows-arrays.py docs/assets
```

## 构建

本机与 GitHub Actions 都只跑一条命令，钩子会顺带把关：

```bash
mkdocs build            # 或 mkdocs gh-deploy --force
```

站点需要 `d2` CLI（Actions 里装的是 v0.12.0）与 `typst` 0.15.x；d2 图在构建时被渲染成
内联 SVG，Typst 与 drawsvg 的产物是预先提交的 `assets/*.svg`，所以没装 Typst 也能发布，
只是不能重新出图。
