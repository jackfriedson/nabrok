# Architecture, Motivations & Roadmap

This document captures the initial motivations, end goals, technical feasibility analysis, Blood-native architectural options, and incremental rollout plan for `nabrok`.

---

## 1. Motivations & End Goals

`nabrok` is a research prototype for a build system purpose-built for **agentic software development**, designed to integrate cleanly with cloud agentic developer platforms:

- **Cloud agent sandboxes:** First-class isolated execution in remote/cloud sandboxes rather than bolting cloud isolation onto local-dev assumptions.
- **Granular change capture & attribution:** Tracking fine-grained file, target, and action changes with clear provenance.
- **Evidence-based verification gates:** Producing content-addressed, inspectable proof subgraphs that gate pushes, merges, and other high-impact agent actions.

### Why Blood?

Because `nabrok` is intended to be built and operated largely by agents, **verifiability is prioritized over raw code brevity or conventional familiarity**. Blood (`v0.0.20`) offers a uniquely strong set of primitives for a verifiable build engine:

- **Built-in verification (`pkg/verify`):** Property testing with shrinking and replay tokens (`verify.property`), differential testing (`verify.compare`), explicit state-machine model checking (`Model<S, A>`, `explore`, `liveness`, `conform`, `linearizable`), deterministic simulation (`simulate`), and mutation testing (`verify.breaks`).
- **Deterministic concurrency & I/O virtualization:** Code written against `std.tasks.Tasks`, `std.sys.Fs`, and `std.sys.Net` runs on OS threads and real I/O in production (`PoolTasks`, `Host`) and on **deterministic cooperative fibers** + in-memory filesystems/sockets (`Tasks.Deterministic`, `std.sys.MemFs`, `std.sim.NetEnv`, `SimClock`) during verification.
- **Typed effects & capability isolation (`needs` / `provide` / `caps`):** Pure analysis and planning packages declare `caps: []` and zero `ffi`/`std.Unsafe`, so the compiler statically enforces that planning logic cannot perform ambient I/O or FFI.
- **Checked arithmetic & linear resource ownership:** Integer overflow/shift/div-by-zero checks stay enabled in dev and release builds by default; `linear` types enforce compile-time single-consumption of OS handles, locks, and task resources.

### Why Start from Pants as an Inspiration & Oracle?

The end goal is **not** a permanent 1-for-1 reimplementation of `pantsbuild/pants`. However, executing a large build-system rewrite with agents is far more reliable when anchored to an existing, **heavily tested reference implementation**:

- **Ergonomics to carry forward:** Pants's extensible plugin model (`@rule`, `@union`, typed dependency injection), automatic dependency inference, and monadic target/action graph ergonomics are closest to the desired developer/agent experience.
- **Differential oracle & benchmark baseline:** Pants's mature Rust workspace (~89k LOC across 44 crates) and Python test suite (~1.8k files) provide concrete ground truth for verifying behavioral equivalence and measuring performance improvements.
- **Room to simplify & borrow from Buck2/Bazel:** Because `nabrok` has an opinionated agentic target, we can shed legacy Pants baggage (Nailgun, local Docker daemon coupling, legacy OS workarounds) and selectively adopt strong ideas from Bazel/Buck2 — particularly a clean separation between **pure, deterministic planning/analysis** and **sandboxed, content-addressed, attestable action execution**.

---

## 2. Python / FFI Interop & the Shadow-Oracle Strategy

### Why Not Rebuild PyO3 Up Front?

Blood natively supports C-ABI interop (`blood build --emit staticlib|cdylib --emit-header`, `@export`, `@c_fn`, `@repr(C)`, `@derive(abi.C)`). While it is mechanically possible to bind Blood into Python via `ctypes`/`cffi` or a CPython C-extension shim, Pants's existing Python ↔ Rust boundary is deeply coupled to PyO3 (`178` `#[pyclass]`/`#[pyfunction]`/`#[pymethods]`/`#[pymodule]` declarations across 25 files, free-threaded CPython `3.14t` `gil_used = false`, and `Drop`-managed `Py<PyAny>` handles stored throughout graph nodes). Rebuilding that legacy FFI surface by hand in Blood would be high-effort and counterproductive if we plan to evolve the plugin boundary anyway.

### The Staticlib-Under-Rust Shadow Oracle Pattern

Instead, we isolate all C-ABI exports in a dedicated `pkg/ffi_bridge` package and link its compiled static library (`build/ffi_bridge/libnabrok_ffi.a` + `nabrok_ffi.h`) **underneath** thin, opt-in Cargo feature flags in the `oracle/pants` submodule:

