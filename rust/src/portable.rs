//! Pure operations shared by the desktop bridge and the mobile VPN hosts.
//! CI also compiles this file in isolation, with only core and alloc.
#![cfg_attr(arcadia_no_std, no_std)]

extern crate alloc;

use self::alloc::vec::Vec;

#[cfg(any(target_env = "ohos", test, arcadia_no_std))]
#[path = "portable/pages.rs"]
pub mod pages;

/// Android and HarmonyOS exchange the same lowercase configuration fingerprint.
#[cfg(any(target_os = "android", target_env = "ohos", test, arcadia_no_std))]
pub fn fingerprint(hash: &[u8; 32]) -> self::alloc::string::String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut result = self::alloc::string::String::with_capacity(hash.len() * 2);
    for &byte in hash {
        result.push(HEX[usize::from(byte >> 4)] as char);
        result.push(HEX[usize::from(byte & 15)] as char);
    }
    result
}

#[test]
fn fingerprint_preserves_both_nibbles_and_leading_zeros() {
    let mut bytes = [0u8; 32];
    for (i, byte) in bytes.iter_mut().enumerate() {
        *byte = if i < 16 { i as u8 } else { (i as u8 - 16) << 4 };
    }
    assert_eq!(
        fingerprint(&bytes),
        "000102030405060708090a0b0c0d0e0f00102030405060708090a0b0c0d0e0f0"
    );
}

pub const MAX_WINDOW: u32 = 500;
pub const MAX_SEARCH: u32 = 500;

pub fn window<T>(rows: &[T], offset: u32, limit: u32) -> (u32, u32, &[T]) {
    let total = u32::try_from(rows.len()).unwrap_or(u32::MAX);
    let offset = offset.min(total);
    let end = offset.saturating_add(limit.clamp(1, MAX_WINDOW)).min(total);
    (total, offset, &rows[offset as usize..end as usize])
}

/// Only materialize the requested hits, even for queries matching every row.
pub fn search<T, U>(
    rows: &[T],
    needle: &str,
    limit: u32,
    matches: impl Fn(&T, &str) -> bool,
    project: impl Fn(&T) -> U,
) -> (u32, bool, Vec<U>) {
    let query = needle.trim().to_lowercase();
    if query.is_empty() {
        return (0, false, Vec::new());
    }
    let limit = limit.clamp(1, MAX_SEARCH) as usize;
    let mut matched = 0u32;
    let mut found = Vec::new();
    for row in rows {
        if matches(row, &query) {
            matched = matched.saturating_add(1);
            if found.len() < limit {
                found.push(project(row));
            }
        }
    }
    (matched, matched as usize > found.len(), found)
}

/// The query has already been lowercased. An ASCII field cannot match a
/// non-ASCII query, so neither case needs a temporary lowercase copy.
pub fn contains_folded(field: &str, query: &str) -> bool {
    if query.is_empty() {
        return true;
    }
    if field.is_ascii() {
        return query.is_ascii()
            && field.as_bytes().windows(query.len()).any(|window| {
                window[0].eq_ignore_ascii_case(&query.as_bytes()[0])
                    && window[1..].eq_ignore_ascii_case(&query.as_bytes()[1..])
            });
    }
    field.to_lowercase().contains(query)
}

#[cfg(any(target_os = "android", target_env = "ohos", test, arcadia_no_std))]
pub fn physical_dns(addresses: &str) -> Vec<self::alloc::string::String> {
    use self::alloc::string::ToString;
    use core::net::{IpAddr, Ipv4Addr, Ipv6Addr};

    const TUN_DNS: [IpAddr; 3] = [
        IpAddr::V4(Ipv4Addr::new(198, 18, 0, 2)),
        IpAddr::V6(Ipv6Addr::new(0xfd7a, 0x115c, 0xa1e0, 0, 0, 0, 0, 2)),
        IpAddr::V6(Ipv6Addr::new(0xfd7a, 0x115c, 0xa1e0, 1, 0, 0, 0, 2)),
    ];
    // Canonicalize before deduplication so a mapped address cannot put a
    // synthetic resolver back into the list. Format each accepted IP once.
    let mut ips = [IpAddr::V4(Ipv4Addr::UNSPECIFIED); 16];
    let mut count = 0;
    for raw in addresses.split(',').take(ips.len()) {
        let Ok(ip) = raw.parse::<IpAddr>() else {
            continue;
        };
        let ip = ip.to_canonical();
        if ip.is_loopback()
            || TUN_DNS.contains(&ip)
            || ip.is_unspecified()
            || ip.is_multicast()
            || matches!(ip, IpAddr::V6(ip) if ip.is_unicast_link_local())
            || matches!(ip, IpAddr::V4(ip) if ip.is_broadcast())
            || ips[..count].contains(&ip)
        {
            continue;
        }
        ips[count] = ip;
        count += 1;
    }
    ips[..count].iter().map(ToString::to_string).collect()
}
