//! ArcadiaPro services over Corduit and RecurseX. Corduit owns sessions,
//! listeners and packet tasks. The asynchronous API dispatches blocking engine
//! calls to a worker shared by the native hosts.

mod binary_rules;
pub mod clock;
mod diagnostics;
mod engine_profile;
mod geo_database;
mod logging;
#[cfg(feature = "heap-accounting")]
mod memory;
#[cfg(feature = "native")]
pub mod native;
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

fn allocated_bytes() -> u64 {
    #[cfg(feature = "heap-accounting")]
    {
        memory::allocated_bytes()
    }
    #[cfg(not(feature = "heap-accounting"))]
    {
        0
    }
}
