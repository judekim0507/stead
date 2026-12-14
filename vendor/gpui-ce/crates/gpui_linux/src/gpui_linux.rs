#![cfg(any(target_os = "linux", target_os = "freebsd"))]
mod linux;

pub use linux::current_platform;
#[cfg(feature = "x11")]
pub use linux::{HostedLoop, hosted_x11};
