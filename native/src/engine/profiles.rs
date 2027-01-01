use std::collections::HashMap;
use std::fs::{self, File, TryLockError};
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use nextjson::{NsonDeserialize, NsonSerialize};
use rust_lib_arcadiaplus::native::download_profile;

use super::{
    ActiveProfile, Import, PROFILE_FILE, Profile, QrCandidate, Source, file_name, json,
    load_profile, replace_file,
};

const INDEX: &str = "profiles.json";
const LOCK: &str = "profiles.lock";
const REFRESH_INTERVAL: Duration = Duration::from_secs(2 * 60 * 60);
const REFRESH_RETRY: Duration = Duration::from_secs(15 * 60);

#[derive(Clone, Debug, PartialEq, Eq, NsonSerialize, NsonDeserialize)]
pub struct ProfileEntry {
    pub id: u64,
    pub name: String,
    pub bytes: usize,
    #[nextjson(default)]
    url: Option<String>,
    #[nextjson(default)]
    revision: u64,
    #[nextjson(default)]
    pub auto_refresh: bool,
    #[nextjson(default)]
    refreshed_at: u64,
}

impl ProfileEntry {
    fn new(id: u64, profile: &ActiveProfile, url: Option<String>) -> Self {
        Self {
            id,
            name: profile.info.name.clone(),
            bytes: profile.info.bytes,
            auto_refresh: url.is_some(),
            url,
            revision: 0,
            refreshed_at: unix_seconds(),
        }
    }

    pub fn subscription(&self) -> bool {
        self.url.is_some()
    }

    fn filename(&self) -> String {
        match (self.id, self.revision) {
            (0, 0) => PROFILE_FILE.into(),
            (id, 0) => format!("profile-{id}.conf"),
            (id, revision) => format!("profile-{id}-{revision}.conf"),
        }
    }
}

pub struct Catalog {
    pub selected: Option<u64>,
    pub profile: Option<Profile>,
    pub entries: Vec<ProfileEntry>,
}

#[derive(Clone, NsonSerialize, NsonDeserialize)]
struct Index {
    selected: Option<u64>,
    next_id: u64,
    entries: Vec<ProfileEntry>,
}

pub(super) struct Store {
    directory: PathBuf,
    index: Index,
    active: Option<ActiveProfile>,
    retry_after: HashMap<u64, Instant>,
    _lock: File,
}

pub(super) struct RefreshTarget {
    pub id: u64,
    pub revision: u64,
    pub url: String,
}

impl Store {
    pub fn open(directory: &Path) -> Result<Self, String> {
        fs::create_dir_all(directory).map_err(|_| "Could not open the profile directory")?;
        let lock = File::options()
            .write(true)
            .create(true)
            .truncate(false)
            .open(directory.join(LOCK))
            .map_err(|_| "Could not lock the profile library")?;
        try_lock(&lock).map_err(|error| match error {
            TryLockError::WouldBlock => "The profile library is open in another process",
            TryLockError::Error(error) => {
                log::error!("Lock the profile library: {error}");
                "Could not lock the profile library"
            }
        })?;
        let (index, active) = match File::open(directory.join(INDEX)) {
            Ok(file) => {
                let index: Index = nextjson::from_reader(json::Io(file))
                    .map_err(|_| "The saved profile index is invalid")?;
                if index.next_id == 0
                    || index.entries.iter().any(|entry| entry.id >= index.next_id)
                    || !index.entries.windows(2).all(|pair| pair[0].id < pair[1].id)
                {
                    return Err("The saved profile index is invalid".into());
                }
                let active = if let Some(id) = index.selected {
                    let entry = index
                        .entries
                        .iter()
                        .find(|entry| entry.id == id)
                        .ok_or("The selected profile is missing from its library")?;
                    Some(
                        load_profile(&directory.join(entry.filename()))?
                            .ok_or("The selected profile file is missing")?,
                    )
                } else {
                    None
                };
                (index, active)
            }
            Err(error) if error.kind() == io::ErrorKind::NotFound => {
                let active = load_profile(&directory.join(PROFILE_FILE))?;
                let entries = active
                    .iter()
                    .map(|profile| ProfileEntry::new(0, profile, None))
                    .collect();
                let index = Index {
                    next_id: 1,
                    selected: active.as_ref().map(|_| 0),
                    entries,
                };
                (index, active)
            }
            Err(_) => return Err("The saved profile index could not be opened".into()),
        };
        Ok(Self {
            directory: directory.to_owned(),
            index,
            active,
            retry_after: HashMap::new(),
            _lock: lock,
        })
    }

