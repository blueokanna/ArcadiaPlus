//! ArcadiaPlus ⇄ [corduit] bridge for Flutter.
//!
//! The proxy engine itself lives in [`corduit`]: everything this crate
//! does is FFI plumbing — flattening corduit's synchronous API into the
//! async surface `flutter_rust_bridge` expects, mirroring corduit's DTOs
//! as bridge-local types, and hosting the pieces that are genuinely
//! ArcadiaPlus-specific (the Android `VpnService` JNI hooks and the
//! RecurseX recursive DNS front-end).
//!
//! Two rules keep this layer honest:
//!
//! * **No engine state lives here.** Sessions, TUN devices and packet
//!   tasks are owned by corduit; the bridge never caches them.
//! * **No blocking call runs on the async executor.** Every corduit call
//!   is dispatched through [`api::run`], which hands the work to a
//!   blocking worker thread.
//!
//! [corduit]: https://crates.io/crates/corduit

#![allow(unexpected_cfgs)]

mod binary_rules;
// FRB emits lint names introduced after our MSRV; keep this allowance scoped
// to generated code, without weakening diagnostics in the handwritten bridge.
mod engine_profile;
#[allow(unknown_lints)]
mod frb_generated;
mod geo_database;
mod logging;
mod memory;
mod portable;

#[cfg(any(target_os = "android", test))]
mod android_dns;
#[cfg(target_os = "android")]
pub mod android_jni;
pub mod api;
#[cfg(target_env = "ohos")]
pub mod ohos_ffi;
#[cfg(any(target_env = "ohos", test))]
mod ohos_snapshot;
pub mod recursive_dns;
mod rule_index;
mod types;
#[cfg(any(target_os = "android", test))]
mod vpn_resume;

pub use api::*;
pub use types::*;
