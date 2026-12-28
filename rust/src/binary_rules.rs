//! Validate staged providers before publishing their paths to the engine.

use corduit::engine::ruleset::{mrs, srs};
use std::{fs::File, io::Read, path::Path};

const MAX_BYTES: u64 = 32 * 1024 * 1024;
const MAX_ENTRIES: usize = 1 << 21;

pub(crate) fn from_file(path: &Path, behavior: &str, is_srs: bool) -> Result<u32, String> {
    let mut file = File::open(path).map_err(|e| e.to_string())?;
    let metadata = file.metadata().map_err(|e| e.to_string())?;
    if !metadata.is_file() || metadata.len() > MAX_BYTES {
        return Err("Expected a rule provider file of at most 32 MiB".into());
    }
    let mut bytes = vec![0; metadata.len() as usize];
    file.read_exact(&mut bytes).map_err(|e| e.to_string())?;
    if file.read(&mut [0]).map_err(|e| e.to_string())? != 0 {
        return Err("Rule provider size changed during validation".into());
    }
    if is_srs {
        count_srs(&bytes, behavior)
    } else {
        count_mrs(&bytes, behavior)
    }
}

pub(crate) fn count_mrs(bytes: &[u8], behavior: &str) -> Result<u32, String> {
    let rules = mrs::decode(bytes).map_err(|e| e.to_string())?;
    let [rule] = rules.as_slice() else {
        return Err("Expected one MRS domain or address set".into());
    };
    let entries = match behavior {
        "domain" => rule.domains.as_ref().map(|domains| domains.len()),
        "ipcidr" => rule.ip_cidr.as_ref().map(|ranges| ranges.range_count()),
        _ => None,
    };
    entries
        .filter(|count| *count > 0)
        .and_then(|count| u32::try_from(count).ok())
        .ok_or_else(|| format!("MRS payload has no entries for declared behavior {behavior}"))
}

pub(crate) fn count_srs(bytes: &[u8], behavior: &str) -> Result<u32, String> {
    if bytes.len() as u64 > MAX_BYTES {
        return Err("SRS exceeds the 32 MiB input limit".into());
    }
    let rules = srs::decode(bytes).map_err(|e| e.to_string())?;
    let mut count = 0_usize;
    for rule in &rules {
        let typed = !rule.invert && rule.logical.is_none() && rule.condition_count() == 1;
        let entries = match behavior {
            "classical" => Some(1),
            "domain" if typed => rule.domains.as_ref().map(|set| set.len()),
            "ipcidr" if typed => rule.ip_cidr.as_ref().map(|set| set.range_count()),
            _ => None,
        }
        .ok_or_else(|| {
            "SRS conditions differ from the declared behavior. Use classical for compound rules"
                .to_string()
        })?;
        count = count
            .checked_add(entries)
            .filter(|n| *n <= MAX_ENTRIES)
            .ok_or_else(|| "SRS entry count exceeds the provider limit".to_string())?;
    }
    if count == 0 {
        return Err("Empty SRS rule set".into());
    }
    Ok(count as u32)
}
