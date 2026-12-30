//! Broadcast outer-product matrix engine.
//!
//! The compute side issues one `rows × cols` outer product per cycle and keeps
//! each output tile in local accumulators. Unlike a systolic dataflow there is
//! no wavefront: issue slots are `ceil(M/rows) * ceil(N/cols) * K`, with only
//! the configured fixed MAC latency after the last issue. The off-chip side
//! uses the same Ramulator backend as the other implementation families.

use crate::config::{BufferTier, OuterProductConfig, SimConfig};
use crate::sim::memory::{Dram, ReadBuffer, WriteBuffer};
use crate::sim::Error;
use crate::stats::{OuterProductStats, Stats};
use crate::workload::Gemm;

const TAG_INPUT: u64 = 1;
const TAG_OUTPUT: u64 = u64::MAX;

fn div_ceil(a: u64, b: u64) -> u64 {
    if b == 0 {
        0
    } else {
        (a + b - 1) / b
    }
}

/// Fetch one buffer fill: `groups` are the byte counts of the layout groups the
/// fill covers. With `wait` set the fill is not overlapped with compute, so the
/// caller serialises it with the tile it feeds.
fn load(dram: &mut Dram, reads: &mut ReadBuffer, groups: &[u64], wait: bool) -> Result<(), Error> {
    let issued = dram.issue_grouped(groups, false, TAG_INPUT)?;
    reads.record(issued.requests, dram.tx_bytes());
    if wait {
        dram.wait(TAG_INPUT)?;
    }
    Ok(())
}