    pub fn active(&self) -> Option<&ActiveProfile> {
        self.active.as_ref()
    }

    pub fn catalog(&self) -> Catalog {
        Catalog {
            selected: self.index.selected,
            profile: self.active.as_ref().map(|profile| profile.info.clone()),
            entries: self.index.entries.clone(),
        }
    }

    pub fn import(&mut self, source: Source) -> Result<Option<QrCandidate>, String> {
        match source.document()? {
            Import::Profile { text, name } => self.add(name, &text, None).map(|()| None),
            Import::Qr(candidate) => Ok(Some(candidate)),
        }
    }

    pub async fn subscribe(&mut self, url: String) -> Result<(), String> {
        let url = url.trim();
        let name = subscription_name(url)?;
        let document = download_profile(url.into()).await?;
        self.add(name, &document, Some(url.into()))
    }

    pub async fn refresh(&mut self, id: u64) -> Result<(), String> {
        let position = self.entry(id)?;
        let url = self.index.entries[position]
            .url
            .clone()
            .ok_or("The saved profile has no subscription URL")?;
        let document = download_profile(url).await?;
        self.publish_refresh(position, &document)
    }

    pub fn set_auto_refresh(&mut self, id: u64, enabled: bool) -> Result<(), String> {
        let position = self.entry(id)?;
        if !self.index.entries[position].subscription() {
            return Err("The saved profile has no subscription URL".into());
        }
        let mut index = self.index.clone();
        let entry = &mut index.entries[position];
        entry.auto_refresh = enabled;
        if entry.refreshed_at == 0 {
            entry.refreshed_at = unix_seconds();
        }
        self.commit(index)?;
        self.retry_after.remove(&id);
        Ok(())
    }

    pub fn next_refresh(&self) -> Option<(u64, Duration)> {
        let now = unix_seconds();
        let monotonic = Instant::now();
        self.index
            .entries
            .iter()
            .filter(|entry| entry.auto_refresh && entry.subscription())
            .map(|entry| {
                let age = now.checked_sub(entry.refreshed_at).map(Duration::from_secs);
                let interval =
                    age.map_or(Duration::ZERO, |age| REFRESH_INTERVAL.saturating_sub(age));
                let retry = self
                    .retry_after
                    .get(&entry.id)
                    .map_or(Duration::ZERO, |when| {
                        when.saturating_duration_since(monotonic)
                    });
                (entry.id, interval.max(retry))
            })
            .min_by_key(|(_, delay)| *delay)
    }

    pub fn refresh_target(&self, id: u64) -> Option<RefreshTarget> {
        let entry = &self.index.entries[self.entry(id).ok()?];
        Some(RefreshTarget {
            id,
            revision: entry.revision,
            url: entry.url.clone()?,
        })
    }

    pub fn finish_auto_refresh(
        &mut self,
        id: u64,
        revision: u64,
        document: Result<String, String>,
    ) -> bool {
        let Ok(position) = self.entry(id) else {
            return false;
        };
        let entry = &self.index.entries[position];
        if !entry.auto_refresh || entry.revision != revision {
            return false;
        }
        match document.and_then(|text| self.publish_refresh(position, &text)) {
            Ok(()) => true,
            Err(error) => {
                self.retry_after.insert(id, Instant::now() + REFRESH_RETRY);
                log::warn!("Automatic refresh failed for profile {id}: {error}");
                false
            }
        }
    }

    fn publish_refresh(&mut self, position: usize, document: &str) -> Result<(), String> {
        let old = &self.index.entries[position];
        let id = old.id;
        let revision = old
            .revision
            .checked_add(1)
            .ok_or("Too many updates to the saved profile")?;
        let profile = ActiveProfile::parse(old.name.clone(), document)?;
        let previous_file = old.filename();
        let mut index = self.index.clone();
        let entry = &mut index.entries[position];
        entry.revision = revision;
        entry.bytes = profile.info.bytes;
        entry.refreshed_at = unix_seconds();
        let filename = entry.filename();
        self.publish(index, &filename, &profile, document)?;
        if self.index.selected == Some(id) {
            self.active = Some(profile);
        }
        self.remove_file(&previous_file);
        self.retry_after.remove(&id);
        Ok(())
    }

