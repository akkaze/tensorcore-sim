//! Broadcast outer-product detail: issue slots, fixed latency and the two
//! orthogonal broadcast networks.

use serde::{Deserialize, Serialize};

/// Broadcast outer-product detail: issue slots, fixed latency and the two
/// orthogonal broadcast networks. Fan-out and bus widths are derived, never
/// hard-coded to the default 32×32 shape.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct OuterProductStats {
    pub rows: usize,
    pub cols: usize,
    pub pipe_regs: usize,
    pub row_tiles: usize,
    pub col_tiles: usize,
    pub issue_cycles: u64,
    pub activation_fanout: usize,
    pub weight_fanout: usize,
    pub activation_bus_bits: usize,
    pub weight_bus_bits: usize,
    /// Bytes a no-reuse tile loop would have fetched.
    pub operand_bytes: u64,
    pub result_bytes: u64,
    /// Tier `--sram-kb` paid for: `resident`, `act-panel`, `weight-panel` or
    /// `streaming`.
    pub buffer_tier: String,
    /// Activation row blocks the buffer holds; zero when A streams.
    pub buffer_act_blocks: u64,
    /// Weight column blocks the buffer holds; zero when B streams.
    pub buffer_weight_blocks: u64,
    /// Bytes that tier keeps on chip at its peak; zero when nothing is kept.
    pub buffer_resident_bytes: u64,
    /// Padded activation bytes actually read.
    pub act_bytes: u64,
    /// Padded weight bytes actually read.
    pub weight_bytes: u64,
}