/// Run one broadcast outer-product simulation.
pub(crate) fn simulate(
    cfg: &SimConfig,
    outer: &OuterProductConfig,
    gemm: Gemm,
) -> Result<Stats, Error> {
    let path = cfg
        .memory
        .dram_config
        .to_str()
        .ok_or_else(|| Error::Dram("dram_config path is not valid UTF-8".into()))?;
    cfg.validate().map_err(Error::Config)?;
    let channels = (cfg.memory.dram_channels > 0).then_some(cfg.memory.dram_channels);
    let mut dram = Dram::open(
        path,
        channels,
        cfg.memory.dram_interleave_bits,
        cfg.memory.dram_bind,
    )?;

    let row_tiles = outer.row_tiles(gemm.m);
    let col_tiles = outer.col_tiles(gemm.n);
    let tiles = row_tiles * col_tiles;
    let issues = outer.issue_cycles(gemm.m, gemm.n, gemm.k);

    let mut stats = Stats::new(
        gemm.m,
        gemm.n,
        gemm.k,
        outer.rows,
        outer.cols,
        "outer".to_string(),
    );
    stats.implementation = cfg.implementation.label(&cfg.memory);
    stats.element_format = cfg.memory.datapath.name();
    stats.scale_bytes = cfg.memory.scale_bytes(gemm.m, gemm.n, gemm.k);
    stats.peak_macs_per_cycle = outer.peak_macs_per_cycle();
    stats.folds = tiles as u64;
    stats.macs = gemm.macs();
    stats.ops = gemm.ops();
    stats.sram_banks = cfg.memory.sram.banks;
    stats.sram_bank_width_b = cfg.memory.sram.bank_width_b;
    stats.layout = cfg.memory.layout;
    stats.ports = cfg.memory.ports();
    stats.compute_cycles = outer.compute_cycles(gemm.m, gemm.n, gemm.k);

    let padded_macs = issues * outer.peak_macs_per_cycle() as u64;
    stats.mapping_efficiency = if padded_macs == 0 {
        0.0
    } else {
        stats.macs as f64 / padded_macs as f64
    };
    let active_cycles = stats.compute_cycles + 1;
    let peak = outer.peak_macs_per_cycle() as f64;
    stats.compute_utilization = if active_cycles == 0 || peak == 0.0 {
        0.0
    } else {
        stats.macs as f64 / (active_cycles as f64 * peak)
    };

    let widths = cfg.memory.widths();
    let act_block = outer.act_block_bytes(gemm.k, widths.act);
    let weight_block = outer.weight_block_bytes(gemm.k, widths.weight);
    let result_bytes = outer.tile_result_bytes(widths.result);
    let capacity_b = cfg.memory.sram_kb as u64 * 1024;
    let plan = outer.buffer_plan(
        gemm.m,
        gemm.n,
        gemm.k,
        widths.act,
        widths.weight,
        capacity_b,
        cfg.double_buffer,
    );

    let mut read_buffer = ReadBuffer::default();
    let mut write_buffer = WriteBuffer::default();
    let ratio = cfg.memory.mem_clock_ratio.max(1);
    let mem_start = dram.ticks();
    // Fetch order follows the plan: a panel is loaded once per group of tiles
    // that share it, the streamed operand once per tile inside that group, and
    // without a buffer every tile loads both of its operands.
    let wait = !cfg.double_buffer;
    let load_mut =
        |dram: &mut Dram, reads: &mut ReadBuffer, bytes: u64| load(dram, reads, &[bytes], wait);
    match plan.tier {
        BufferTier::Resident => {
            load_mut(&mut dram, &mut read_buffer, plan.act_bytes)?;
            load_mut(&mut dram, &mut read_buffer, plan.weight_bytes)?;
        }
        BufferTier::ActPanel => {
            let panel = plan.act_blocks as usize;
            for group in (0..row_tiles).step_by(panel) {
                // The last group can be shorter than the panel.
                let held = (row_tiles - group).min(panel) as u64;
                load_mut(&mut dram, &mut read_buffer, held * act_block)?;
                for _ in 0..col_tiles {
                    load_mut(&mut dram, &mut read_buffer, weight_block)?;
                }
            }
        }
        BufferTier::WeightPanel => {
            let panel = plan.weight_blocks as usize;
            for group in (0..col_tiles).step_by(panel) {
                let held = (col_tiles - group).min(panel) as u64;
                load_mut(&mut dram, &mut read_buffer, held * weight_block)?;
                for _ in 0..row_tiles {
                    load_mut(&mut dram, &mut read_buffer, act_block)?;
                }
            }
        }
        BufferTier::Streaming => {
            for _ in 0..tiles {
                load(
                    &mut dram,
                    &mut read_buffer,
                    &[act_block, weight_block],
                    wait,
                )?;
            }
        }
    }
    let written = dram.issue_grouped(&[result_bytes * tiles as u64], true, TAG_OUTPUT)?;
    write_buffer.record(written.requests, dram.tx_bytes());
    dram.wait(TAG_OUTPUT)?;
    dram.flush()?;
    // The array reads one activation column and one weight row out of the
    // buffers every cycle. A banked buffer delivers `banks x word x ports` per
    // cycle, so a narrow buffer issues one outer product every `feed_cycles`
    // cycles; `--sram-banks 0` keeps the buffer unbounded, as before.
    let feed_bytes = outer.feed_bytes_per_cycle(widths.act, widths.weight);
    let bank_bytes = cfg.memory.sram.bandwidth() as u64;
    let feed_cycles = if bank_bytes == 0 {
        1
    } else {
        div_ceil(feed_bytes.max(1), bank_bytes)
    };
    let feed_stall = issues * (feed_cycles - 1);
    // With a second buffer the next block is in flight while the current one is
    // consumed, so only the part the tile loop cannot hide is a stall; with a
    // single buffer every fetch is serialised with the tiles that need it.
    let mem_cycles = div_ceil(dram.ticks() - mem_start, ratio);
    let mem_stall = if cfg.double_buffer {
        mem_cycles.saturating_sub(stats.compute_cycles)
    } else {
        mem_cycles
    };
    stats.stall_cycles = mem_stall.max(feed_stall);

    stats.outer = Some(OuterProductStats {
        rows: outer.rows,
        cols: outer.cols,
        pipe_regs: outer.pipe_regs,
        row_tiles,
        col_tiles,
        issue_cycles: issues,
        activation_fanout: outer.activation_fanout(),
        weight_fanout: outer.weight_fanout(),
        activation_bus_bits: outer.activation_bus_bits(widths.act.bits),
        weight_bus_bits: outer.weight_bus_bits(widths.weight.bits),
        operand_bytes: (act_block + weight_block) * tiles as u64,
        result_bytes: result_bytes * tiles as u64,
        buffer_tier: plan.tier.as_str().to_string(),
        buffer_act_blocks: plan.act_blocks,
        buffer_weight_blocks: plan.weight_blocks,
        buffer_copies: plan.copies,
        buffer_resident_bytes: plan.resident_bytes,
        act_bytes: plan.act_bytes,
        weight_bytes: plan.weight_bytes,
        feed_bytes_per_cycle: feed_bytes,
        buffer_bandwidth_b: bank_bytes,
        feed_cycles,
        feed_stall_cycles: feed_stall,
        accum_bytes: outer.accum_bytes(widths.acc),
    });

    dram.finalize();
    stats.dram_read_requests = read_buffer.requests;
    stats.dram_read_bytes = read_buffer.bytes;
    stats.dram_write_requests = write_buffer.requests;
    stats.dram_write_bytes = write_buffer.bytes;
    stats.dram_channels = dram.channels();
    stats.dram_interleave_bits = dram.interleave_bits();
    stats.dram_bind = dram.bind();
    stats.dram_channel_read_bytes = dram.channel_read_bytes().to_vec();
    stats.dram_channel_write_bytes = dram.channel_write_bytes().to_vec();
    stats.finalize(
        cfg.memory.bytes_per_cycle,
        dram.tck_ns(),
        cfg.memory.mem_clock_ratio,
    );
    Ok(stats)
}
