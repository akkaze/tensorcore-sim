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
    /// Ping-pong copies of every refilled buffer: 2 with double buffering.
    pub buffer_copies: u64,
    /// Bytes that tier keeps on chip at its peak; zero when nothing is kept.
    pub buffer_resident_bytes: u64,
    /// Padded activation bytes actually read.
    pub act_bytes: u64,
    /// Padded weight bytes actually read.
    pub weight_bytes: u64,
    /// Operand bytes one issue takes out of the row/column buffers per cycle.
    pub feed_bytes_per_cycle: u64,
    /// Buffer read bandwidth of the bank model; `0` when the banks are off and
    /// the buffer is treated as unbounded.
    pub buffer_bandwidth_b: u64,
    /// Cycles one outer product waits for the buffers; `1` when they keep up.
    pub feed_cycles: u64,
    /// Cycles lost to the buffer being narrower than one cycle's demand.
    pub feed_stall_cycles: u64,
    /// Accumulator registers of one tile: one per PE, outside the shared buffer.
    pub accum_bytes: u64,
}
