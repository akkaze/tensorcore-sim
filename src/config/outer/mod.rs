//! Broadcast outer-product matrix-engine parameters.
//!
//! Every cycle one activation vector and one weight vector are broadcast across
//! an `rows × cols` array. Each PE multiplies the pair it receives and updates
//! its own accumulator, so there is no systolic wavefront and no per-tile fill
//! or drain. With a 32×32 array one activation value feeds the 32 MACs of its
//! row and one weight feeds the 32 MACs of its column in the same cycle: row and
//! column spatial reuse, with fan-out equal to the other dimension rather than
//! reuse held across cycles. `pipe_regs` is the fixed MAC latency; zero means a
//! combinational, same-cycle result, while a pipelined implementation pays the
//! latency once after the final issue.

pub mod presets;

use serde::{Deserialize, Serialize};

use crate::config::{BufferLayout, ElemWidth};

pub use presets::{OuterPreset, OUTER_PRESETS};

/// A broadcast outer-product engine with one output-stationary PE per tile
/// element. The default 32×32 shape is only a default, never a hardware
/// constant: both dimensions are independent parameters.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct OuterProductConfig {
    /// Output tile rows, and the number of activation elements broadcast per
    /// cycle. Each activation fans out to `cols` PEs.
    pub rows: usize,
    /// Output tile columns, and the number of weight elements broadcast per
    /// cycle. Each weight fans out to `rows` PEs.
    pub cols: usize,
    /// Fixed cycles from issuing an outer product to its result. Zero models a
    /// same-cycle combinational result; a pipelined MAC uses its actual depth.
    pub pipe_regs: usize,
}

impl Default for OuterProductConfig {
    fn default() -> Self {
        Self {
            rows: 32,
            cols: 32,
            pipe_regs: 0,
        }
    }
}

impl OuterProductConfig {
    /// One MAC per PE per issued outer product.
    pub fn peak_macs_per_cycle(&self) -> usize {
        self.rows * self.cols
    }

    pub fn row_tiles(&self, m: usize) -> usize {
        div_ceil(m, self.rows)
    }

    pub fn col_tiles(&self, n: usize) -> usize {
        div_ceil(n, self.cols)
    }

    /// Total issue slots: every output tile walks the full reduction axis once.
    pub fn issue_cycles(&self, m: usize, n: usize, k: usize) -> u64 {
        (self.row_tiles(m) * self.col_tiles(n)) as u64 * k as u64
    }

    /// Zero-based cycle index of the final result.
    ///
    /// All tiles can issue back to back. There is no array fill/drain term per
    /// tile; only the final issued operation waits for the fixed MAC pipeline.
    pub fn compute_cycles(&self, m: usize, n: usize, k: usize) -> u64 {
        let issues = self.issue_cycles(m, n, k);
        if issues == 0 {
            0
        } else {
            issues - 1 + self.pipe_regs as u64
        }
    }

    /// Fan-out of one activation on a row broadcast bus.
    pub fn activation_fanout(&self) -> usize {
        self.cols
    }

    /// Fan-out of one weight on a column broadcast bus.
    pub fn weight_fanout(&self) -> usize {
        self.rows
    }

    /// Source-side bus widths before fan-out, derived from the tile geometry
    /// and the independently configured operand precisions.
    pub fn activation_bus_bits(&self, act_bits: u32) -> usize {
        self.rows * act_bits as usize
    }

    pub fn weight_bus_bits(&self, weight_bits: u32) -> usize {
        self.cols * weight_bits as usize
    }

    /// Padded activation bytes of one `R x K` row block.
    pub fn act_block_bytes(&self, k: usize, act: ElemWidth) -> u64 {
        act.bytes(self.rows as u64 * k as u64)
    }

    /// Padded weight bytes of one `K x C` column block.
    pub fn weight_block_bytes(&self, k: usize, weight: ElemWidth) -> u64 {
        weight.bytes(k as u64 * self.cols as u64)
    }

    /// Padded A and B bytes fetched for one output tile.
    pub fn tile_operand_bytes(&self, k: usize, act: ElemWidth, weight: ElemWidth) -> u64 {
        self.act_block_bytes(k, act) + self.weight_block_bytes(k, weight)
    }

