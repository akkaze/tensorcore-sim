# 命令行

> 本页是所有命令与旋钮。每个旋钮在模型里改变什么，见[三种架构总览](implementations.md)
> 下的[脉动阵列](systolic.md)/[MX](mxcore.md)/[外积](outer.md)三页，以及
> [片上](onchip-parallelism.md)/[片外](memory-parallelism.md)两页。

```
tensorcore <COMMAND>
```

| 命令      | 说明                                  |
|-----------|---------------------------------------|
| `gemm`    | 仿真一个 GEMM `C[M,N] += A[M,K]·B[K,N]` |
| `conv`    | 仿真卷积，经 im2col 转为 GEMM          |
| `presets` | 列出内置架构模板                       |

> 示例、批量 GEMV、topology 与 JSON 输出见[命令行：示例、批量与输出](cli-workflows.md)。

## 通用参数

| 参数              | 默认值                    | 说明                               |
|-------------------|---------------------------|------------------------------------|
| `--preset`        | 无                        | 架构模板名（见 `presets`）          |
| `--scale-config`  | 无                        | `.cfg`（INI），作为配置基线        |
| `--dram`          | `configs/ddr4_2400.yaml`  | Ramulator YAML 配置                |
| `--dram-channels` | `0`（沿用 YAML）           | DRAM 通道数：复制 YAML 的 `controllers` 列表，须为 2 的幂 |
| `--dram-interleave-bits` | 无（沿用 YAML）    | 覆盖 `channel_mapper.interleave_bits`（每 $2^k$ 条 cache line 换通道） |
| `--height`        | 模板值 / 16               | 脉动阵列行数 / 外积 tile 行数（outer 默认 32） |
| `--width`         | 模板值 / 16               | 脉动阵列列数 / 外积 tile 列数（outer 默认 32） |
| `--dataflow`      | 模板值 / `ws`             | `ws`\|`os`\|`is`\|`ws-os`\|`as-os`\|`rs`\|`ws-is` |
| `--sram-kb`       | 模板值 / 256              | 片上缓冲（KiB）                     |
| `--datapath`      | 模板值 / `fp32`           | PE 数据通路（激活×权重→累加器）     |
| `--bytes-per-cycle` | 模板值 / 64             | 总线带宽（B/DRAM 周期）             |
| `--no-double-buffer` | 关闭                   | 关闭预取与计算重叠                  |
| `--stream-writeback` | 关闭                    | 输出 cache line 算完最后一次更新即写回 DRAM，与计算重叠 |
| `--json`          | 关闭                      | 以 JSON 输出统计                    |

显式参数**覆盖**模板中的对应字段，其余字段沿用模板。

## 片上并行 `--sram-banks` / `--layout` / `--clusters` / `--split`

默认是「容量 + 单阵列」模型（与已发布的数据一致）；下面四个旋钮把模型扩展成
逻辑多通道 SRAM、通道化张量布局与多计算集群，含义见
[片上并行与张量布局](onchip-parallelism.md)。

| 参数 | 默认值 | 说明 |
|------|--------|------|
| `--sram-banks` | `0`（关闭） | SRAM 逻辑通道（bank）数 $N_b$；`0` 表示只按容量建模。外积的行缓冲与列缓冲各有 $N_b$ 个 bank |
| `--sram-bank-width` | `16` | 每个 bank 的字宽 $W_b$（字节），建议取 $\tau\cdot b$ |
| `--sram-ports` | `1` | 每个 bank 每拍能服务的字数 $P_p$ |
| `--sram-phase` | `0` | 相邻操作数基址相差多少 bank 字：`0` 三者同基址（历史口径），非 0 时按 ifmap / filter / ofmap 依次后移；只对脉动阵列的三算子共享池有效 |
| `--layout` | `contiguous` | `contiguous`（连续串行）；`channel[:tau]`（通道分块，对应 PE 列组向量）；`token[:tau]`（token 分块，对应 PE 行组向量）；`skewed[:tau]`（通道分块并对 token 做相位旋转，对应对角波前）。裸写分块名时逐操作数自动 $\tau=W_b/b$，`:<tau>` 固定宽度 |
| `--buffer-layout` | `packed` | 外积两块缓冲的存放顺序：`packed` 让一拍读的激活列、权重行连续存放；`tensor` 保持块的行主序（激活列按 $K$ 跨步取字） |
| `--clusters` | `1` | 计算集群数 $P$，共享同一条片外带宽 |
| `--split` | `n` | 集群切分轴：`m`（权重按集群复制）/ `n`（激活复制）/ `k`（partial 归约） |

