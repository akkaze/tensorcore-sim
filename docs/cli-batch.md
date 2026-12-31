# 命令行：批量、topology 与输出

> 连跑多批、多层工作负载，以及 `.cfg` 与 JSON 两种输入输出形式。单条命令的例子见
> [示例](cli-workflows.md)，旋钮含义见[命令行](cli.md)。

## 批量 GEMV `--batch` / `--weights`

`--batch B` 把同一个 GEMM 形状连跑 `B` 次，`--weights` 决定这 `B` 次之间权重怎么来：

| 参数 | 默认值 | 说明 |
|------|--------|------|
| `--batch` | `1` | 批次数量 |
| `--weights` | `shared` | `shared`：`B` 批共用一份权重（token 批 / MTP）；`per-batch`：每批一份（grouped GEMM，例如 MoE 的多个专家） |

```bash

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
