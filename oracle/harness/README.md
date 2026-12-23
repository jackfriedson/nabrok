# Differential Oracle Harness

`oracle/pants` serves as a live reference oracle for `nabrok` subsystems:

1. Build `pkg/ffi_bridge` into `build/ffi_bridge/libnabrok_ffi.a` and `build/ffi_bridge/nabrok_ffi.h` via `scripts/oracle-test.sh`.
2. Link that staticlib into `oracle/pants` under opt-in Cargo shadow/implementation feature flags (`NABROK_FFI_LIB_DIR`) to run Pants's Rust and Python test suites as a differential oracle.