```text
Existing Pants Python + Test Suite (oracle/pants)
         │  (unchanged PyO3 boundary)
         ▼
Rust Adapter / Shadow-Compare Harness  ──► Rust original (oracle)
         │  (narrow C ABI via extern "C")        │
         ▼                                       ▼
Blood staticlib (pkg/ffi_bridge) ───────► assert_eq! + benchmark
```

This gives us:
1. **Immediate end-to-end validation** against Pants's Rust and Python test suites without touching PyO3.
2. **Apples-to-apples benchmarks** on real Pants workloads.
3. **Clean cutover later:** Once the Blood core is proven and the new plugin boundary is finalized, we can cleanly drop `oracle/pants` and `pkg/ffi_bridge`.

---

## 3. Monadic Build Graph & Concurrency Models in Blood

Dynamic ("monadic") dependency discovery — where a rule inspects the result of dependency `A` before deciding to request dependency `B` and fanning out concurrently — is central to Pants, but Rust's stackless `tokio` / `async/await` is only one implementation mechanism.

Three Blood-native designs fit the language and its verification story cleanly:

### Option A: Direct-Style Effectful Rules (`needs { Engine, std.tasks.Tasks }`, Salsa-style)
- Rules are ordinary Blood functions declaring `needs { Engine }` (and `needs { std.tasks.Tasks }` for parallelism).
- Requesting a dynamic dependency is a direct call (`Engine.get(key)?`), which records the edge `(current_node -> dep)`, checks the memo table, computes on miss (or awaits an in-flight node), and returns the value.
- Fan-out uses Blood's structured concurrency (`scope { fork { ... } }`, `all { ... }`, `par_map`). `PoolTasks` lends worker slots when blocking on channels/locks/most `std.sys` I/O, and `fork` work-steals queued children.
- **Verification advantage:** Swapping `PoolTasks` for `Tasks.Deterministic` runs the exact same concurrent build graph on deterministic cooperative fibers under `pkg/verify`.
- **Guardrails:** Bound concurrency with `scope(max_concurrency = N)`, avoid unbounded recursion (Blood has no guaranteed tail-call elimination), and handle cancellation via `WaitFlag.wait_cancel` / `CancelToken` checks (since `CancelToken` does not interrupt `Channel.recv` or `Semaphore.acquire`).

### Option B: Skyframe-Style Restart-on-Missing-Dep (Pure Synchronous State Machine)
- Mirrors Bazel's Skyframe: `Engine.get(key)` returns `.Some(val)` on a hit, or records `key` as missing and returns `.None`. The rule exits cleanly, the scheduler computes all missing deps in parallel, and restarts the rule from the top once ready (with earlier hits served in O(1)).
- **Pros:** Zero blocked threads, zero stack-depth/deadlock risk, and trivial to verify as a pure `Model<S, A>` state machine in `pkg/verify`.
- **Tradeoff:** Planning rules must be pure and cheap up to each `Engine.get` (heavy work is already isolated into memoized `Action` nodes).

### Option C: Explicit Step / Trampoline (Free Monad) for External Plugins
- External/sandboxed plugins (Python, WASM, JSON-RPC/gRPC subprocesses) yield structured step requests (`Need(Vec<NodeKey>)`, `Exec(ProcessSpec)`, `Done(Value)`), driven by a pure Blood DAG scheduler over `NodeState`s.
- **Hybrid candidate:** Combine **Option A or B** for Blood-native core rules with **Option C** for external/untrusted plugins — avoiding PyO3 entirely while preserving strong capability isolation.

---

## 4. Blood-Native Design Principles

Rather than transliterating Rust idioms (`BoxFuture`, `Arc<Mutex<...>>`, `Drop` RAII) line-for-line into Blood, `nabrok` adopts Blood-native data-oriented patterns that also simplify verification:

- **Second-class closures → Defunctionalized data & services:** Because Blood closures cannot be stored in locals or struct fields, represent queued work and continuations as tagged `enum`s (`WorkItem`, `RuleStep`), use plain function pointers (`fn(Ctx, In) -> Out`) for static dispatch tables, and use `service`/`layer` or `dyn Trait` for swappable backends.
- **No user `Drop` trait → Scoped `defer`/`provide` + `linear` handles + ID tables:** Use `defer`/`errdefer` and stateful `provide` layers for lexically scoped cleanup, `linear` types for OS handles that must be closed, and store `Copy` integer handles (`NodeId`, `RunId`, `Digest`) inside graph structures backed by central registries.
- **Zero-RC ownership:** Prefer borrowing APIs (`get_view`, `view_of()[a..b]`, `append_move`, `: view str` on string slices) over cloning defaults, and use `std.SecureMap` whenever keys may come from untrusted inputs.

