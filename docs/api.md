# Rust API

> 本页是一次调用的骨架：一次调用、分步控制与配置。模板与卷积见
> [模板、卷积与类型](api-templates.md)，`Stats` 字段见[统计与错误](api-output.md)，
> 功能正确的那一套实现见[功能计算](api-arithmetic.md)。位宽的概念见
> [数据通路与混合精度](datapath.md)。

```rust
use tensorcore_sim::{
    simulate, simulate_batch, ArchPreset, BatchedGemm, Dataflow, Datapath, Gemm, Conv2d,
    Implementation, OuterProductConfig, SimConfig, Simulator, Stats, PRESETS,
};
```

## 一次调用

```rust
let stats = simulate(&cfg, Gemm::new(1024, 1024, 1024))?;
println!("{stats}");
```

`simulate` 按 `Implementation` family 分派到脉动、MX 或广播外积引擎，跑完一次
交互式 DRAM 仿真并返回 [`Stats`]。`Simulator` 仍可用于显式控制脉动 family。

## 分步控制

```rust
let mut sim = Simulator::new(cfg)?;      // 只建硬件：阵列、缓冲、DRAM
// ... 可在此做其他准备工作
let stats: Stats = sim.run(gemm)?;       // 跑一次 GEMM
```

`Simulator` 的硬件与单次 GEMM 是分开的：`new` 之后可以连续跑多次 `run_gemm`，
片上缓冲、钉在阵列里的行与 DRAM 后端都留在原地。批量 GEMV 直接建在这上面：

```rust
// 4 个 token 共用一份权重；false 则是每批一份权重
let batch = BatchedGemm::new(4, Gemm::new(1, 4096, 4096), true);
let per_batch: Vec<Stats> = simulate_batch(&cfg, &batch)?;
```

脉动 family 在批间不重建引擎，权重装得下时后续批次直接命中片上；MX 与外积是解析
tile 循环、没有跨批状态，因此每批都是冷启动。逐批与合计的数字见
[命令行](cli.md)的批量 GEMV 一节。

## 配置

```rust
use tensorcore_sim::{Dataflow, Datapath, Implementation, SimConfig};

let mut cfg = SimConfig::default();
if let Implementation::Systolic(array) = &mut cfg.implementation {
    array.height = 32;
    array.width = 16;
    array.dataflow = Dataflow::WS_OS;   // 或 "ws-os".parse()?
}
cfg.memory.sram_kb = 512;
cfg.memory.datapath = Datapath::Fp16;  // fp16 激活/权重, f32 累加器
cfg.memory.bytes_per_cycle = 128.0;
cfg.memory.dram_config = "configs/ddr4_2400.yaml".into();
cfg.double_buffer = true;
```

`MemoryConfig` 上有 `act_bits()` / `weight_bits()` / `acc_bits()` 三个访问器，
分别返回激活、权重、累加器的位宽；引擎按位计算 cache line 占用，因此 int4
权重天然以 0.5 字节参与流量统计。`elem_bytes()` 是遗留的激活字节数访问器
（向上取整），仅用于兼容。

三族真正读取的是 `MemoryConfig::widths()`：它返回 `OperandWidths { act, weight,
result, acc }`，每个都是 `ElemWidth`（线宽 + 共享缩放 block）。MX 格式的
`--block-size`（`MemoryConfig::block_size`）与结果是否量化
（`MemoryConfig::quantize_result`）也在这层，因此把格式挂到任意实现上都成立：

```rust
use tensorcore_sim::{Datapath, ElemType};

// 脉动阵列跑 fp4 操作数：结果按操作数格式写回，每 32 个元素一个缩放字节
cfg.memory.datapath = Datapath::Custom(ElemType::Fp4E2M1, ElemType::Fp4E2M1, ElemType::Fp32);
cfg.memory.block_size = 32;
let widths = cfg.memory.widths();
assert_eq!(widths.act.bits, 4);
assert_eq!(widths.act.block, 32);
assert_eq!(widths.result, widths.act, "量化结果写回按操作数格式");
```

广播外积使用自己的 family 配置，行列数与固定结果延迟都是普通字段：

```rust
use tensorcore_sim::{Implementation, OuterProductConfig};

cfg.implementation = Implementation::OuterProduct(OuterProductConfig {
    rows: 16,
    cols: 64,
    pipe_regs: 7,
});
```