    /// Padded accumulator bytes written for one output tile.
    pub fn tile_result_bytes(&self, result: ElemWidth) -> u64 {
        result.bytes(self.rows as u64 * self.cols as u64)
    }

    /// Operand bytes one issued outer product reads out of the row and column
    /// buffers in that single cycle: one activation column of `rows` elements
    /// and one weight row of `cols` elements.
    ///
    /// This is the *demand* the array puts on the buffers every cycle. The
    /// buffers are banked, so whether they can serve it is a bank question
    /// (bandwidth), not a capacity one.
    pub fn feed_bytes_per_cycle(&self, act: ElemWidth, weight: ElemWidth) -> u64 {
        act.bytes(self.rows as u64) + weight.bytes(self.cols as u64)
    }

    /// Accumulator registers for one output tile.
    ///
    /// Every PE keeps its own accumulator in the lane, so this is a register
    /// file of `rows x cols` entries: it is neither part of `--sram-kb` nor
    /// touched every cycle. Only the final drain of a tile leaves it.
    pub fn accum_bytes(&self, acc: ElemWidth) -> u64 {
        acc.bytes(self.rows as u64 * self.cols as u64)
    }

    /// Byte addresses of the `rows` activations one issue reads, inside the
    /// activation buffer that holds this tile's `rows x k` block.
    ///
    /// `Packed` stores the block reduction-major, so the cycle's column is a
    /// contiguous vector; `Tensor` keeps the block's row-major order, so the
    /// column is one element per row, `k` elements apart — the difference the
    /// bank model sees as `ceil(rows * b_a / word)` words versus `rows` words.
    /// `step` is which reduction step of the block this cycle reads.
    pub fn activation_feed_addresses(
        &self,
        layout: BufferLayout,
        k: usize,
        step: usize,
        act: ElemWidth,
    ) -> Vec<u64> {
        let bits = act.bits as u64;
        (0..self.rows as u64)
            .map(|row| {
                let index = match layout {
                    BufferLayout::Packed => step as u64 * self.rows as u64 + row,
                    BufferLayout::Tensor => row * k as u64 + step as u64,
                };
                index * bits / 8
            })
            .collect()
    }

    /// Byte addresses of the `cols` weights one issue reads, inside the weight
    /// buffer that holds the tile's `k x cols` block.
    ///
    /// A weight row is contiguous in both storage orders — `B` is stored by its
    /// own rows either way — so this does not depend on `--buffer-layout`.
    pub fn weight_feed_addresses(&self, step: usize, weight: ElemWidth) -> Vec<u64> {
        let bits = weight.bits as u64;
        (0..self.cols as u64)
            .map(|col| (step as u64 * self.cols as u64 + col) * bits / 8)
            .collect()
    }