    fn add(&mut self, name: String, document: &str, url: Option<String>) -> Result<(), String> {
        let profile = ActiveProfile::parse(name, document)?;
        let id = self.index.next_id;
        let mut index = self.index.clone();
        index.next_id = id
            .checked_add(1)
            .ok_or("The profile index has exhausted its identifiers")?;
        index.selected = Some(id);
        let entry = ProfileEntry::new(id, &profile, url);
        let filename = entry.filename();
        index.entries.push(entry);
        self.publish(index, &filename, &profile, document)?;
        self.active = Some(profile);
        Ok(())
    }

    fn publish(
        &mut self,
        index: Index,
        filename: &str,
        profile: &ActiveProfile,
        document: &str,
    ) -> Result<(), String> {
        replace_file(&self.directory, filename, |file| {
            writeln!(file, "{}", profile.info.name)?;
            file.write_all(document.as_bytes())
        })
        .map_err(|_| "The profile could not be saved")?;
        // Persist the document before publishing an index that refers to it.
        if let Err(error) = self.commit(index) {
            self.remove_file(filename);
            return Err(error);
        }
        Ok(())
    }

    pub fn activate(&mut self, id: u64) -> Result<(), String> {
        let position = self.entry(id)?;
        if self.index.selected == Some(id) {
            return Ok(());
        }
        let profile = load_profile(&self.directory.join(self.index.entries[position].filename()))?
            .ok_or("The selected profile file is missing")?;
        let mut index = self.index.clone();
        index.selected = Some(id);
        self.commit(index)?;
        self.active = Some(profile);
        Ok(())
    }

    pub fn remove(&mut self, id: u64) -> Result<(), String> {
        let position = self.entry(id)?;
        let mut index = self.index.clone();
        let entry = index.entries.remove(position);
        let was_active = index.selected == Some(id);
        if was_active {
            index.selected = None;
        }
        // Publish the removal before unlinking the document. A crash can leave an
        // unreferenced file, but can never reassign the deleted identifier.
        self.commit(index)?;
        if was_active {
            self.active = None;
        }
        self.remove_file(&entry.filename());
        self.retry_after.remove(&id);
        Ok(())
    }

    fn remove_file(&self, filename: &str) {
        if let Err(error) = fs::remove_file(self.directory.join(filename))
            && error.kind() != io::ErrorKind::NotFound
        {
            log::warn!("Remove unreferenced local profile: {error}");
        }
    }

    fn entry(&self, id: u64) -> Result<usize, String> {
        self.index
            .entries
            .binary_search_by_key(&id, |entry| entry.id)
            .map_err(|_| "The profile is no longer in the library".into())
    }

    fn commit(&mut self, index: Index) -> Result<(), String> {
        replace_file(&self.directory, INDEX, |file| json::write(file, &index))
            .map_err(|_| "The profile index could not be saved")?;
        self.index = index;
        Ok(())
    }
}

fn unix_seconds() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}

#[cfg(not(target_os = "android"))]
fn try_lock(file: &File) -> Result<(), TryLockError> {
    file.try_lock()
}

#[cfg(target_os = "android")]
fn try_lock(file: &File) -> Result<(), TryLockError> {
    use std::os::fd::AsRawFd;

    // Android provides flock through Bionic. Rust 1.97's std does not expose it here.
    loop {
        let result = unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) };
        if result == 0 {
            return Ok(());
        }
        let error = io::Error::last_os_error();
        match error.kind() {
            io::ErrorKind::Interrupted => continue,
            io::ErrorKind::WouldBlock => return Err(TryLockError::WouldBlock),
            _ => return Err(TryLockError::Error(error)),
        }
    }
}

pub(super) fn subscription_name(url: &str) -> Result<String, String> {
    let invalid = "Enter a valid HTTP or HTTPS subscription URL";
    if url.len() > 8192
        || url
            .chars()
            .any(|value| value.is_control() || value.is_whitespace())
    {
        return Err(invalid.into());
    }
    let (scheme, rest) = url.split_once("://").ok_or(invalid)?;
    let host = rest.split(['/', '?', '#']).next().unwrap_or_default();
    if !(scheme.eq_ignore_ascii_case("http") || scheme.eq_ignore_ascii_case("https"))
        || host.is_empty()
        || host.contains(['@', '\\'])
    {
        return Err(invalid.into());
    }
    Ok(file_name(host))
}

