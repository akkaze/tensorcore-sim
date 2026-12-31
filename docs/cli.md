# 命令行

> 本页是命令行的入口：命令表与通用参数。片上并行与归约见
> [片上并行与归约](cli-parallel.md)，family 与数据通路见[实现与数据通路](cli-family.md)，
> 可直接复制的例子见[示例](cli-workflows.md)。每个旋钮在模型里改变什么，见
> [三种架构总览](implementations.md)下的三族页与[片上](onchip-parallelism.md)/
> [片外](memory-parallelism.md)两页。

```
tensorcore <COMMAND>
```

| 命令      | 说明                                  |
|-----------|---------------------------------------|
| `gemm`    | 仿真一个 GEMM `C[M,N] += A[M,K]·B[K,N]` |
| `conv`    | 仿真卷积，经 im2col 转为 GEMM          |
| `presets` | 列出内置架构模板                       |

> 示例见[示例](cli-workflows.md)，批量、topology 与 JSON 输出见
> [批量、topology 与输出](cli-batch.md)。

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

# 8 个逻辑 bank、16 B 字宽，通道化布局 τ=8，4 集群按 N 切
tensorcore gemm --m 128 --n 2048 --k 2048 --height 32 --width 32 \
    --dram-channels 8 \
    --sram-banks 8 --sram-bank-width 16 --layout channel:8 \
    --clusters 4 --split n

# 外积：行/列缓冲各 4 个 bank，向量打包存放，32x32 int8
tensorcore gemm --impl outer --height 32 --width 32 \
    --m 128 --n 128 --k 128 --datapath int8 --sram-banks 4 --buffer-layout packed
```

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
