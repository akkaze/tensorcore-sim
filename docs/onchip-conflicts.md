# 冲突的三种来源

> 本页把 bank 冲突拆成三类：组内、跨操作数、数量不匹配，并给出各自的对策边界。
> 通道化张量格式本身见[通道化张量格式](onchip-layout-formats.md)，
> bank 与相位的账见[片上 SRAM：bank 与相位](onchip-banks.md)。

## 4.4 冲突有三种来源：组内、跨操作数与数量

「布局安排得当就不会冲突」只在一条通道上讲得通。把冲突周期拆开看，一拍撞在哪个 bank 上
有三个来源，各对应一个旋钮：

| 来源 | 长什么样 | 靠什么解 |
|---|---|---|
| 组内 | 同一个操作数一拍里的 $g$ 个字挤在同一 bank，$\gamma=g$ | 布局：让组步长与 $N_b$ 互质（`skewed` / 改 $\tau$） |
| 跨操作数 | ifmap、filter、ofmap 的窗口从同一个 bank 字起步，互相抢 | 基址相位差 `--sram-phase` |
| 数量 | 一拍不同字的总数超过 $N_bP_p$ | 加 bank 或加端口，排法再好在抽屉原理前也没用 |

`--sram-phase` 就是给第二条用的：它把第 $k$ 个操作数的基址整体后移 $k$ 个相位（单位是
bank 字），只挪 bank 打分地址，不动容量、命中率和 DRAM 流量。默认 `0`，与前几版数字一致。

四个面板各是上面一类：组内 4 个字挤一个 bank、跨操作数同相位叠成 2、错相位后各 1、
数量不够时怎么排都得 2 拍。

<figure class="fig">
  <img class="fig-light" src="../assets/sram-phase.svg" alt="四个面板各画一拍 8 个 bank 的落位：组内 4 个 ifmap 字全在 b0（γ=4）；跨操作数同相位时 ifmap 与 filter 各 4 字叠在 b0..b3（γ=2）；开 --sram-phase 4 后 filter 移到 b4..b7，各 1 字（γ=1）；数量面板 16 个字挂 8 个 bank，每列 2 字（γ=2）">
  <img class="fig-dark" src="../assets/sram-phase-dark.svg" alt="四个面板各画一拍 8 个 bank 的落位：组内 4 个 ifmap 字全在 b0（γ=4）；跨操作数同相位时 ifmap 与 filter 各 4 字叠在 b0..b3（γ=2）；开 --sram-phase 4 后 filter 移到 b4..b7，各 1 字（γ=1）；数量面板 16 个字挂 8 个 bank，每列 2 字（γ=2）">
</figure>

- 每格是一次 bank 字访问，一列是一个 bank；同一列叠了几格，这一拍就要几拍才读完，右上角的
  $\gamma$ 是最忙那一列的格数。
- 前两块是同一个「布局已经没问题」的前提：每个操作数内部都只占连续 4 个字，撞的是别的东西。
- 第三块只把 filter 整体右移 4 个字，就把 $\gamma$ 从 2 压到 1——这是 `--sram-phase` 能做的
  全部；第四块相位怎么挪都没用，因为总量超过了 bank 数。

同一配置（$M=128$、$N=K=512$、$32\times32$、fp16、8 通道、`channel` 布局、32 bank×16 B）
只改相位，三种数据流的冲突周期：

| 打分中的操作数 | `phase=0` | `phase=4` | `phase=8` |
|---|---|---|---|
| `ws`：ifmap + filter + ofmap | 40 960 | 40 960 | 40 960 |
| `os`：ifmap + filter | 34 752 | 34 496 | 34 240 |
| `ws-is`：filter | 0 | 0 | 0 |

- **`ws` 全平**：`channel` 布局的组步长是 $M$ 个字，$128 \bmod 32 = 0$，于是每个操作数自己
  就把 4 个字堆在同一个 bank 上（峰值 4/bank）。把 filter 挪到下一个 bank 只是换个地方堆，
  $\gamma$ 还是 4，相位帮不上忙——这是组内碰撞。
- **`os` 每档 −256**：这里撞的是跨操作数——ifmap 与 filter 的 4 字窗口同基址，挪开一个就
  少一轮排队。量级小，是因为剩下的冲突仍在组内。
- **`ws-is` 全 0**：两个操作数被钉在阵列里不参与打分，只剩 filter 的 4 个字分落 4 个 bank，
  没有对手可撞，相位也就无从发挥。
- 所以归零要三件事同时成立：组步长与 $N_b$ 互质、窗口不同相位、每拍字数不超过 $N_bP_p$。
  缺哪一条，就留下与它对应的那一份冲突——上表的三行正好各缺一条不同的。

复现命令（把 `--sram-phase` 换成 0 / 4 / 8，`--dataflow` 换成 `ws` / `os` / `ws-is`）：

```bash
tensorcore gemm --m 128 --n 512 --k 512 --height 32 --width 32 --datapath fp16 \
  --dataflow os --dram-channels 8 --sram-banks 32 --sram-bank-width 16 \
  --sram-phase 4 --layout channel
```


