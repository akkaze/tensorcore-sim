//! The on-chip buffer: byte capacity (LRU residency) plus logical channels
//! (banks) that decide how long one array cycle's accesses take.

mod banks;
mod lru;

pub(crate) use banks::Banks;
pub(crate) use lru::Lru;

use crate::config::SramConfig;

/// On-chip SRAM: capacity model plus optional bank model.
///
/// With `SramConfig::default()` (no channels) this is exactly the historical
/// capacity-only buffer: `access` answers hit/miss and `row_cycle` reports one
/// cycle for every array cycle.
pub(crate) struct Sram {
    lru: Lru,
    banks: Option<Banks>,
    /// Cycles lost to bank conflicts, summed over array cycles.
    pub(crate) conflict_cycles: u64,
    /// Array cycles in which at least two requests shared a bank.
    pub(crate) conflicted_rows: u64,
    /// Largest number of requests one bank saw in a single cycle.
    pub(crate) peak_bank_load: usize,
    /// Accesses scored by the bank model.
    pub(crate) scored_accesses: u64,
}

impl Sram {
    pub(crate) fn new(capacity: u64, cfg: SramConfig) -> Self {
        Self {
            lru: Lru::new(capacity),
            banks: cfg
                .enabled()
                .then(|| Banks::new(cfg.banks, cfg.bank_width_b, cfg.ports)),
            conflict_cycles: 0,
            conflicted_rows: 0,
            peak_bank_load: 0,
            scored_accesses: 0,
        }
    }

    pub(crate) fn hits(&self) -> u64 {
        self.lru.hits
    }

    pub(crate) fn misses(&self) -> u64 {
        self.lru.misses
    }

    /// Clear the peak-load high-water mark.
    ///
    /// A resumed engine reports the peak of the next GEMM instead of the peak of
    /// the whole session, so the per-GEMM report keeps meaning what it says.
    pub(crate) fn reset_peak(&mut self) {
        self.peak_bank_load = 0;
    }

    /// Bytes all banks deliver per cycle when conflict-free; `0` when the bank
    /// model is off.
    pub(crate) fn bandwidth(&self) -> u64 {
        self.banks.as_ref().map(Banks::bandwidth).unwrap_or(0)
    }

    #[cfg(test)]
    pub(crate) fn banks_enabled(&self) -> bool {
        self.banks.is_some()
    }

    /// Mark `id` as accessed, returning `true` on a hit.
    pub(crate) fn access(&mut self, id: u64, bytes: u64) -> bool {
        self.lru.access(id, bytes)
    }

    /// Account one array cycle's accesses and return the cycles it costs.
    ///
    /// `1` when the bank model is off or the accesses spread over distinct
    /// banks; otherwise the number of cycles the busiest bank needs.
    pub(crate) fn row_cycle(&mut self, addrs: &[u64]) -> u64 {
        let Some(banks) = self.banks.as_mut() else {
            return 1;
        };
        let cost = banks.score(addrs);
        self.scored_accesses += addrs.len() as u64;
        self.peak_bank_load = self.peak_bank_load.max(cost.peak_load);
        if cost.cycles > 1 {
            self.conflict_cycles += cost.cycles - 1;
            self.conflicted_rows += 1;
        }
        cost.cycles
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn disabled_banks_cost_one_cycle() {
        let mut s = Sram::new(1024, SramConfig::default());
        assert_eq!(s.row_cycle(&[0, 8, 16, 24]), 1);
        assert_eq!(s.conflict_cycles, 0);
        assert!(!s.banks_enabled());
    }

    #[test]
    fn spread_accesses_are_conflict_free() {
        let cfg = SramConfig {
            banks: 8,
            bank_width_b: 8,
            ports: 1,
            phase_words: 0,
        };
        let mut s = Sram::new(1024, cfg);
        let addrs: Vec<u64> = (0..8).map(|i| i * 8).collect();
        assert_eq!(s.row_cycle(&addrs), 1);
        assert_eq!(s.conflict_cycles, 0);
        assert_eq!(s.bandwidth(), 64);
    }

    #[test]
    fn repeated_bank_costs_extra_cycles() {
        let cfg = SramConfig {
            banks: 4,
            bank_width_b: 8,
            ports: 1,
            phase_words: 0,
        };
        let mut s = Sram::new(1024, cfg);
        let addrs = vec![0u64, 32, 64, 96];
        assert_eq!(s.row_cycle(&addrs), 4);
        assert_eq!(s.conflict_cycles, 3);
        assert_eq!(s.peak_bank_load, 4);
    }

    #[test]
    fn a_base_phase_moves_an_operand_off_the_shared_bank() {
        let cfg = SramConfig {
            banks: 32,
            bank_width_b: 16,
            ports: 1,
            phase_words: 4,
        };
        let mut s = Sram::new(4096, cfg);
        // One cycle of two operands, four distinct words each, both starting at
        // bank 0 (a full bank row apart, as two aligned windows would be).
        let shared: Vec<u64> = (0..8)
            .map(|i| ((i % 4) as u64 + 32 * (i / 4) as u64) * 16)
            .collect();
        assert_eq!(s.row_cycle(&shared), 2);
        s.conflict_cycles = 0;
        // The same cycle once the second operand starts `phase_words` later.
        let phase = cfg.phase_bytes();
        let split: Vec<u64> = (0..4)
            .map(|i| i as u64 * 16)
            .chain((0..4).map(|i| phase + i as u64 * 16))
            .collect();
        assert_eq!(s.row_cycle(&split), 1);
        assert_eq!(s.conflict_cycles, 0);
    }

    #[test]
    fn hits_and_misses_still_work() {
        let mut s = Sram::new(64, SramConfig::default());
        assert!(!s.access(1, 32));
        assert!(s.access(1, 32));
        assert_eq!((s.hits(), s.misses()), (1, 1));
    }
}
