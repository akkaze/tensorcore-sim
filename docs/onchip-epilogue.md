# 算子图与建模局限

> 把布局转换压到算子边界，以及这一页不建模的部分。前面的旋钮见
> [片上并行：旋钮、布局与集群](onchip-parallelism.md)。

## 算子图：把转换压到边界

给每个算子一个「输入/输出布局」属性，边上的重排代价就是一次转置 pass 的花费：

$$
Q_{conv} = 2x,
\qquad
T_{conv} = \frac{2x}{B_{sram}}\,\gamma_{conv},
$$

$x$ 是被重排的张量字节数，因子 2 是「读出 + 写回」，$\gamma_{conv}$ 是[SRAM bank](onchip-banks.md)里的冲突系数
（转置的典型情况：读行无冲突、写列步长 $m=C_{\ell}b/W_b$，$\gamma_{conv}=N_b/\gcd(m,N_b)$，
$C_{\ell}$ 是每行元素数）。

```d2
direction: down

raw: 布局不兼容：每个算子边界都要转一遍 {
  direction: right
  style.fill: transparent
  style.stroke: "#f472b6"

  q: "QKV 投影\n[A]→[B]" { width: 132 }
  s: "Attention\nscore" { width: 132 }
  p: "PV\n[A]→[B]" { width: 132 }
  o: "输出投影" { width: 132 }

  q -> s: "转置 2x" {
    style.stroke: "#f472b6"
    style.font-color: "#f472b6"
  }
  s -> p: "转置 2x" {
    style.stroke: "#f472b6"
    style.font-color: "#f472b6"
  }
  p -> o: "转置 2x" {
    style.stroke: "#f472b6"
    style.font-color: "#f472b6"
  }
}

uni: 布局兼容：转换压在图的两端 {
  direction: right
  style.fill: transparent
  style.stroke: "#0d9488"

  enter: "" {
    shape: circle
    width: 10
    height: 10
    style.fill: "#0d9488"
    style.stroke: "#0d9488"
  }
  q: "QKV 投影" { width: 132 }
  s: "Attention" { width: 132 }
  p: "PV" { width: 132 }
  o: "输出投影" { width: 132 }
  exit: "" {
    shape: circle
    width: 10
    height: 10
    style.fill: "#0d9488"
    style.stroke: "#0d9488"
  }

  enter -> q: "入口转置 2x"
  q -> s
  s -> p
  p -> o
  o -> exit: "出口转置 2x"
}

raw -> uni: "中间三次转置压成两端各一次"
```

图优化的形式化很简单：设算子 $v$ 的布局为 $l_v$、边 $e=(u,v)$ 的转换代价
$T_{conv}(l_u,l_v)$，则

$$
\min_{\{l_v\}} \sum_{v} T_{op}(v, l_v) + \sum_{e} T_{conv}(l_u, l_v)
$$

让所有算子使用同一格式相当于加一条硬约束 $l_v=L^\*$；只有当这套格式确实适合所有脉动实现时，
第二项才会整体消掉，只剩入口和出口两个转换点。一般情况下应保留不同 $l_v$ 的选择，由目标函数在
阵列效率 $T_{op}$ 与转换代价 $T_{conv}$ 之间权衡。对一层 MHA（$\ell$ 个 token、$d$ 维、$b$ 字节），
如果 QKV、Attention、PV 和输出投影的布局都兼容，省下的是

$$
3 \times 2x = 6\,\ell\,d\,b \ \text{字节}.
$$

按 $\ell=2048$、$d=2048$、$b=2$ B 算，$x=\ell d b=8.4$ MB，一层就要来回搬 50 MB——比这一层的
权重总量（$4d^2b\approx33.5$ MB）还多。真正值钱的是**兼容链路中的布局复用**，而不是全图统一本身。

**布局兼容性**不要求全图统一：转换不占一个独立步骤，它压在两个算子之间的边界上，每条边上
的代价按本节公式计费。优化目标是阵列效率与**转换次数**的加权和——当一条算子链路布局兼容时，
中间的边全部消掉，只剩入口和出口两次转换。

## 局限

- 已经**可实测**的是：片上 bank/端口冲突（逐拍打分）、布局重排的一次性搬运、集群复制
  与 split-K 归约流量。仍是**设计 + 公式**的是：PE 列组与 bank 的物理解码绑定、4.2 节的
  $\tau b=W_b$ 与 $W_b\mid B_{tx}$ 粒度对齐，以及 AXI 的读写切换与仲裁（4.3 节）。
- bank 打分只按「不同 bank 字」计数，不含 SRAM 行激活/预充电与刷新；三个操作数的**窗口
  大小与对齐**仍不建模——`--sram-phase` 只给基址一个相位差（4.4 节），窗口内部怎么摆、
  窗口之间会不会重叠都不在账上。ofmap 计入打分后冲突被放大：fp16 + `channel:8` +
  8 bank×16 B 从只计读时的 1.95 M 升到 4.04 M，这笔数现在可以按 4.4 节的三类来源分开归因。
- $T_{conv}$ 只计 SRAM 带宽，不计转换 pass 与计算的流水重叠；实际实现里转换通常是和上一层的
  写回重叠掉的，所以 $T_{conv}$ 更接近上界。
- 阵列侧的红利（广播、权重驻留）与逻辑通道数是耦合的：$H\times W$ 越大，$(H+W)b$ 需求越高，
  逻辑通道数要跟着涨，否则 SRAM 会先饱和——这一层反馈尚未建模。
