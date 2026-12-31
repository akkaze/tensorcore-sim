# 命令行：示例

> 一份可以直接复制的命令清单，从基础 GEMM 到卷积、混合精度与 JSON 输出。批量、多层
> topology 与 `.cfg` 见[批量、topology 与输出](cli-batch.md)，旋钮含义见[命令行](cli.md)。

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
