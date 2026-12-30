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
    /// Bytes the row buffer holds, ping-pong copy included.
    pub buffer_act_bytes: u64,
    /// Bytes the column buffer holds, ping-pong copy included.
    pub buffer_weight_bytes: u64,
    /// Times the row buffer is refilled over the run.
    pub buffer_act_fills: u64,
    /// Times the column buffer is refilled over the run.
    pub buffer_weight_fills: u64,
    /// Padded activation bytes actually read.
    pub act_bytes: u64,
    /// Padded weight bytes actually read.
    pub weight_bytes: u64,
    /// Operand bytes one issue takes out of the row/column buffers per cycle.
    pub feed_bytes_per_cycle: u64,
    /// Read bandwidth of one banked buffer; `0` when the banks are off and the
    /// buffers are treated as unbounded.
    pub buffer_bandwidth_b: u64,
    /// Cycles one outer product waits for the buffers; `1` when they keep up.
    pub feed_cycles: u64,
    /// Cycles lost to the buffer being narrower than one cycle's demand.
    pub feed_stall_cycles: u64,
    /// Storage order of the two operand buffers: `packed` or `tensor`.
    pub buffer_layout: String,
    /// Banks per buffer: the row buffer and the column buffer each have this
    /// many, they are not one shared pool.
    pub buffer_banks: usize,
    /// Ports per bank.
    pub buffer_ports: usize,
    /// Words of `--sram-bank-width` bytes one issue's activation column touches.
    pub feed_words_act: u64,
    /// Words one issue's weight row touches.
    pub feed_words_weight: u64,
    /// Cycles the row buffer needs for one issue.
    pub feed_cycles_act: u64,
    /// Cycles the column buffer needs for one issue.
    pub feed_cycles_weight: u64,
    /// Most words one bank served in any single cycle.
    pub feed_peak_bank_load: usize,
    /// Accumulator registers of one tile: one per PE, outside the shared buffer.
    pub accum_bytes: u64,
}
