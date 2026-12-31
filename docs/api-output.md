# Rust API：统计与错误

> `Stats` 的字段、派生指标与错误类型。调用与配置见 [Rust API](api.md)，
> 功能计算见[功能计算](api-arithmetic.md)。

## 统计

```rust
pub struct Stats {
    pub m: usize, pub n: usize, pub k: usize,
    pub array_height: usize, pub array_width: usize,
    pub dataflow: String,
    pub folds: u64, pub macs: u64, pub ops: u64,
    pub compute_cycles: u64, pub stall_cycles: u64,
    pub sram_cycles: u64,
    pub layout_conversion_bytes: u64, pub layout_conversion_cycles: u64,
    pub total_cycles: u64,
    pub total_time_ns: f64,
    pub clusters: usize, pub split: String,
    pub sram_banks: usize, pub sram_bank_width_b: usize,
    pub layout: TensorLayout,
    pub dram_read_bytes: u64, pub dram_write_bytes: u64,
    pub dram_read_requests: u64, pub dram_write_requests: u64,
    pub sram_ifmap_reads: u64, pub sram_filter_reads: u64, pub sram_ofmap_writes: u64,
    pub sram_hits: u64, pub sram_misses: u64,
    pub sram_conflicted_rows: u64, pub sram_peak_bank_load: usize,
    pub mapping_efficiency: f64,
    pub compute_utilization: f64,
    pub overall_utilization: f64,
    pub bandwidth_utilization: f64,
    pub achieved_gops: f64,
}
```

`Stats` 实现了 `Display`（人读）与 `Serialize`（JSON）。派生指标在
`finalize` 中由原始计数器计算：

- `total_cycles = compute_cycles + stall_cycles + sram_cycles + layout_conversion_cycles`
- `overall_utilization = macs / (total_cycles · implementation.peak_macs_per_cycle)`
- `bandwidth_utilization = 字节数 / (total_cycles · bytes_per_cycle)`
- `achieved_gops = ops / total_time_ns`

脉动 family 的 `mapping_efficiency` 与 `compute_utilization` 来自 demand 矩阵的
逐 fold 平均（与 SCALE-Sim 同口径）；MX 与 outer 使用各自的 tile / 发射槽公式。
三者的 `compute_cycles` 都是最终结果的 0 基周期下标。

## 错误处理

`Error::Dram(String)` 表示 DRAM 配置加载失败或请求长时间无法完成。配置路径无效、
YAML 缺少必需字段都会返回该错误。
