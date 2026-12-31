# 命令行：示例、批量与输出

> 本页是跑起来的几条路：示例、批量 GEMV、多层 topology、`.cfg` 兼容与 JSON 字段。
> 每个旋钮的含义见[命令行](cli.md)，参数与约束见[通用约束](implementations.md)。
## 示例

```bash
# 基础 GEMM
tensorcore gemm --m 1024 --n 1024 --k 1024

# LLM decode（ws-os）
tensorcore gemm --preset llm-decode --m 1 --n 4096 --k 4096

# MTP decode：token 数默认为 4，可用 --m 覆盖
tensorcore gemm --preset llm-mtp-decode --n 4096 --k 4096
tensorcore gemm --preset llm-mtp-decode --m 8 --n 4096 --k 4096

# 覆盖模板参数：32x8 阵列、512KiB、混合数据流
tensorcore gemm --preset scale-ws \
    --height 32 --width 8 --sram-kb 512 --dataflow ws-os \
    --m 512 --n 512 --k 512

# 混合精度：fp16 激活 × int4 权重 → f32 累加器（量化 LLM decode）
tensorcore gemm --preset llm-decode --datapath fp16xint4 \
    --m 1 --n 4096 --k 4096

# 完全自定义数据通路：bf16 激活、int4 权重、fp32 累加器
tensorcore gemm --datapath bf16:int4:fp32 --m 128 --n 128 --k 128

# 卷积：56x56x64，3x3 卷积核，64 个输出通道
tensorcore conv --h 56 --w 56 --c 64 --k 64 --r 3 --s 3

# 使用 .cfg 配置（INI）
tensorcore gemm --scale-config configs/scale_example.cfg --m 1 --n 1024 --k 1024

# JSON 结果（便于脚本处理）
tensorcore gemm --preset llm-decode --m 1 --n 1024 --k 1024 --json
```

## 批量 GEMV `--batch` / `--weights`

`--batch B` 把同一个 GEMM 形状连跑 `B` 次，`--weights` 决定这 `B` 次之间权重怎么来：

| 参数 | 默认值 | 说明 |
|------|--------|------|
| `--batch` | `1` | 批次数量 |
| `--weights` | `shared` | `shared`：`B` 批共用一份权重（token 批 / MTP）；`per-batch`：每批一份（grouped GEMM，例如 MoE 的多个专家） |

```bash
# 4 个 token 过同一份权重
tensorcore gemm --preset llm-decode --m 1 --n 4096 --k 4096 --batch 4

# 4 组各自的权重
tensorcore gemm --preset llm-decode --m 1 --n 4096 --k 4096 --batch 4 --weights per-batch
```

`--batch B` 与 `--m B` 不是一回事：`--m B` 是一次 GEMM 的 `B` 行输出，权重 tile 在
同一次 GEMM 里天然被复用；`--batch B` 是 `B` 次独立 GEMM、周期逐次累加，权重能不能
复用取决于它上一批结束后**是否还留在片上**。

引擎在批次之间不重建：片上缓冲、钉在阵列里的行、DRAM 后端及其累计周期全部延续，
只有单次 GEMM 的记账（输出集合、流量计数、bank 峰值）重置。于是：

- `shared` 的收益取决于权重装不装得下：装得下时第 2 批起几乎不读 DRAM
  （1024×1024 fp32 权重 + 足够大的缓冲下，每批周期会从 176 k 掉到 36 k）；装不下时
  每批都要重新流一遍，结果与 `per-batch` 相同。
- `per-batch` 每批都会清掉阵列里钉住的行，每批都是冷启动。
- MX 与外积是解析 tile 循环、没有跨批缓存，`shared` 在它们身上不省流量，报告会注明。

报告逐批给出 cycles / compute / stall / GOPS / DRAM 字节，再给合计与每批周期的最小、
最大值；`--json` 另外输出 `batches`、`share_weights`、`per_batch[]` 与 `totals`。

## topology：多层工作负载

`topology` 子命令读取一份 CSV，每行一层 GEMM，共享同一套架构参数：

