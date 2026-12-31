# 命令行：实现与数据通路

> 选 family、按族覆盖几何参数，以及激活 / 权重 / 累加器三段独立的元素类型。
> 通用参数见[命令行](cli.md)，位宽怎么进模型见[数据通路与混合精度](datapath.md)。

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