#[cfg(all(test, feature = "desktop"))]
mod tests {
    use super::*;
    use std::io::{BufRead, BufReader};
    use std::net::TcpListener;
    use std::time::Duration;

    #[test]
    fn legacy_profile_survives_import_and_switch_after_restart() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(
            dir.path().join(PROFILE_FILE),
            "Preexisting\nmixed-port: 46836\nproxies: []\nrules:\n  - MATCH,DIRECT\n",
        )
        .unwrap();
        let new = dir.path().join("second.yaml");
        fs::write(
            &new,
            "mixed-port: 46837\nproxies: []\nrules:\n  - MATCH,DIRECT\n",
        )
        .unwrap();
        let mut store = Store::open(dir.path()).unwrap();
        assert_eq!(store.catalog().selected, Some(0));
        assert!(Store::open(dir.path()).is_err());
        store.import(Source::Path(new)).unwrap();
        assert_eq!(store.catalog().selected, Some(1));
        store.activate(0).unwrap();
        drop(store);
        let mut restored = Store::open(dir.path()).unwrap();
        assert_eq!(restored.catalog().selected, Some(0));
        assert_eq!(
            restored.active().unwrap().info.listeners[0].address.port(),
            46836
        );
        assert_eq!(restored.catalog().entries.len(), 2);
        restored.remove(1).unwrap();
        assert!(!dir.path().join("profile-1.conf").exists());
        assert!(dir.path().join(PROFILE_FILE).is_file());
    }

    #[test]
    fn subscription_refresh_keeps_the_last_valid_revision_after_restart() {
        let initial = "mixed-port: 46836\nproxies: []\nrules:\n  - MATCH,DIRECT\n";
        let updated = initial.replace("46836", "46837");
        let origin = TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!(
            "http://{}/subscription/current",
            origin.local_addr().unwrap()
        );
        let server = std::thread::spawn(move || {
            for body in [initial, &updated, "mixed-port: ["] {
                let document = format!(
                    "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                    body.len()
                );
                for (path, response) in [
                    (
                        "/subscription/current",
                        "HTTP/1.1 302 Found\r\nLocation: ../profile.yaml?plan=test#local\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                    ),
                    ("/profile.yaml?plan=test", document.as_str()),
                ] {
                    let (stream, _) = origin.accept().unwrap();
                    stream
                        .set_read_timeout(Some(Duration::from_secs(5)))
                        .unwrap();
                    let mut reader = BufReader::new(stream);
                    let mut line = String::new();
                    reader.read_line(&mut line).unwrap();
                    assert_eq!(line, format!("GET {path} HTTP/1.1\r\n"));
                    loop {
                        line.clear();
                        assert_ne!(reader.read_line(&mut line).unwrap(), 0);
                        if line == "\r\n" {
                            break;
                        }
                    }
                    reader.get_mut().write_all(response.as_bytes()).unwrap();
                }
            }
        });
        let directory = tempfile::tempdir().unwrap();
        let runtime = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();
        let mut store = Store::open(directory.path()).unwrap();
        runtime.block_on(store.subscribe(url)).unwrap();
        assert!(store.catalog().entries[0].auto_refresh);
        assert!(store.next_refresh().unwrap().1 > Duration::ZERO);
        store.index.entries[0].refreshed_at = 1;
        assert_eq!(store.next_refresh(), Some((1, Duration::ZERO)));
        let target = store.refresh_target(1).unwrap();
        let document = runtime.block_on(download_profile(target.url));
        assert!(store.finish_auto_refresh(target.id, target.revision, document));
        assert!(!store.finish_auto_refresh(target.id, target.revision, Ok(initial.into())));
        assert!(runtime.block_on(store.refresh(1)).is_err());
        store.set_auto_refresh(1, false).unwrap();
        drop(store);
        server.join().unwrap();
        let restored = Store::open(directory.path()).unwrap();
        assert_eq!(restored.catalog().selected, Some(1));
        assert_eq!(restored.next_refresh(), None);
        assert_eq!(
            restored.active().unwrap().info.listeners[0].address.port(),
            46837
        );
    }
}
