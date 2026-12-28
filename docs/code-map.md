# 源码导览

> 正文各页只讲模型、旋钮与账目，不写文件名、类型名和函数名——这些细节会随重构移动。
> 它们统一登记在本页：要改结构，改这一页就够。

文档里出现的每个概念，都能在这张表里找到它落在哪儿。路径相对仓库根目录。

| 概念（正文里的叫法） | 位置 | 这一层管什么 |
|----------------------|------|--------------|
| 命令行与配置 | `src/config/`（`systolic/`、`mx/`、`outer/`、`memory.rs`、`datapath.rs`） | 参数解析与校验、preset、参数归属 |
| 负载生成 | `src/workload/`（`gemm.rs`、`conv.rs`、`batch.rs`） | GEMM / 卷积 / 批的 tile 展开 |
| 脉动引擎主循环 | `src/sim/systolic/engine.rs` | 逐拍推进、bank 打分、布局转换、向 DRAM 注入请求 |
| 调度（ws / os / is） | `src/sim/systolic/schedule.rs` | 三种数据流的驻留策略与拍数骨架 |
| PE 与算术 | `src/sim/systolic/compute/` | 混合精度乘加、功能参考实现 |
| 集群切分 | `src/sim/systolic/cluster.rs` | M / N / K 切分与复制因子 |
| 操作数与地址生成 | `src/sim/systolic/operands.rs` | 元素 id、行号、三种置换 |
| 张量布局 | `src/sim/memory/layout.rs` | `contiguous` / `channel` / `token` / `skewed` |
| SRAM 逻辑通道模型 | `src/sim/memory/sram/`（`banks.rs`、`lru.rs`） | bank 落位、每拍负载打分、$\gamma$ |
| DRAM 后端 | `src/sim/memory/dram.rs`、`dram_config.rs` | Ramulator 注入、通道与交错 |
| 读写缓冲 | `src/sim/memory/read_buffer.rs`、`write_buffer.rs` | 未命中排队与反压 |
| MX tensor core | `src/sim/mx/` | TCDM 流带宽、量化 |
| 广播外积 | `src/sim/outer/` | 无 bank 层，直接对 DRAM 记账 |
| 对外 API 与报告 | `src/lib.rs`、`src/sim/mod.rs` | 公共类型、统计字段 |

## 三处容易找错的地方

- **bank 打分**：模型在 `src/sim/memory/sram/banks.rs`，但只由脉动引擎实例化。MX 走
  TCDM 的流带宽，广播外积直接对 DRAM 记账，两者都没有 bank 冲突这一层——所以
  `--sram-banks` 只在 `--impl systolic` 下有可见效果。
- **布局与集群**：两者都在脉动实现内部（布局在 `layout.rs`，切分在 `cluster.rs`）；
  MX 与外积按单核、单一布局建模。
- **报告字段**：`compute_cycles` / `stall_cycles` / `sram_cycles` /
  `layout_conversion_cycles` 的定义与合成关系见 [命令行](cli.md) 与 [Rust API](api.md)，
  本页不重复。

路径对不上时以仓库为准：本页只保证「概念 → 大致位置」不会把人指错方向。
