# Design Notes

- [Architecture, Motivations & Roadmap](overview-and-roadmap.md) — Initial motivations, Blood-native architectural analysis, shadow-oracle verification strategy, and incremental rollout strata.
- [Directional Design Goals & Working Hypotheses](tentative-goals.md) — Directional working decisions (revisitable as implementation progresses) across system boundary, plugins, first-class VCS/diffs/overlays, REAPI v2.2+ split-privilege caching, optional Nix toolchains, and the Skyframe/configured-target graph model.

## Planned Incremental Strata

1. **Stratum 0 (Pure algorithms & parsers, `caps: []`):** `hashing`, `rule_graph`, `dep_inference`, `options`
2. **Stratum 1 (Core engine mechanics):** `graph` (memoizing DAG + deterministic fiber verification), `cas` (Merkle digests & content-addressed store)
3. **Stratum 2 (Execution, attribution & agentic gates):** `execution` (local & cloud sandboxes), `evidence` (`pkg/git` attribution & verifiable proof subgraphs), `engine` (top-level scheduler & plugin protocol)
