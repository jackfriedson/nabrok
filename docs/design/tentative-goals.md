# Directional Design Goals & Working Hypotheses

> **Status:** Working directional design document. All decisions recorded here are **directional hypotheses**, not set in stone — we expect tradeoffs to surface during implementation and will revisit and refine them as we build confidence.

---

## 1. System Boundary (Directional)

`nabrok` starts strictly as a **build, analysis, and structured evidence-production engine**:
- **In scope:** target/action graph planning, dependency inference, sandboxed local & remote execution, content-addressed caching, first-class VCS tree/diff/overlay operations, and structured per-unit verification evidence output.
- **Out of scope (for now):** policy/gate evaluation (deciding which executor trust level or branch commit is required to allow a merge/push), review orchestration, and learning loops.

Keeping policy external keeps `nabrok` general-purpose across any cloud developer platform or local workflow, and makes differential validation against `oracle/pants` much cleaner.

---

## 2. Plugins & Extensibility (Directional)

- **Blood-native plugins as first-class:**
  - Core and repo-local plugins are Blood packages compiled and cached into a repo's runner (keyed by plugin source digests via Blood's incremental store).
  - Standard plugins declare **`caps: []`** and zero `ffi` in `package.blood`, statically proving at compile time that plugin logic cannot touch ambient host FS, network, env, or wall clock — it acts exclusively through typed `nabrok` engine services (`Graph`, `Cas`, `Exec`, `Tools`, `Config`).
  - Supports statically-typed cross-plugin composition (e.g., one backend calling another backend's helper rules directly), fast deterministic testing (`provide { nabrok.FakeEngine, std.sys.MemFs }`), and `pkg/verify` property/model tests.
  - **Declarative `BUILD` files + Blood `TargetGenerator`s:** `BUILD` files remain simple, declarative typed records (no embedded Python or Starlark); high-level repo macros are typed, tested, pure Blood `TargetGenerator` rules.
  - **Reviewable high-level representation:** `nabrok plugin inspect` extracts a deterministic, compiler-verified summary of every plugin's `package.blood` caps, engine services used, external tool digests, target types/fields, union/goal hooks, and rule edges so human and agent reviewers can audit capability or behavior deltas at a glance.
- **No Starlark:** Poor developer experience and too restrictive for rich monorepo plugins.
- **Keep the door open for scripting-language plugins (Python / TypeScript):**
  - Define one language-agnostic plugin contract from day 1 (declarative registration metadata + a `Step` / host-capability execution protocol).
  - Blood-native plugins implement the contract in-process with zero serialization overhead.
  - Later, isolated host adapters can support scripting languages without PyO3 or engine redesign:
    - **WASM Component Model** (`libwasmtime` or WAMR isolated in a single FFI package) for portable, hermetic plugins (e.g., TypeScript/QuickJS, Rust, Go, Zig, or prebuilt Blood `.wasm`).
    - **Out-of-process stdio / JSON-RPC** for ergonomic local scripting in Python or TypeScript without heavy embedded WASM runtimes.

---

## 3. First-Class VCS, Diffs & Overlays (Directional)

Rather than assuming one implicit mutable working directory (`cwd`), `nabrok` models immutable trees as first-class values resolved through a pluggable `Vcs` service:

- **`TreeId` + `ChangeSet`:** `Vcs` resolves references (working tree, Git commits via `pkg/git`, Jujutsu/`jj` changes, or raw CAS digests) into immutable `DirectoryDigest`s (`TreeId`) and abstract `ChangeSet`s. This keeps Git first-class in v0 while leaving a clean path for patch/change-based VCSs (e.g., Pijul, Atomic.dev) where changes are primary and trees are derived.
- **Change- and removal-aware rules (`TreeDiff`, `GraphDiff`):**
  - Comparison-native rules (e.g., protobuf breaking-change checks, schema migration checks, syntax-level change predicates) take `TreeDiff(base, head)` as a first-class, memoized input.
  - `GraphDiff(base, head)` compares planned target graphs across two trees to surface **added**, **modified** (by narrow `input_digest`/`config_digest` change, catching build-rule and plugin edits), and **removed** targets so removal-triggered checks run cleanly.
- **Flexible `base` vs. `head` via `OverlayTree` (no baked-in workflow policy):**
  - A pure CAS `OverlayTree` primitive builds a virtual input tree taking specified paths/layers from `Tree A` (e.g., tool configs, build rules, plugins) and the rest from `Tree B`.
  - `nabrok` never hardcodes which commit a check must run on; callers pass whichever trees or overlays they want, and `nabrok` records the exact `source_tree_digest` and `config_tree_digest` in its output.

---

## 4. Split-Privilege Caching, REAPI v2.2+ & Optional Nix Hermeticity (Directional)

- **Standard REAPI v2.2+:** Speak standard Remote Execution API v2.2+ for interoperability with existing servers (Buildbarn, BuildBuddy, NativeLink, Depot, etc.).
- **CAS vs. Action Cache trust boundary:**
  - **CAS** is self-verifying by SHA-256.
  - **Action Cache (AC)** stores assertions (`ActionDigest -> ActionResult`) and is the trust boundary.
  - Untrusted dev/agent sandboxes configure the shared trusted AC as **read-only** (no direct `UpdateActionResult` writes), **but can submit `REAPI.Execute` jobs to a trusted REAPI cluster**. Because the isolated REAPI worker executes the action hermetically and writes to the trusted AC itself, subsequent CI/gate runs constructing the same `ActionDigest` get instant verified hits — while any tampered `argv`, config, or input produces a different `ActionDigest` and misses cache.
- **Layered caches, complete digests & delta execution:**
  - Support ordered `ro`/`rw` Action Cache layers and record explicit `execution_origin` (`Local`, `RemoteExec(endpoint)`, `CacheHit(tier)`) on every result.
  - Every `ActionDigest` hashes `(argv, explicit_env, narrow_input_digest, platform_properties, config_digest, tool_digest)` — never ambient env or commit SHAs.
  - Emit structured per-unit evidence (`CheckRun`, `UnitResult`, SARIF-mappable `Finding`s, rerun addresses) and accept `--skip-satisfied <manifest>` so external orchestrators can run strictly the uncovered delta.
- **Optional Nix toolchain hermeticity:**
  - Support Nix as an optional `ToolchainProvider` / `Environment` backend (alongside pinned external tool downloads and OCI images), feeding Nix closure / NAR digests into `tool_digest` / `environment_digest` / REAPI `platform_properties`. This combines Nix's bit-for-bit toolchain hermeticity down to `libc` with `nabrok`'s fine-grained target graph and early cutoff.

---

## 5. Monadic Graph, Concurrency & Configured Targets (Directional)

- **Skyframe restart-on-missing-dep via Blood's `fails { MissingDeps }` + `?`:**
  - Blood-native rules call `Engine.get(key)?` and `Engine.get_all(keys)?` without blocking OS threads or holding deep call stacks.
  - On a cache miss, `Engine` records all missing dependencies for the current node and raises `fail MissingDeps {}`; the scheduler dispatches missing deps concurrently across `PoolTasks` (production) or `Tasks.Deterministic` (verification fibers) and restarts the rule once ready (earlier lookups are O(1) cache hits).
  - Keeps rules readable (`?` instead of `await`), eliminates thread-pool/stack-depth deadlocks, and makes the scheduler core a pure state machine amenable to `pkg/verify` `Model<S, A>` proofs (`explore`, `liveness`, `conform`, `linearizable`).
  - Reserve explicit `Step`/trampoline continuations for future foreign scripting plugins (where Python/TS `async/await` generators yield steps into the same scheduler).
- **Explicit typed queries + Blood `needs` services (middle ground):**
  - Start with explicit typed queries and Blood `needs` services in the core runtime DAG rather than requiring Pants's implicit `RuleGraph` monomorphizer up front (while still leaving room to port `rule_graph` as a Stratum 0 verification/benchmark target or add static wiring checks as needed).
- **Configured target keys `(TreeId, Address, BuildConfig)`:**
  - Including `BuildConfig` (target platform, exec platform, opt profile, toolchain/resolve, feature flags) explicitly in target query keys enables Buck2/Bazel-style `select()` and lazy edge-level configuration transitions (exec/host tool transitions, multi-arch split transitions) — avoiding the eager Cartesian expansion and consumer-inheritance limitations of Pants's `parametrize(...)`.

---

## 6. Staged Build & Verification Outline (High-Level)

Exact comparison interfaces, `pkg/verify` property/model invariants, and benchmark workloads will be specified just-in-time at the start of each stage so they stay grounded in real types.

| Stage | Packages & Deliverables | Primary Verification Methods |
| --- | --- | --- |
| **Stage 0: Plumbing & Pure Primitives** | Wire `pkg/hashing` + `pkg/ffi_bridge` (`libnabrok_ffi.a`) into `oracle/pants` behind an opt-in `nabrok-shadow` Cargo feature to prove the Blood ↔ Rust shadow-oracle & benchmark pipeline end-to-end. | `blood check && blood test && blood lint`; `pkg/verify` property tests (`verify.property`) + mutation checks (`verify.breaks`) on `hashing`; `oracle/pants` Rust tests in shadow-compare mode (`assert_eq!` + timing). |
| **Stage 1: Core Engine Heart** | `pkg/graph` (Skyframe-via-`MissingDeps` memoizing DAG with `(TreeId, Key, BuildConfig)` keys, cycle detection, dirty/early-cutoff invalidation); `pkg/cas` (`DirectoryDigest`, `MergeDigests`, `DigestSubset`, `OverlayTree`, `TreeDiff`); `pkg/vcs` (`Vcs` service + Git via `pkg/git`). | `pkg/verify` `Model<S, A>` specs (`explore`, `liveness`, `conform`, `linearizable`) on `pkg/graph` under `Tasks.Deterministic`; `std.sys.MemFs` + `verify.property` + `verify.breaks` on `pkg/cas`; bit-for-bit `Digest` differential checks against `oracle/pants` (`fs_util` / `fs` / `graph`). |
| **Stage 2: Targets, Configs & Dep Inference** | `pkg/build_files` (declarative typed `BUILD` parser + `select()` + edge transitions); `pkg/dep_inference` (`pkg/tree_sitter` parsers); `pkg/options` (TOML/CLI/env resolution); `GraphDiff(base, head)` (added, modified-by-`input_digest`, removed targets); optional `pkg/rule_graph` shadow benchmark. | Differential corpus testing of `pkg/dep_inference` against `oracle/pants` across real repos; `verify.property` determinism & confluence tests on `select()`, edge transitions, and `GraphDiff` (including deletions/renames); `verify.compare` against `oracle/pants` (`rule_graph` / `options`) where mirrored. |
| **Stage 3: Execution, REAPI v2.2+, Evidence & First Plugin** | `pkg/execution` (local sandboxed execution + strict `ActionDigest`); `pkg/reapi` (REAPI v2.2+ client + layered `ro`/`rw` Action Caches + `REAPI.Execute`); `pkg/evidence` (`CheckRun` / `UnitResult` / SARIF `Finding` + `--skip-satisfied` delta mode); first end-to-end Blood-native plugin + `nabrok plugin inspect`. | `std.sim.NetEnv` + simulated REAPI fault-injection & split-trust cache-isolation tests; `verify.property` cache-key soundness tests; integration tests against a real local REAPI server (`oracle/pants/build-support/reapi-sample-server` or NativeLink/Buildbarn); apples-to-apples performance & memory benchmarks vs. Pants on real workloads. |

### 1-to-1 Pants Comparison & Compatibility Adapter Progression

To source realistic workloads and verify end-to-end equivalence against existing Pants repositories:
- **Low-level (Stages 0–1):** Narrow C-ABI shadow adapters inside `oracle/pants` (`hashing`, `cas` Merkle digests, `dep_inference` outputs, `graph` invalidation traces).
- **Mid-level (Stage 2):** Graph-level diffs comparing `nabrok` directly against `pants peek`, `pants dependencies --transitive`, and `pants --changed-since` on `oracle/pants/testprojects/` and `oracle/pants` itself.
- **End-to-end (Stage 3):** A Pants-repo compatibility adapter (translating `pants.toml` + `BUILD` files into `nabrok`'s target model) to compare `test` / `lint` / `check` verdicts, cache hit rates, cold/warm latency, and memory footprint 1-to-1 on real Pants repos.

---

## 7. Remaining Open Questions

- **Exact `BUILD` file syntax & target schema conventions.**
- **Evidence & provenance schema alignment:** Exact mapping to SARIF, SLSA/in-toto attestations, and OpenTelemetry spans/metrics.
