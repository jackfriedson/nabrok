# Design Notes

- [Architecture, Motivations & Roadmap](overview-and-roadmap.md) — Full overview of goals, Blood-native architectural approaches, shadow-oracle verification strategy, and incremental rollout plan.

## Planned Incremental Strata

1. **Stratum 0 (Pure algorithms & parsers, `caps: []`):** `hashing`, `rule_graph`, `dep_inference`, `options`
2. **Stratum 1 (Core engine mechanics):** `graph` (memoizing DAG + deterministic fiber verification), `cas` (Merkle digests & content-addressed store)
3. **Stratum 2 (Execution, attribution & agentic gates):** `execution` (local & cloud sandboxes), `evidence` (`pkg/git` attribution & verifiable proof subgraphs), `engine` (top-level scheduler & plugin protocol)
