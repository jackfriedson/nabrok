# nabrok

An agentic, verifiable build system written in [Blood](https://github.com/anomalyco/blood), inspired by [Pants](https://www.pantsbuild.org/) and designed for cloud agent sandboxes, granular change capture and attribution, and evidence-based verification gates.

## Repository Layout

- `workspace.blood` — Blood workspace root (`pkg/*`).
- `pkg/` — Capability-isolated Blood packages:
  - `pkg/hashing/` — Pure (`caps: []`) SHA-256 `Fingerprint` and `Digest` primitives.
  - `pkg/ffi_bridge/` — Isolated C-ABI (`@export`) staticlib bridge for differential testing against Pants.
- `oracle/pants/` — Git submodule pinned to `jackfriedson/pants`, used as a reference implementation, differential oracle, and benchmark baseline.
- `oracle/harness/` — Cross-language differential test and benchmark harnesses.
- `docs/` — Documentation index ([`docs/README.md`](docs/README.md)), including [Architecture, Motivations & Roadmap](docs/design/overview-and-roadmap.md) and [Benchmarks](docs/benchmarks/README.md).
- `scripts/oracle-test.sh` — Builds `pkg/ffi_bridge` as a C-ABI static library + header and runs oracle verification hooks.

## Quickstart

Initialize the Pants oracle submodule on a fresh clone:

```bash
git submodule update --init
```

Ensure `blood` (`~/.blood/bin/blood`) is on your `PATH`, then run:

```bash
blood test
blood check
blood lint
./scripts/oracle-test.sh
```