---

## 5. Dependencies, Ecosystem & v0 Scope

- **Pre-alpha stability & TLS/crypto:** Blood `0.0.20` has no pre-1.0 compatibility guarantee and its built-in crypto/TLS (`std.crypto`, `pkg/tls`, `pkg/http/tls`) are unaudited. This is acceptable for a research prototype; if benchmarking against real TLS-protected remote caches/REAPI servers, TLS can be terminated in a local proxy sidecar or wrapped via C FFI.
- **Pants Rust crates omitted or simplified for v0:**
  - `bollard` (local Docker), `nails` (Nailgun), `opendal` (GHAC), `deepsize` (memory accounting), and `rlimit` are deferred or omitted in v0.
  - Local CAS (`sharded_lmdb`) can start with content-addressed files via `std.sys.Fs.write_atomic` (directly testable under `std.sys.MemFs`) or Blood's `pkg/kv` / `pkg/bsqlite`, adding a thin `liblmdb` C FFI wrapper later only if benchmarks warrant it.
- **Blood first-party packages to leverage:** `pkg/tree_sitter` (dependency inference), `pkg/git` (change capture & attribution), `pkg/walk` & `pkg/watch`, `pkg/graph`, `pkg/grpc`, `pkg/proto`, `pkg/http`, `pkg/jsonrpc`, `pkg/toml`, `pkg/cache`, `pkg/kv`, `pkg/bsqlite`, `pkg/otel`, `pkg/metrics`, `pkg/tui`, and `pkg/verify`.

---

## 6. Incremental Rollout Plan

Pants's Rust crates separate cleanly into strata that we can port, differentially verify, and benchmark incrementally:

1. **Stratum 0 — Pure, zero-internal-dep packages (`caps: []`):**
   - `pkg/hashing` *(scaffolded)* — SHA-256 `Fingerprint` & `Digest`.
   - `pkg/rule_graph` — Static rule-graph monomorphizer (`initial_polymorphic` → `live_param_labeled` → `monomorphize` → `prune_edges` → `finalize`); ideal for `verify.compare` differential fuzzing against `oracle/pants/src/rust/rule_graph`.
   - `pkg/dep_inference` — Tree-sitter parsers via `pkg/tree_sitter`, differentially checked against `oracle/pants/src/rust/dep_inference`.
   - `pkg/options` — CLI/env/TOML config resolution.
2. **Stratum 1 — Core build-engine mechanics:**
   - `pkg/graph` — Concurrent memoizing DAG, invalidation (`dirtied`/`cleared`), and cycle termination, verified for linearizability/liveness under `Tasks.Deterministic` + `pkg/verify`.
   - `pkg/cas` — Content-addressed directory Merkle trees (`DirectoryDigest`, `Snapshot`, `MergeDigests`, `DigestSubset`, glob matching), verified bit-for-bit on `Digest` hashes against Pants's `fs_util`.
3. **Stratum 2 — Execution, attribution & agentic-first divergence:**
   - `pkg/execution` — Local and cloud agent sandbox execution + action caching.
   - `pkg/evidence` — `pkg/git`-backed granular change capture/attribution and verifiable proof subgraphs for push/merge/action gates.
   - `pkg/engine` — Top-level scheduler and new plugin protocol, followed by sunsetting `oracle/pants` and `pkg/ffi_bridge`.

---

## 7. Open Design Questions

- **Core scheduler model:** Direct-Style (`needs { Engine, Tasks }`), Skyframe restart-on-miss, or a Hybrid (direct-style/Skyframe core + step-protocol external plugins)?
- **Plugin boundary & authoring language:** Blood-native rules only, or out-of-process Python/WASM/Starlark plugins speaking a typed step protocol?
- **Cloud platform integration contract:** Sandbox execution interface, attribution granularity (file/hunk/symbol/target), and evidence-gate attestation schema.
- **First live shadow-oracle slice:** Wiring `pkg/hashing` or `pkg/rule_graph` into `oracle/pants` behind a `nabrok-shadow` Cargo feature to validate the end-to-end differential testing & benchmarking loop.
