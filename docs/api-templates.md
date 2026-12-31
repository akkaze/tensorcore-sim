# Rust API：模板、卷积与类型

> 架构模板、im2col 卷积，以及公开类型之间的关系。调用与配置见 [Rust API](api.md)，
> 统计字段见[统计与错误](api-output.md)。

## 架构模板

```rust
use tensorcore_sim::ArchPreset;

let t = ArchPreset::get("llm-decode").unwrap();
let mut cfg = t.to_config("configs/ddr4_2400.yaml");

// 模板只是默认值，任意字段都可以覆盖
if let tensorcore_sim::Implementation::Systolic(array) = &mut cfg.implementation {
    array.width = 32;
}
cfg.memory.sram_kb = 1024;
```

## 卷积

```rust
use tensorcore_sim::Conv2d;

let conv = Conv2d {
    h: 56, w: 56, c: 64, k: 64,
    r: 3, s: 3, stride: 1, padding: 0,
};
let gemm = conv.to_gemm();   // im2col 展开
let stats = simulate(&cfg, gemm)?;
```

## 类型关系（UML + 端口）

```d2
direction: down

SimConfig: {
  shape: class
  +implementation: Implementation
  +memory: MemoryConfig
  +double_buffer: bool
}

Implementation: {
  shape: class
  +Systolic(ArrayConfig)
  +MxCore(MxConfig)
  +OuterProduct(OuterProductConfig)
}

Simulator: {
  shape: class
  -cfg: SimConfig
  -policy: Compute
  -clustering: Clustering
  -dram: Dram
  -sram: Sram
  -layout: TensorLayout
  +run(gemm): Stats
  +run_batch(batch): Stats[]
}

Stats: {
  shape: class
  +total_cycles: u64
  +compute_utilization: f64
  +bandwidth_utilization: f64
}

SimConfig.implementation -> Implementation: family / variant
SimConfig.implementation -> Simulator.cfg: 几何/数据流
SimConfig.memory -> Simulator.dram: DRAM 配置
Simulator.run -> Stats: 返回
```
