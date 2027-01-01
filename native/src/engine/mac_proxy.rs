use std::fs::{self, File};
use std::io::{self, Write};
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::ptr::{null, null_mut};
use std::time::{Duration, Instant};

use core_foundation::array::CFArray;
use core_foundation::base::{CFEqual, CFRelease, CFType, TCFType};
use core_foundation::data::CFData;
use core_foundation::dictionary::{
    CFDictionary, CFDictionaryCreateMutableCopy, CFMutableDictionary,
};
use core_foundation::number::CFNumber;
use core_foundation::propertylist::{
    CFPropertyList, create_data, create_with_data, kCFPropertyListBinaryFormat_v1_0,
    kCFPropertyListImmutable,
};
use core_foundation::string::CFString;
use nextjson::{NsonDeserialize, NsonSerialize};
use security_framework_sys::authorization::{
    AuthorizationCreate, AuthorizationFree, AuthorizationRef,
};
use system_configuration_sys::network_configuration::{
    SCNetworkProtocolGetConfiguration, SCNetworkProtocolGetEnabled, SCNetworkProtocolRef,
    SCNetworkProtocolSetConfiguration, SCNetworkProtocolSetEnabled, SCNetworkServiceCopy,
    SCNetworkServiceCopyProtocol, SCNetworkServiceGetEnabled, SCNetworkServiceGetServiceID,
    SCNetworkServiceRef, SCNetworkSetCopyCurrent, SCNetworkSetCopyServices,
};
use system_configuration_sys::preferences::{
    SCPreferencesApplyChanges, SCPreferencesCommitChanges, SCPreferencesCreate,
    SCPreferencesCreateWithAuthorization, SCPreferencesLock, SCPreferencesRef, SCPreferencesUnlock,
};

use super::{json, replace_file};

const JOURNAL: &str = "mac-system-proxy.json";
const MAX_JOURNAL: u64 = 2 * 1024 * 1024;
type Settings = CFDictionary<CFString, CFType>;

#[derive(NsonSerialize, NsonDeserialize)]
struct ServiceLease {
    id: String,
    original: Option<Vec<u8>>,
    original_enabled: bool,
    assigned: Vec<u8>,
}

pub(super) struct MacProxy {
    directory: PathBuf,
    available: bool,
    cached: Option<(Instant, bool)>,
    authorization: Option<Authorization>,
}

impl MacProxy {
    pub fn supported() -> bool {
        true
    }