```bash
# 8 个逻辑 bank、16 B 字宽，通道化布局 τ=8，4 集群按 N 切
tensorcore gemm --m 128 --n 2048 --k 2048 --height 32 --width 32 \
    --dram-channels 8 \
    --sram-banks 8 --sram-bank-width 16 --layout channel:8 \
    --clusters 4 --split n

# 外积：行/列缓冲各 4 个 bank，向量打包存放，32x32 int8
tensorcore gemm --impl outer --height 32 --width 32 \
    --m 128 --n 128 --k 128 --datapath int8 --sram-banks 4 --buffer-layout packed
```

## 归约 `--reduction` / `--adder-trees` / `--adder-fanin`

`--split k` 之后每个集群手里都有一份同形状的 partial $C$，必须有人把它们加
起来。加法树只放在 partial 相遇的那个边界上，**不是每个集群各有一棵**：集群只
是把 partial 流进这个共享的合并单元，因此树的数量与集群数无关。

| 参数 | 默认值 | 说明 |
|------|--------|------|
| `--reduction` | `dram` | `dram`（每份 partial 写回再读一次）或 `tree`（片上归约） |
| `--adder-trees` | `1` | 边界上的加法树数量 $T_{trees}$ |
| `--adder-fanin` | `2` | 每棵树的输入端口数 $f$；也可写成 `tree:4x8` |

代价按级累加：第 $k$ 级要合并 $c_k$ 份 partial（$c_0=P$，
$c_{k+1}=\lceil c_k/f\rceil$），每级需要 $\lfloor c_k/f\rfloor$ 次树操作，
所以归约周期是

$t_{reduce}=\sum_k \left\lceil \frac{M N \lfloor c_k/f \rfloor}{T_{trees}} \right\rceil$

$P=8$ 的一棵两输入树是三级（4+2+1 次操作）；换成 4 输入树只要两级（2+1 次），
宽 fan-in 省操作但加宽端口。片上树只有在 $P+1$ 份 partial 同时放得下时才可用，
放不下会自动回退到 DRAM，并在报告的 `reduction note` 里说明原因。

## 实现选择 `--impl` 与 family 参数

`--impl` 选**大实现**，其余参数按 family 生效（用错 family 会直接报错，见
[三种架构总览](implementations.md)）。

| 参数 | 默认值 | 说明 |
|------|--------|------|
| `--impl` | `systolic` | `systolic`（脉动阵列）、`mxcore`（微缩放核）或 `outer`（广播式外积） |
| `--vector-size` | `32` | MX 点积深度，等于一个 MX block |
| `--npe` | `32` | MX 并行点积单元数，等于输出 tile 列宽 |
| `--reuse` | `64` | MX A 行复用因子，等于输出缓冲槽位数 |
| `--pipe-regs` | MX `4` / outer `0` | MX 弹性流水线输入级数，或外积固定 MAC 结果延迟；outer 的 0 表示同拍结果 |
| `--mx-format` | — | MX 元素格式：`fp8`(E5M2) / `fp8alt`(E4M3) / `fp6`(E3M2) / `fp6alt`(E2M3) / `fp4`(E2M1)。这是**格式**参数，三族通用 |
| `--block-size` | `32` | 共享一个 `E8M0` 缩放因子的元素个数。格式参数，三族通用 |
| `--tcdm-bits` | `512` | TCDM 总线宽度（仅 mxcore） |
| `--no-quantize` | 关 | 结果保留累加器格式，而不是按操作数格式写回。格式参数，三族通用 |