    /// Which of the operands is held on chip, and how much of it, decided from
    /// the on-chip capacity alone.
    ///
    /// An outer-product tile loop is static — no fold, no dataflow-dependent
    /// schedule — so the blocking it can afford is a pure capacity question,
    /// not an LRU outcome. Two loop orders are possible: keep a panel of `a`
    /// activation row blocks and stream the weights past them, or keep a panel
    /// of `b` weight column blocks and stream the activations. Both read the
    /// panel once and the streamed operand once per group, so the plan picks
    /// whichever needs fewer bytes and still fits.
    ///
    /// `double_buffer` ping-pongs the buffer: whatever is refilled while it is
    /// read — the panel and the streamed block alike — keeps two copies, and the
    /// fill writes into the copy the array is not reading. One buffer pays with
    /// half the capacity instead of with port contention.
    pub fn buffer_plan(
        &self,
        m: usize,
        n: usize,
        k: usize,
        act: ElemWidth,
        weight: ElemWidth,
        capacity_b: u64,
        double_buffer: bool,
    ) -> BufferPlan {
        let rows = self.row_tiles(m) as u64;
        let cols = self.col_tiles(n) as u64;
        let act_block = self.act_block_bytes(k, act);
        let weight_block = self.weight_block_bytes(k, weight);
        let act_total = act_block * rows;
        let weight_total = weight_block * cols;
        let copies = if double_buffer { 2 } else { 1 };
        // Nothing is re-fetched once both tensors sit on chip, so the resident
        // tier needs one copy: ping-pong only pays for buffers that are refilled.
        if act_total + weight_total <= capacity_b {
            return BufferPlan {
                tier: BufferTier::Resident,
                act_blocks: rows,
                weight_blocks: cols,
                copies: 1,
                resident_bytes: act_total + weight_total,
                act_buffer_bytes: act_total,
                weight_buffer_bytes: weight_total,
                act_fills: 1,
                weight_fills: 1,
                act_bytes: act_total,
                weight_bytes: weight_total,
            };
        }
        let mut best: Option<BufferPlan> = None;
        // An activation panel reads A once and B once per row group.
        if let Some(a) = blocks_that_fit(capacity_b, copies * weight_block, copies * act_block)
            .map(|a| a.min(rows))
            .filter(|a| *a > 0)
        {
            best = Some(BufferPlan {
                tier: BufferTier::ActPanel,
                act_blocks: a,
                weight_blocks: copies,
                copies,
                resident_bytes: copies * (a * act_block + weight_block),
                act_buffer_bytes: copies * a * act_block,
                weight_buffer_bytes: copies * weight_block,
                act_fills: ceil_div(rows, a),
                weight_fills: ceil_div(rows, a),
                act_bytes: act_total,
                weight_bytes: ceil_div(rows, a) * weight_total,
            });
        }
        // A weight panel mirrors it, and wins when A is the bigger operand.
        if let Some(b) = blocks_that_fit(capacity_b, copies * act_block, copies * weight_block)
            .map(|b| b.min(cols))
            .filter(|b| *b > 0)
        {
            let plan = BufferPlan {
                tier: BufferTier::WeightPanel,
                act_blocks: copies,
                weight_blocks: b,
                copies,
                resident_bytes: copies * (b * weight_block + act_block),
                act_buffer_bytes: copies * act_block,
                weight_buffer_bytes: copies * b * weight_block,
                act_fills: ceil_div(cols, b),
                weight_fills: ceil_div(cols, b),
                act_bytes: ceil_div(cols, b) * act_total,
                weight_bytes: weight_total,
            };
            if best.map_or(true, |held| plan.read_bytes() < held.read_bytes()) {
                best = Some(plan);
            }
        }
        best.unwrap_or(BufferPlan {
            tier: BufferTier::Streaming,
            act_blocks: 0,
            weight_blocks: 0,
            copies,
            resident_bytes: 0,
            act_buffer_bytes: 0,
            weight_buffer_bytes: 0,
            act_fills: cols,
            weight_fills: rows,
            act_bytes: cols * act_total,
            weight_bytes: rows * weight_total,
        })
    }

    pub fn validate(&self) -> Result<(), String> {
        if self.rows == 0 || self.cols == 0 {
            return Err("outer product needs height and width >= 1".to_string());
        }
        Ok(())
    }

    pub fn label(&self) -> String {
        format!("{}x{} pipe{}", self.rows, self.cols, self.pipe_regs)
    }
}

fn div_ceil(a: usize, b: usize) -> usize {
    if b == 0 {
        0
    } else {
        (a + b - 1) / b
    }
}

/// Which operand the on-chip buffer holds, and how much of it.
///
/// The tiers are ordered by reuse: the whole problem, a panel of one operand, or
/// nothing. Which one a run gets is decided by `--sram-kb` through
/// [`OuterProductConfig::buffer_plan`], so the knob is a capacity in bytes, not
/// a mode switch.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum BufferTier {
    /// Both tensors fit on chip: every byte crosses the bus once.
    Resident,
    /// A panel of activation row blocks stays resident while the weights
    /// stream column tile by column tile.
    ActPanel,
    /// A panel of weight column blocks stays resident while the activations
    /// stream row tile by row tile.
    WeightPanel,
    /// Nothing is kept: every output tile fetches both of its operands.
    Streaming,
}

impl BufferTier {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Resident => "resident",
            Self::ActPanel => "act-panel",
            Self::WeightPanel => "weight-panel",
            Self::Streaming => "streaming",
        }
    }
}

impl std::fmt::Display for BufferTier {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(self.as_str())
    }
}