    pub fn new(directory: &Path, owns_profile_directory: bool) -> Self {
        Self {
            directory: directory.into(),
            available: owns_profile_directory,
            cached: None,
            authorization: None,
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
        let mut active = false;
        if let Some(leases) = self.load().ok()? {
            let preferences = Preferences::open(false, None).ok()?;
            for lease in leases {
                if let Some(protocol) = preferences.protocol(&lease.id)
                    && protocol.matches(&lease.assigned).ok()?
                {
                    active = true;
                    break;
                }
            }
        }
        self.cached = Some((Instant::now(), active));
        Some(active)
    }

    pub fn enable(&mut self, address: SocketAddr) -> Result<(), String> {
        if !self.available {
            return Err("macOS proxy settings are unavailable".into());
        }
        self.authorize()?;
        self.restore()?;
        if let Err(error) = self.install(address) {
            return match self.restore() {
                Ok(()) => Err(error),
                Err(restore) => Err(format!("{error}. {restore}")),
            };
        }
        self.cached = Some((Instant::now(), true));
        Ok(())
    }

    fn install(&self, address: SocketAddr) -> Result<(), String> {
        let preferences = Preferences::open(true, self.authorization.as_ref())?;
        let services = preferences.services()?;
        let host = CFString::new(&address.ip().to_string()).into_CFType();
        let port = CFNumber::from(i64::from(address.port())).into_CFType();
        let enabled = CFNumber::from(1).into_CFType();
        let disabled = CFNumber::from(0).into_CFType();
        let mut leases = Vec::new();
        for service in services.iter() {
            let service = *service as SCNetworkServiceRef;
            if unsafe { SCNetworkServiceGetEnabled(service) } == 0 {
                continue;
            }
            let Some(proxy) = Protocol::from_service(service) else {
                continue;
            };
            let identifier = unsafe { SCNetworkServiceGetServiceID(service) };
            if identifier.is_null() {
                continue;
            }
            let id = unsafe { CFString::wrap_under_get_rule(identifier) }.to_string();
            let original = proxy.settings();
            let original_enabled = proxy.enabled();
            let mut settings = if let Some(original) = &original {
                let copy = unsafe {
                    CFDictionaryCreateMutableCopy(null(), 0, original.as_concrete_TypeRef())
                };
                if copy.is_null() {
                    return Err("Could not copy the macOS proxy settings".into());
                }
                unsafe { CFMutableDictionary::<CFString, CFType>::wrap_under_create_rule(copy) }
            } else {
                CFMutableDictionary::new()
            };
            for (key, value) in [
                ("HTTPEnable", &enabled),
                ("HTTPProxy", &host),
                ("HTTPPort", &port),
                ("HTTPSEnable", &enabled),
                ("HTTPSProxy", &host),
                ("HTTPSPort", &port),
                ("ProxyAutoConfigEnable", &disabled),
                ("ProxyAutoDiscoveryEnable", &disabled),
            ] {
                settings.set(CFString::new(key), value.clone());
            }
            let assigned = settings.to_immutable();
            if !original_enabled
                || !original
                    .as_ref()
                    .is_some_and(|original| equal(original, &assigned))
            {
                leases.push(ServiceLease {
                    id,
                    original: original.as_ref().map(serialize).transpose()?,
                    original_enabled,
                    assigned: serialize(&assigned)?,
                });
                proxy.stage(Some(&assigned), true)?;
            }
        }
        if leases.is_empty() {
            return Err("No macOS network service has proxy settings to update".into());
        }
        let journal = nextjson::to_string(&leases)
            .map_err(|_| "Could not encode the macOS proxy recovery file")?;
        if journal.len() as u64 > MAX_JOURNAL {
            return Err("The macOS proxy recovery file exceeds the size limit".into());
        }
        replace_file(&self.directory, JOURNAL, |file| {
            file.write_all(journal.as_bytes())
        })
        .map_err(|_| "Could not save the macOS proxy recovery file")?;
        preferences.commit()
    }

    pub fn restore(&mut self) -> Result<(), String> {
        self.cached = None;
        if !self.available {
            return Ok(());
        }
        let Some(leases) = self.load()? else {
            return Ok(());
        };
        let preferences = Preferences::open(true, self.authorization.as_ref())?;
        let mut staged = false;
        for lease in leases {
            if let Some(protocol) = preferences.protocol(&lease.id)
                && protocol.matches(&lease.assigned)?
            {
                let original = lease.original.as_deref().map(deserialize).transpose()?;
                protocol.stage(original.as_ref(), lease.original_enabled)?;
                staged = true;
            }
        }
        if staged {
            preferences.commit()?;
        }
        fs::remove_file(self.directory.join(JOURNAL))
            .map_err(|_| "Could not clear the macOS proxy recovery file".into())
    }

    pub fn disable(&mut self) -> Result<(), String> {
        if self.available && self.directory.join(JOURNAL).is_file() {
            self.authorize()?;
        }
        self.restore()
    }

    fn authorize(&mut self) -> Result<(), String> {
        if self.authorization.is_none() {
            let mut raw = null_mut();
            if unsafe { AuthorizationCreate(null(), null(), 0, &mut raw) } != 0 || raw.is_null() {
                return Err("Could not open a macOS network authorization session".into());
            }
            self.authorization = Some(Authorization(raw));
        }
        Ok(())
    }

    fn load(&self) -> Result<Option<Vec<ServiceLease>>, String> {
        match File::open(self.directory.join(JOURNAL)) {
            Ok(file) => {
                if file
                    .metadata()
                    .map_err(|_| "Could not read the macOS proxy recovery file")?
                    .len()
                    > MAX_JOURNAL
                {
                    return Err("The macOS proxy recovery file exceeds the size limit".into());
                }
                nextjson::from_reader(json::Io(file))
                    .map(Some)
                    .map_err(|_| "The macOS proxy recovery file is invalid".into())
            }
            Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(None),
            Err(_) => Err("Could not read the macOS proxy recovery file".into()),
        }
    }
}

struct Authorization(AuthorizationRef);

impl Drop for Authorization {
    fn drop(&mut self) {
        unsafe { AuthorizationFree(self.0, 0) };
    }
}

struct Preferences {
    raw: SCPreferencesRef,
    locked: bool,
}

impl Preferences {
    fn open(write: bool, authorization: Option<&Authorization>) -> Result<Self, String> {
        let name = CFString::new("ArcadiaPro");
        let raw = unsafe {
            match authorization {
                Some(authorization) => SCPreferencesCreateWithAuthorization(
                    null(),
                    name.as_concrete_TypeRef(),
                    null(),
                    authorization.0.cast_const(),
                ),
                None => SCPreferencesCreate(null(), name.as_concrete_TypeRef(), null()),
            }
        };
        if raw.is_null() {
            return Err("Could not open macOS network preferences".into());
        }
        let mut preferences = Self { raw, locked: false };
        if write {
            preferences.locked = unsafe { SCPreferencesLock(raw, 0) } != 0;
            if !preferences.locked {
                return Err("Could not lock macOS network preferences".into());
            }
        }
        Ok(preferences)
    }

