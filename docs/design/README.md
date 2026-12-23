# Design Notes

`nabrok` carries forward Pants's strengths (ergonomic monadic rule/target graphs, extensibility, dependency inference) while targeting agentic development workflows (cloud sandboxes, granular change capture and attribution, evidence-based verification gates) and Blood-native verifiability (`needs`/`provide` capability isolation, `Tasks.Deterministic`, `std.sys.MemFs`, and `pkg/verify` model checking).

## Planned Incremental Strata

1. **Stratum 0 (Pure algorithms & parsers):** `hashing`, `rule_graph`, `dep_inference`, `options`
2. **Stratum 1 (Core engine mechanics):** `graph` (memoizing DAG + deterministic fiber verification), `cas` (Merkle digests & content-addressed store)
3. **Stratum 2 (Execution, attribution & agentic gates):** `execution` (local & cloud sandboxes), `evidence` (`pkg/git` attribution & verifiable proof subgraphs), `engine` (top-level scheduler & plugin protocol)
