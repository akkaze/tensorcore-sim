# 设计：五层账本

> 本页讲一笔账的口径：一次求值怎么分成五层、每层交什么给下一层，以及周期怎么记账。
> 逐项公式见[延迟公式](design-latency.md)，三种架构见[总览](implementations.md)，
> 逐数据流的阵列映射见[数据流](dataflows.md)。

源码目录树与模块职责不放在对外页面（容易随重构失效），见仓库 `README.md`
的「Source layout」一节。

> 片上缓冲、数据通路位宽与地址生成见[缓冲、位宽与地址](design-memory.md)。

## 一次求值的账本

下面五条色带，就是后面那些公式串成的一笔账：形状定下 fold 与每 fold 拍数，计算出
`compute`，片上决定哪些请求真的发出去，片外出 `stall`，最后相加并按 `tck / R` 换算成时间。
左侧竖排的是层名，箭头上的字是这一层交给下一层的东西：

<figure class="fig">
  <img class="fig-light" src="../assets/design-ledger.svg" alt="五条色带自上而下：形状（GEMM M×N×K、阵列 H×W、旋钮）、计算（三张 demand 矩阵、compute = f×c_fold − 1）、片上（命中、未命中、bank 打分）、片外（Ramulator 2.1、stall = (q+w)/R）、汇总（total = compute + stall、t = total×t_CK/R）；层间箭头写着交给下一层的量：切成 fold、逐拍发 demand、缺失行进队列、相加换算">
  <img class="fig-dark" src="../assets/design-ledger-dark.svg" alt="五条色带自上而下：形状（GEMM M×N×K、阵列 H×W、旋钮）、计算（三张 demand 矩阵、compute = f×c_fold − 1）、片上（命中、未命中、bank 打分）、片外（Ramulator 2.1、stall = (q+w)/R）、汇总（total = compute + stall、t = total×t_CK/R）；层间箭头写着交给下一层的量：切成 fold、逐拍发 demand、缺失行进队列、相加换算">
</figure>

- 每条带是账上的一段，带内白卡是这一段负责的几件事；读的时候从上往下，一层只回答一个问题：
  切成几 fold、算多少拍、哪些请求发出去、发出去要等多久、最后折成多少纳秒。
- 前三层只决定「要算多少拍、要发多少请求」，第四层才把这些请求换成时间；所以计算周期与
  stall 周期是两次独立记账，最后直接相加，不存在谁覆盖谁。
- 带里的每个式子在[延迟公式](design-latency.md)里逐项展开：计算周期、停顿周期、
  片上 SRAM（含 bank 打分）、布局与转换、集群、时间换算。
- 三个旋钮（数据流 / SRAM / DRAM）都在第一层定下，但它们的后果分别落在第二、三、四层——
  换数据流改的是 $f$ 与 $c_{\text{fold}}$，换 SRAM 参数改的是片上那一层多出来的拍，换 DRAM
  配置改的是 stall。
- **这套账三族共用**：统一的正是记账口径——compute 与 stall 分开算、最后相加，访存按
  cache line 计。族与族之间换掉的只是第二层里 $f$ 与 $c_{\text{fold}}$ 的来源；三族的共性、
  差异与逐项对照见[三种架构总览](implementations.md)。

## 周期记账

阵列侧按 SCALE-Sim 的 demand 矩阵记账：算子先折叠成 fold、再做 skew，
`-1` 表示该拍该端口空闲（bubble），**每一行 demand 恰好一拍**。

```d2
direction: down

fold: 单个 fold {
  style.fill: transparent
  style.stroke: "#2dd4bf"

  operands: 取 fold 内的算子块
  pipe: 插入流水填充 / 排空 bubble
  skew: 按列错开（skew）
  operands -> pipe -> skew
}

mem: 内存侧 (每个周期) {
  style.fill: transparent
  style.stroke: "#f472b6"

  miss: 行内未命中 → issue
  tick: tick() 推进 1 周期
  done: take_completions()
  miss -> tick -> done
}
```

每个 fold 的三张矩阵行数相同：

```
cycles_this_fold = rows + cols - 1        // 参与 mapping efficiency / compute util
compute_cycles   = demand_rows - 1        // SCALE-Sim 口径（最后一行下标）
```

- 每行只需把未命中的元素行注入 Ramulator；命中不产生 DRAM 流量。
- 请求异步注入，`tick()` 与 demand 行一一对应；队列满导致的拒绝、以及末尾
  排空时间计入 `stall_cycles`。
- `--no-double-buffer` 时每行结束即 `wait` 该行请求，把延迟显式暴露成 stall。