    fn services(&self) -> Result<CFArray<*const std::ffi::c_void>, String> {
        let set = unsafe { SCNetworkSetCopyCurrent(self.raw) };
        if set.is_null() {
            return Err("macOS has no active network location".into());
        }
        let services = unsafe {
            let services = SCNetworkSetCopyServices(set);
            CFRelease(set.cast());
            services
        };
        if services.is_null() {
            return Err("Could not list the macOS network services".into());
        }
        Ok(unsafe { CFArray::wrap_under_create_rule(services) })
    }

    fn protocol(&self, id: &str) -> Option<Protocol> {
        let id = CFString::new(id);
        let service = unsafe { SCNetworkServiceCopy(self.raw, id.as_concrete_TypeRef()) };
        if service.is_null() {
            return None;
        }
        let protocol = Protocol::from_service(service);
        unsafe { CFRelease(service.cast()) };
        protocol
    }

    fn commit(&self) -> Result<(), String> {
        if unsafe { SCPreferencesCommitChanges(self.raw) } == 0 {
            return Err("macOS could not save the system proxy settings".into());
        }
        if unsafe { SCPreferencesApplyChanges(self.raw) } == 0 {
            return Err("macOS could not apply the system proxy settings".into());
        }
        Ok(())
    }
}

impl Drop for Preferences {
    fn drop(&mut self) {
        unsafe {
            if self.locked {
                SCPreferencesUnlock(self.raw);
            }
            CFRelease(self.raw);
        }
    }
}

struct Protocol(SCNetworkProtocolRef);

impl Protocol {
    fn from_service(service: SCNetworkServiceRef) -> Option<Self> {
        let kind = CFString::new("Proxies");
        let raw = unsafe { SCNetworkServiceCopyProtocol(service, kind.as_concrete_TypeRef()) };
        (!raw.is_null()).then(|| Self(raw))
    }

    fn settings(&self) -> Option<Settings> {
        let raw = unsafe { SCNetworkProtocolGetConfiguration(self.0) };
        (!raw.is_null()).then(|| unsafe { Settings::wrap_under_get_rule(raw) })
    }

    fn enabled(&self) -> bool {
        unsafe { SCNetworkProtocolGetEnabled(self.0) != 0 }
    }

    fn matches(&self, assigned: &[u8]) -> Result<bool, String> {
        let expected = deserialize(assigned)?;
        Ok(self.enabled() && self.settings().is_some_and(|live| equal(&live, &expected)))
    }

    fn stage(&self, settings: Option<&Settings>, enabled: bool) -> Result<(), String> {
        let settings = settings.map_or(null(), TCFType::as_concrete_TypeRef);
        if unsafe { SCNetworkProtocolSetConfiguration(self.0, settings) } == 0
            || (self.enabled() != enabled
                && unsafe { SCNetworkProtocolSetEnabled(self.0, enabled.into()) } == 0)
        {
            Err("Could not update the macOS network service".into())
        } else {
            Ok(())
        }
    }
}

impl Drop for Protocol {
    fn drop(&mut self) {
        unsafe { CFRelease(self.0.cast()) };
    }
}

fn equal(first: &Settings, second: &Settings) -> bool {
    unsafe { CFEqual(first.as_CFTypeRef(), second.as_CFTypeRef()) != 0 }
}

fn serialize(settings: &Settings) -> Result<Vec<u8>, String> {
    create_data(settings.as_CFTypeRef(), kCFPropertyListBinaryFormat_v1_0)
        .map(|data| data.bytes().to_vec())
        .map_err(|_| "Could not encode the macOS proxy settings".into())
}

fn deserialize(data: &[u8]) -> Result<Settings, String> {
    let (raw, _) = create_with_data(CFData::from_buffer(data), kCFPropertyListImmutable)
        .map_err(|_| "Could not decode the macOS proxy settings")?;
    let property = unsafe { CFPropertyList::wrap_under_create_rule(raw) };
    let settings = property
        .downcast::<CFDictionary>()
        .ok_or("Invalid macOS proxy settings")?;
    Ok(unsafe { Settings::wrap_under_get_rule(settings.as_concrete_TypeRef()) })
}
