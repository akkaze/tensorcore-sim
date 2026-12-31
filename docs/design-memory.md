# 设计：缓冲、位宽与地址

> 本页是账本的下半段：片上缓冲怎么记账、元素位宽怎么决定请求、请求怎么变成地址。
> 一次求值的账本与周期/延迟公式见[设计](design.md)。
## 片上缓冲

片上缓冲按**字节容量**做 LRU，粒度是 DRAM 事务大小（示例 DDR4 为 64 B）：

- 未被数据流固定的算子行按 LRU 装填、淘汰；命中不产生 DRAM 请求。
- 被固定的算子（见数据流表）只从 DRAM 取一次，且不占缓冲容量。
- 部分和默认经过缓冲（`is`/`os` 等），`as-os` 则留在阵列内，最后统一写回。

## 数据通路与元素位宽

PE 的三个操作数——激活、权重、累加器——的元素类型由数据通路独立指定，
因此可以表达 **fp16 激活 × int4 权重 → f32 累加器** 这类混合精度路径。
时序模型按**位**而非字节计算 cache line 占用：

```
cached_line = (elem_id * elem_bits) / line_bits
```

其中 `line_bits = line_bytes * 8`（示例 DDR4 为 512 bit）。这意味着：

- int4 权重每元素仅 4 bit，一条 64 B line 可装 **128** 个权重；
- 三种操作数可以有不同位宽，ifmap 用 `act_bits`、filter 用 `weight_bits`、
  ofmap 用 `acc_bits` 分别记账；
- 输出（ofmap 写回）恒为累加器宽度，例如 `fp16xint4` 的 ofmap 仍按 4 B/元素
  计算写回流量。

三种位宽各自独立：ifmap 用激活位宽、filter 用权重位宽、ofmap 用累加器位宽，
自定义数据通路可以让三者互不相同。

## 请求与地址

一次 demand 行里所有未命中的行合并成一次注入，按 Ramulator 的事务大小
（示例 DDR4 为 64 B）拆成若干请求，地址从单调递增的 arena 分配，
保证请求之间不重叠。

```d2
shape: sequence_diagram

engine: 仿真引擎
array: 脉动阵列
dram: 内存系统

engine -> dram: issue(miss_lines × line_bytes, tag)
dram -> dram: send(req) / tick()
engine -> array: 下一行 demand（1 周期）
dram -> engine: take_completions()
engine -> engine: 队列拒绝 → stall_cycles++
engine -> dram: flush() 等待全部完成
```

```d2
direction: down

miss: 行内未命中 {
  shape: oval
  style.fill: transparent
  style.stroke: "#f59e0b"
}
split: 按 tx_bytes 拆分
queue: send() 入队
full: 队列满?
tick: tick()
wait: 等待完成
stall: stall_cycles++

miss -> split -> queue -> full
full -> tick: 是
tick -> queue: 重试
full -> wait: 否
wait -> stall: 未完成
```