/// What the on-chip buffer holds and what it therefore saves.
///
/// Two different pairs of byte counts: `act_buffer_bytes` and
/// `weight_buffer_bytes` are the on-chip footprint of the row buffer and of the
/// column buffer (panel plus ping-pong copy), while `act_bytes` and
/// `weight_bytes` are the padded bytes actually fetched from off chip over the
/// whole GEMM. Their sum is the traffic the plan implies, which is at most the
/// no-reuse figure of [`OuterProductConfig::tile_operand_bytes`] times the tile
/// count.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct BufferPlan {
    pub tier: BufferTier,
    /// Activation row blocks the buffer holds; zero when A streams.
    pub act_blocks: u64,
    /// Weight column blocks the buffer holds; zero when B streams.
    pub weight_blocks: u64,
    /// Ping-pong copies of every buffer that is refilled while it is read: 2
    /// with double buffering, 1 without.
    pub copies: u64,
    /// Bytes the buffer holds at its peak; zero when nothing is kept.
    pub resident_bytes: u64,
    /// Bytes the row buffer holds: the activation panel plus its ping-pong copy.
    pub act_buffer_bytes: u64,
    /// Bytes the column buffer holds: the weight panel plus its ping-pong copy.
    pub weight_buffer_bytes: u64,
    /// Times the row buffer is refilled over the whole GEMM.
    pub act_fills: u64,
    /// Times the column buffer is refilled over the whole GEMM.
    pub weight_fills: u64,
    /// Activation bytes read from off chip over the whole GEMM.
    pub act_bytes: u64,
    /// Weight bytes read from off chip over the whole GEMM.
    pub weight_bytes: u64,
}

impl BufferPlan {
    pub fn read_bytes(&self) -> u64 {
        self.act_bytes + self.weight_bytes
    }
}

/// Blocks of `block` bytes that fit in `capacity` beside `streamed` bytes of
/// streaming buffer. `None` when not even the streaming side fits.
fn blocks_that_fit(capacity: u64, streamed: u64, block: u64) -> Option<u64> {
    let left = capacity.checked_sub(streamed)?;
    Some(if block == 0 { u64::MAX } else { left / block })
}

