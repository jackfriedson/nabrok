# nabrok Agent & Contributor Guide

`nabrok` is a Blood-native, verification-first build system inspired by Pants.

## Blood Workflow

- `blood` is installed at `~/.blood/bin/blood` (ensure `PATH="$HOME/.blood/bin:$PATH"` if not already set).
- **Inner loop:** edit `.blood` files, then run `blood test`.
- **Finish gate (before committing):** run `blood check && blood lint` and `./scripts/oracle-test.sh` (which builds `pkg/ffi_bridge` with `--emit staticlib --emit-header`).
- Follow Blood `0.0.20` idioms: omit trailing `;`, mark exports `pub` and hidden helpers `priv`, avoid `/* */` comments, prefer borrowing views (`get_view`, `view_of()[a..b]`, `: view str`), and avoid silent-cloning defaults.

## Capability Isolation

- Core packages under `pkg/*` (e.g. `hashing`, `rule_graph`, `graph`, `cas`, `evidence`) **must** keep minimal explicit `caps` (prefer `caps: []` for pure packages) and **zero** `ffi` or `std.Unsafe`.
- All `@export` C-ABI glue for the Rust/Pants differential oracle lives exclusively in `pkg/ffi_bridge`.

## `oracle/pants` Submodule Rules

- `oracle/pants` is a pinned git submodule pointing to `jackfriedson/pants`, serving as our differential oracle and benchmark baseline.
- Do not leave dirty uncommitted edits inside `oracle/pants`.
- Keep any modifications on the Pants fork minimal and strictly gated behind opt-in Cargo feature flags (e.g., `nabrok-shadow`) that link the staticlib built by `scripts/oracle-test.sh`.

## Verification Discipline

- Pair every core package with `*_tests.blood` unit tests, `pkg/verify` property/model tests (using `Tasks.Deterministic` and `MemFs` where applicable), and differential checks against `oracle/pants`.
