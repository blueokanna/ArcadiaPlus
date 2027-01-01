use std::fs::{self, File};
use std::io;
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, Instant};

use nextjson::{NsonDeserialize, NsonSerialize};

use super::{json, replace_file};

const JOURNAL: &str = "gnome-system-proxy.json";
const KEYS: [(&str, &str); 6] = [
    ("org.gnome.system.proxy.http", "use-authentication"),
    ("org.gnome.system.proxy.http", "host"),
    ("org.gnome.system.proxy.http", "port"),
    ("org.gnome.system.proxy.https", "host"),
    ("org.gnome.system.proxy.https", "port"),
    ("org.gnome.system.proxy", "mode"),
];
type Settings = [String; KEYS.len()];

#[derive(NsonSerialize, NsonDeserialize)]
struct Lease {
    original: Settings,
    assigned: Settings,
    writing: bool,
}

impl Lease {
    fn owns(&self, settings: &Settings) -> bool {
        settings == &self.assigned
            || (self.writing
                && settings.iter().enumerate().all(|(index, value)| {
                    value == &self.original[index] || value == &self.assigned[index]
                }))
    }
}

pub(super) struct GnomeProxy {
    directory: PathBuf,
    available: bool,
    cached: Option<(Instant, bool)>,
}

impl GnomeProxy {
    pub fn supported() -> bool {
        std::env::var("XDG_CURRENT_DESKTOP").is_ok_and(|desktop| {
            desktop
                .split(':')
                .any(|part| part.eq_ignore_ascii_case("gnome"))
        })
    }

    pub fn new(directory: &Path, owns_profile_directory: bool) -> Self {
        Self {
            directory: directory.into(),
            available: owns_profile_directory && Self::supported(),
            cached: None,
        }
    }

    pub fn active(&mut self) -> Option<bool> {
        if !self.available {
            return Some(false);
        }
        if let Some((checked, active)) = self.cached
            && checked.elapsed() < Duration::from_secs(5)
        {
            return Some(active);
        }
        let active = match self.load().ok()? {
            Some(lease) => lease.owns(&read().ok()?),
            None => false,
        };
        self.cached = Some((Instant::now(), active));
        Some(active)
    }

    pub fn enable(&mut self, address: SocketAddr) -> Result<(), String> {
        if !self.available {
            return Err("GNOME proxy settings are unavailable".into());
        }
        self.restore()?;
        let original = read()?;
        let host = format!("'{}'", address.ip());
        let port = address.port().to_string();
        let mut lease = Lease {
            original,
            assigned: [
                "false".into(),
                host.clone(),
                port.clone(),
                host,
                port,
                "'manual'".into(),
            ],
            writing: true,
        };
        self.save(&lease)?;
        if read()? != lease.original {
            self.remove_journal()?;
            return Err("GNOME proxy settings changed during setup".into());
        }
        let applied = apply(&lease.original, &lease.assigned).and_then(|()| {
            lease.writing = false;
            self.save(&lease)
        });
        if let Err(error) = applied {
            return match self.restore() {
                Ok(()) => Err(error),
                Err(restore) => Err(format!("{error}. {restore}")),
            };
        }
        self.cached = Some((Instant::now(), true));
        Ok(())
    }

    pub fn restore(&mut self) -> Result<(), String> {
        self.cached = None;
        if !self.available {
            return Ok(());
        }
        let Some(mut lease) = self.load()? else {
            return Ok(());
        };
        let live = read()?;
        if lease.owns(&live) && live != lease.original {
            lease.writing = true;
            self.save(&lease)?;
            apply(&live, &lease.original)?;
        }
        self.remove_journal()
    }

    pub fn disable(&mut self) -> Result<(), String> {
        self.restore()
    }

    fn load(&self) -> Result<Option<Lease>, String> {
        match File::open(self.directory.join(JOURNAL)) {
            Ok(file) => nextjson::from_reader(json::Io(file))
                .map(Some)
                .map_err(|_| "The GNOME proxy recovery file is invalid".into()),
            Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(None),
            Err(_) => Err("Could not read the GNOME proxy recovery file".into()),
        }
    }

    fn save(&self, lease: &Lease) -> Result<(), String> {
        replace_file(&self.directory, JOURNAL, |file| json::write(file, lease))
            .map_err(|_| "Could not save the GNOME proxy recovery file".into())
    }

    fn remove_journal(&self) -> Result<(), String> {
        fs::remove_file(self.directory.join(JOURNAL))
            .map_err(|_| "Could not clear the GNOME proxy recovery file".into())
    }
}

fn read() -> Result<Settings, String> {
    let mut values = Settings::default();
    for (value, (schema, key)) in values.iter_mut().zip(KEYS) {
        *value = gsettings(&["get", schema, key])?;
    }
    Ok(values)
}

fn apply(current: &Settings, desired: &Settings) -> Result<(), String> {
    for ((current, desired), (schema, key)) in current.iter().zip(desired).zip(KEYS) {
        if current != desired {
            gsettings(&["set", schema, key, desired])?;
        }
    }
    if &read()? != desired {
        return Err("GNOME did not retain the proxy settings".into());
    }
    Ok(())
}

fn gsettings(args: &[&str]) -> Result<String, String> {
    let output = Command::new("gsettings")
        .args(args)
        .env("LC_ALL", "C")
        .output()
        .map_err(|_| "Could not run gsettings")?;
    if !output.status.success() {
        return Err(format!(
            "GNOME proxy setting {} could not be accessed",
            args[2]
        ));
    }
    Ok(String::from_utf8_lossy(&output.stdout).trim().into())
}