`--mx-format` / `--block-size` / `--no-quantize` 描述的是**元素格式**，不是架构，
因此对三族都生效：脉动阵列和广播外积一样可以流式读取 fp4 操作数、按 block 计缩放
字节。只有几何类参数才绑定 family——`--vector-size` 等属于 mxcore、`--dataflow` 等
属于 systolic。

```bash
# MXCore 32x32，FP4 操作数，128 立方 GEMM
tensorcore gemm --impl mxcore --m 128 --n 128 --k 128 --mx-format fp4

# 模板同样覆盖另一族
tensorcore gemm --preset mxcore-16x64 --m 256 --n 256 --k 256

# 广播外积：默认 32x32，可覆盖为 16x64 并指定 7 拍固定结果延迟
tensorcore gemm --preset outer-32x32 --height 16 --width 64 --pipe-regs 7 \
    --m 128 --n 128 --k 128

# 格式与架构正交：脉动阵列、广播外积同样跑 MX 格式
tensorcore gemm --m 128 --n 128 --k 128 --datapath fp4-e2m1
tensorcore gemm --impl outer --m 128 --n 128 --k 128 --mx-format fp4
```

外积的发射公式与广播扇出见[广播外积](outer.md)，三族周期公式的差异见
[三种架构总览](implementations.md)。

## 数据通路 `--datapath`

激活、权重、累加器三者的元素类型**相互独立**，因此可以表达混合精度。命名变体覆盖
常见场景，`a:w:c` 形式可完全自定义：

| 写法 | 激活 | 权重 | 累加器 | 典型用途 |
|------|------|------|--------|----------|
| `fp32` | fp32 | fp32 | fp32 | 基准 |
| `fp16` | fp16 | fp16 | fp32 | 通用训练/推理 |
| `int8` | int8 | int8 | int32 | 全整数量化 |
| `fp16xint4` | fp16 | int4 | fp32 | **量化 LLM decode**（权重 4bit） |
| `int8xint4` | int8 | int4 | int32 | W4A8 量化 |
| `fp4-e2m1` | fp4 | fp4 | fp32 | MX W4A4（等价于 `fp4-e2m1:fp4-e2m1:fp32`） |
| `bf16:int4:fp32` | bf16 | int4 | fp32 | 自定义（`a:w:c` 三部分独立） |

元素类型关键字：`fp32`、`fp16`、`bf16`、`int32`、`int8`、`int4`（可缩写为
`f32`/`f16`/`i32`/`i8`/`i4`），以及 MX 格式 `fp8`(`fp8-e5m2`)、`fp8alt`
(`fp8-e4m3`)、`fp6`(`fp6-e3m2`)、`fp6alt`(`fp6-e2m3`)、`fp4`(`fp4-e2m1`)。自定义
格式支持 `x`、`-`、`:` 三种分隔符，例如 `fp16xint4xfp32`、`fp16-int4-fp32`、
`fp16:int4:fp32` 等价；MX 名字本身带 `-`，因此三段式请用 `:`，如
`fp4-e2m1:fp8-e5m2:fp32`。

时序模型按**位**计算 cache line 占用：int4 权重每元素仅 4 bit，一条 64 B line
可装 128 个权重元素，显著降低 DRAM 流量。MX 格式另加每 block（默认 32 个元素）
一个 `E8M0` 缩放字节；FP4 两元素挤一字节，FP6 不整除字节通道、按每元素 1 字节
占位。输出默认为累加器宽度，操作数是 MX 格式时按操作数格式量化写回
（`--no-quantize` 可关掉）。

`gemm` 的 `--m` 就是 decode 的 token 数：模板可以带一个默认 token 数
（`llm-mtp-decode` 为 4），此时 `--m` 可省略，显式给出则以 `--m` 为准。

> 每个参数的含义见[命令行](cli.md)。