fn ceil_div(a: u64, b: u64) -> u64 {
    if b == 0 {
        0
    } else {
        (a + b - 1) / b
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::config::ElemType;

    #[test]
    fn issues_one_outer_product_per_cycle_without_tile_fill() {
        let outer = OuterProductConfig::default();
        // 4 x 4 output tiles, 128 reduction steps each.
        assert_eq!(outer.issue_cycles(128, 128, 128), 2048);
        assert_eq!(outer.compute_cycles(128, 128, 128), 2047);
        // A single same-cycle outer product finishes at cycle zero.
        assert_eq!(outer.compute_cycles(32, 32, 1), 0);
    }

    #[test]
    fn fixed_pipeline_latency_is_paid_once_not_per_tile() {
        let outer = OuterProductConfig {
            pipe_regs: 7,
            ..OuterProductConfig::default()
        };
        assert_eq!(outer.compute_cycles(32, 32, 1), 7);
        assert_eq!(outer.compute_cycles(128, 128, 128), 2047 + 7);
    }

    #[test]
    fn geometry_and_broadcasts_are_parameterised() {
        let outer = OuterProductConfig {
            rows: 16,
            cols: 64,
            pipe_regs: 3,
        };
        assert_eq!(outer.peak_macs_per_cycle(), 1024);
        assert_eq!(outer.row_tiles(33), 3);
        assert_eq!(outer.col_tiles(129), 3);
        assert_eq!(outer.activation_fanout(), 64);
        assert_eq!(outer.weight_fanout(), 16);
        assert_eq!(outer.activation_bus_bits(8), 128);
        assert_eq!(outer.weight_bus_bits(4), 256);
        assert_eq!(outer.issue_cycles(32, 128, 8), 32);
        assert_eq!(outer.compute_cycles(32, 128, 8), 34);
    }

    #[test]
    fn sub_byte_operands_round_up_to_whole_bytes() {
        let outer = OuterProductConfig {
            rows: 3,
            cols: 5,
            pipe_regs: 0,
        };
        let int4 = ElemWidth::plain(ElemType::Int4);
        let fp32 = ElemWidth::plain(ElemType::Fp32);
        // A: 3*7*4 = 84 bits -> 11 B; B: 7*5*4 = 140 bits -> 18 B.
        assert_eq!(outer.tile_operand_bytes(7, int4, int4), 29);
        assert_eq!(outer.tile_result_bytes(fp32), 60);
        assert!(OuterProductConfig { rows: 0, ..outer }.validate().is_err());
        assert!(OuterProductConfig { cols: 0, ..outer }.validate().is_err());
    }

    #[test]
    fn mx_operands_carry_their_block_scales() {
        let outer = OuterProductConfig::default();
        let fp4 = ElemWidth::of(ElemType::Fp4E2M1, 32);
        let fp32 = ElemWidth::plain(ElemType::Fp32);
        // 32 rows x 128 of FP4 = 2048 B of data + one scale per row per block;
        // B is the same, so the tile streams twice that.
        assert_eq!(outer.tile_operand_bytes(128, fp4, fp4), 2 * (2048 + 32 * 4));
        // The outer-product array accumulates in whatever the datapath says.
        assert_eq!(outer.tile_result_bytes(fp32), 32 * 32 * 4);
    }

    #[test]
    fn a_cycle_reads_one_column_and_one_row_from_the_buffers() {
        let outer = OuterProductConfig::default();
        let fp32 = ElemWidth::plain(ElemType::Fp32);
        // 32 activations along the rows and 32 weights along the columns per
        // cycle, 4 B each: this is what the buffers must deliver every cycle.
        assert_eq!(outer.feed_bytes_per_cycle(fp32, fp32), 256);
        // Accumulators sit in the lanes as registers, outside --sram-kb.
        assert_eq!(outer.accum_bytes(fp32), 4096);
    }

    #[test]
    fn the_buffer_layout_decides_where_a_vector_lands() {
        let outer = OuterProductConfig::default();
        let fp32 = ElemWidth::plain(ElemType::Fp32);
        // Packed: the activation column of k = 3 is 32 contiguous fp32 values,
        // so one 16 B word holds four of them.
        let packed = outer.activation_feed_addresses(BufferLayout::Packed, 128, 3, fp32);
        assert_eq!(packed.len(), 32);
        assert_eq!(packed[0], 3 * 32 * 4);
        assert_eq!(packed[1] - packed[0], 4);
        // Tensor order: the same column is one element per row, a whole k apart.
        let tensor = outer.activation_feed_addresses(BufferLayout::Tensor, 128, 3, fp32);
        assert_eq!(tensor[0], 3 * 4);
        assert_eq!(tensor[1] - tensor[0], 128 * 4);
        // A weight row is contiguous either way.
        let weights = outer.weight_feed_addresses(3, fp32);
        assert_eq!(weights[0], 3 * 32 * 4);
        assert_eq!(weights[7] - weights[6], 4);
    }

    #[test]
    fn buffer_tier_follows_the_capacity() {
        let outer = OuterProductConfig::default();
        let fp32 = ElemWidth::plain(ElemType::Fp32);
        // 128^3: one R x K row block and one K x C column block are 16 KiB
        // each, so A and B are 64 KiB each as whole tensors.
        let plan = |kb: u64, db: bool| outer.buffer_plan(128, 128, 128, fp32, fp32, kb * 1024, db);

        let resident = plan(128, true);
        assert_eq!(resident.tier, BufferTier::Resident);
        assert_eq!(resident.read_bytes(), 128 * 1024);
        // A resident tier is never refilled, so it is not ping-ponged.
        assert_eq!(resident.copies, 1);
        // Both buffers hold their whole tensor and are filled once.
        assert_eq!(resident.act_buffer_bytes, 64 * 1024);
        assert_eq!(resident.weight_buffer_bytes, 64 * 1024);
        assert_eq!((resident.act_fills, resident.weight_fills), (1, 1));

        // 64 KiB ping-ponged keeps a one-block panel plus its stream copy, so B
        // is read once per row tile instead of once per tile.
        let panel = plan(64, true);
        assert_eq!(panel.tier, BufferTier::ActPanel);
        assert_eq!(panel.act_blocks, 1);
        assert_eq!(panel.copies, 2);
        assert_eq!(panel.read_bytes(), 320 * 1024);
        assert_eq!(panel.resident_bytes, 64 * 1024);
        // Each buffer holds one block in two copies, refilled once per row tile.
        assert_eq!(panel.act_buffer_bytes, 32 * 1024);
        assert_eq!(panel.weight_buffer_bytes, 32 * 1024);
        assert_eq!((panel.act_fills, panel.weight_fills), (4, 4));

        // The same 64 KiB without the second copy holds three row blocks.
        let single = plan(64, false);
        assert_eq!(single.tier, BufferTier::ActPanel);
        assert_eq!(single.act_blocks, 3);
        assert_eq!(single.read_bytes(), 192 * 1024);

        // A one-block panel needs 32 KiB, and only without ping-pong.
        assert_eq!(plan(32, false).tier, BufferTier::ActPanel);
        let streamed = plan(32, true);
        assert_eq!(streamed.tier, BufferTier::Streaming);
        // Every tile fetches both blocks: 4 x 4 x 32 KiB.
        assert_eq!(streamed.read_bytes(), 512 * 1024);
        assert_eq!(streamed.resident_bytes, 0);
        assert_eq!(streamed.act_buffer_bytes, 0);
        assert_eq!(streamed.weight_buffer_bytes, 0);
        // Nothing is held, so both stream: A once per column tile, B once per
        // row tile.
        assert_eq!((streamed.act_fills, streamed.weight_fills), (4, 4));

        // Reuse can only remove traffic, never add it, and a wider buffer never
        // fetches more than a narrower one at the same streaming depth.
        for db in [false, true] {
            let mut last = u64::MAX;
            for kb in [1u64, 8, 16, 31, 32, 47, 48, 63, 64, 96, 127, 128, 256] {
                let read = plan(kb, db).read_bytes();
                assert!(read <= streamed.read_bytes(), "{kb}/{db}");
                assert!(read <= last, "{kb}/{db} costs more than a smaller buffer");
                last = read;
            }
        }
    }

    #[test]
    fn a_skewed_shape_keeps_the_cheaper_operand() {
        let outer = OuterProductConfig::default();
        let fp32 = ElemWidth::plain(ElemType::Fp32);
        // Tall and narrow: 32 row tiles against 4 column tiles, so the weights
        // are the small operand and holding a panel of them beats holding A.
        let tall = outer.buffer_plan(1024, 128, 128, fp32, fp32, 64 * 1024, true);
        assert_eq!(tall.tier, BufferTier::WeightPanel);
        // One ping-ponged column block fits, so A is read once per column tile.
        assert_eq!(tall.act_bytes, 2 * 1024 * 1024);
        assert_eq!(tall.weight_bytes, 64 * 1024);

        // Wide and short mirrors it: A becomes the small operand.
        let wide = outer.buffer_plan(128, 1024, 128, fp32, fp32, 64 * 1024, true);
        assert_eq!(wide.tier, BufferTier::ActPanel);
        assert_eq!(wide.act_bytes, 64 * 1024);
        assert_eq!(wide.weight_bytes, 2 * 1024 * 1024);
    }

    #[test]
    fn a_panel_cuts_the_re_reads_of_a_large_gemm() {
        let outer = OuterProductConfig {
            rows: 16,
            cols: 16,
            ..OuterProductConfig::default()
        };
        let fp16 = ElemWidth::plain(ElemType::Fp16);
        // 1024^3 fp16: a 16 x 1024 row block is 32 KiB, so A and B are 2 MiB
        // each over 64 row and 64 column tiles.
        let plan = outer.buffer_plan(1024, 1024, 1024, fp16, fp16, 512 * 1024, true);
        assert_eq!(plan.tier, BufferTier::ActPanel);
        // 512 KiB ping-ponged holds seven row blocks beside the weight copy, so
        // the weights are read ceil(64 / 7) = 10 times instead of 64.
        assert_eq!(plan.act_blocks, 7);
        assert_eq!(plan.act_bytes, 2 * 1024 * 1024);
        assert_eq!(plan.weight_bytes, 10 * 2 * 1024 * 1024);
        assert_eq!(plan.resident_bytes, 2 * (7 * 32 * 1024 + 32 * 1024));
    }
}
