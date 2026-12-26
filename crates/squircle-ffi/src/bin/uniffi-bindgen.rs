//! Generates the Swift (or other language) bindings for `squircle-ffi`.
//!
//! ```sh
//! cargo build -p squircle-ffi
//! cargo run -p squircle-ffi --features bindgen --bin uniffi-bindgen -- \
//!     generate --language swift --out-dir target/bindings/swift \
//!     target/debug/libsquircle_ffi.dylib
//! ```

fn main() {
    uniffi::uniffi_bindgen_main()
}