```csv
layer,m,n,k
fc1,512,512,512
fc2,512,512,512
projection,1,1024,1024
```

- 表头可省略；空行与 `#` 注释被忽略；
- 维度列必须是正整数，可选第 5 列 `N:M` 稀疏度（当前仅解析，不改变计算量）。

```bash
tensorcore topology --preset llm-decode --file configs/topology_example.csv
```

输出每层的周期/时间/GOPS，以及总周期、总 MAC、DRAM 流量与整体利用率。

```d2
rows: topology.csv {
  grid-rows: 1
  grid-columns: 3
  grid-gap: 18

  fc1: "fc1\n512×512×512"
  fc2: "fc2\n512×512×512"
  proj: "projection\n1×1024×1024"
}
```

经过 `topology` 子命令后，每层使用同一份架构参数独立仿真，再把计数相加：

```d2
direction: down

topo: 拓扑层 {
  l1: fc1
  l2: fc2
  l3: projection
}

runs: 逐层仿真 {
  r1: 仿真 1
  r2: 仿真 2
  r3: 仿真 3
}

agg: 汇总 {
  style.fill: transparent
  style.stroke: "#0d9488"
  t: 总周期 / 总 MAC / 总流量
}

topo.l1 -> runs.r1
topo.l2 -> runs.r2
topo.l3 -> runs.r3
runs.r1 -> agg
runs.r2 -> agg
runs.r3 -> agg
```

## .cfg 配置兼容

`--scale-config` 直接读取 `.cfg`，识别以下键（其余键忽略）：

| 段 | 键 | 作用 |
|----|----|------|
| `[general]` | `run_name` | 运行名（仅展示） |
| `[architecture_presets]` | `ArrayHeight` / `ArrayWidth` | 阵列尺寸 |
| `[architecture_presets]` | `ifmapsramszkB` / `filtersramszkB` | 求和后作为单一 SRAM 容量 |
| `[architecture_presets]` | `Dataflow` | `ws` / `os` / `is` / `ws-os` |
| `[architecture_presets]` | `Bandwidth` | `InterfaceBandwidth = USER` 时的带宽 |
| `[run_presets]` | `UseRamulatorTrace` | 本工具始终使用 Ramulator，仅记录 |

`--scale-config` 与 `--preset` 互斥；显式参数仍然优先。

## JSON 字段

```
m, n, k                 问题规模
array_height/width      阵列尺寸
dataflow                数据流
folds                   fold 数（阵列尺寸的输出块）
macs, ops               MAC / 运算数
compute_cycles          计算周期（demand 矩阵行数 − 1，SCALE-Sim 口径）
stall_cycles            访存停顿周期
sram_cycles             bank 冲突多出来的周期
layout_conversion_bytes 通道化布局的一次性搬运字节数
layout_conversion_cycles 搬运周期（计入总量）
total_cycles            compute + stall + sram + layout 转换
total_time_ns           总时间（由 tCK 换算）
clusters, split         集群数与切分轴
sram_banks, sram_bank_width_b, layout  并行结构参数快照
dram_read_bytes/requests
dram_write_bytes/requests
dram_channels           通道数（= controllers 列表长度）
dram_interleave_bits    交错粒度
dram_channel_read_bytes 每通道读字节（按地址位反推，可验证布局是否喂均匀）
dram_channel_write_bytes 每通道写字节
sram_ifmap_reads        ifmap SRAM 读次数
sram_filter_reads       filter SRAM 读次数
sram_ofmap_writes       ofmap SRAM 写次数
sram_hits, sram_misses  SRAM 行命中 / 缺失
sram_conflicted_rows    发生 bank 冲突的拍数
sram_peak_bank_load     单拍内最忙 bank 的请求数
mapping_efficiency      映射效率（逐 fold 平均）
compute_utilization     计算利用率（逐 fold 平均）
overall_utilization     整体利用率 MACs/(总周期·PE 数)
bandwidth_utilization   带宽利用率
achieved_gops           等效吞吐（GOPS）
```

