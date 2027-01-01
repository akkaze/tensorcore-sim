# 应用场景与通用约束

> 本页是三种架构这一组的收尾：五个问题落到 preset 上的那张表，以及三族各自剩下的约束。
> 依据的实测见[横向对比](implementations-cross.md)、[启动代价](implementations-startup.md)、
> [换形状](implementations-shapes.md)；三族各自怎么算见[脉动阵列](systolic.md)、
> [MX tensor core](mxcore.md)、[广播外积](outer.md)。

## 应用场景：五个问题落到 preset 上

把这五个问题对常见负载问一遍，起点就是下面这张表。第三列都能直接跑（`tensorcore presets`
里列得出），第四列的理由来自本页上面的实测。

| 负载 | 形状特征 | 起点 | 依据 |
|------|----------|------|------|
| prefill / 训练前向 | $M$ 大、$K$ 大，同一块权重被很多行复用 | `llm-prefill`（`ws` $32\times32$） | 权重在 $m$ 循环里驻留；缓冲装得下两个算子时 `ws-is` 把 stall 压到 compute 的 11% |
| 单 token decode | $M=1$、$N$ 与 $K$ 大 | `llm-decode`（`as-os` $32\times16$） | 没有行可以摊薄权重，只能靠激活与部分和驻留；阵列再宽也填不满 |
| 多 token / MTP decode | $M$ 小但大于 1 | `llm-mtp-decode`（`as-os` $32\times32$，4 token） | 用几个 token 换回一点行复用，同一步里摊薄权重读取 |
| 卷积 / 小 $K$ 多层连发 | $K$ 小、层多、换 tile 频繁 | `outer-32x32` | 没有填充与排空，$K$ 从 1 起 compute 利用率就是 100% |
| 低精度批量推理 | 精度可压，字节是瓶颈 | `mxcore-32x32`、`mxcore-8x128` + `--mx-format fp4` | 元素字节减半再减半，互连与 DRAM 一起省；吞吐靠加宽与 fp4 换回来 |
| 权重常驻的长序列 | 权重装得进片上缓冲 | `dual-stationary`（`ws-is` $16\times16$） | 激活与 filter 都驻留，流量只随唯一数据增长 |
| 行复用的卷积 | filter 在行内被反复用 | `eyeriss-rs`（`rs` $12\times14$） | Eyeriss 式行驻留：filter 驻留、行内复用，池化前不落下 DRAM |

三族在真实硬件里的位置也大致是这样：

- **脉动**：公开资料里的 TPU MXU、昇腾与寒武纪的矩阵单元都是这一类——大 tile、单位面积
  峰值算力最高。它吃的是「同一块权重被很多行复用」的负载，prefill 的 $M$ 就是 token 数。
  反过来，一次只生成一个 token 时没有行可复用：$1\times2048\times2048$ 上最快的 `os`
  骨架也只有 12.2 GOPS，峰值的 2%。
- **MX**：对应 OCP MX 那一路——每 32 个元素共享一个 `E8M0` 指数、元素取 fp8 / fp6 / fp4，
  Blackwell 一代的 FP4 / FP6 与各家 NPU 的低精度路径都属这类。它换的不是「更快的 GEMM」
  而是字节：等面积下它没有 fp16 模式，$32\times8$ fp8 在方阵上 149 GOPS，不到脉动三分
  之一；要追回吞吐得靠加宽到 $32\times32$ 再叠 fp4（918 GOPS），那是拿 4～8 倍面积换的。
- **外积**：GPU tensor core 每拍做的也是一次小规模秩 1 更新。这一族的强项不在峰值，而在
  没有填充排空——$K$ 从 1 到 256 compute 利用率恒为 100%，逐层连发的卷积与 decode 里
  「换 tile 的钱」是零。代价是复用全由缓冲容量买：512 KiB 时 $1024^3$ 只读 22 MB、stall
  归零、615 GOPS；`--sram-kb` 降到 128 KiB 以下就退回每 tile 重读 A、B（256 MB），
  stall 反超 compute 4.4 倍、只剩 113 GOPS。它的上线条件因此很直白——带宽要么够宽，
  要么缓冲够大。

```bash
tensorcore gemm --preset llm-prefill   --m 256 --n 256 --k 256
tensorcore gemm --preset llm-decode    --m 1   --n 512 --k 512
tensorcore gemm --preset mxcore-32x32  --m 256 --n 256 --k 256 --mx-format fp4
tensorcore gemm --preset outer-32x32   --m 256 --n 256 --k 16
```

这四行只是起点，不是结论：场景决定你该先看哪一列——prefill 看 `compute utilization`，
decode 看 `stall cycles` 与 `channel read spread`，MX 看字节与利用率，外积看换 tile 的
密度。三族的周期公式不能互套（[横向对比](implementations-cross.md)已经把条件固定成等面积），形状一换就要重跑。

## 通用约束

脉动的约束在[数据流与架构模板](dataflows.md)，MX 的约束（vector-size 与 block
的整除关系等）在 [MX tensor core](mxcore.md) 页末；外积只要求两个维度非零。
