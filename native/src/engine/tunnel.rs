use rust_lib_arcadiaplus::{self as core, TunStatus};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Tunnel {
    #[default]
    Off,
    Active,
    NeedsCleanup,
}

impl Tunnel {
    pub const SUPPORTED: bool = cfg!(any(
        windows,
        target_os = "macos",
        all(target_os = "linux", not(target_env = "ohos"))
    ));

    pub async fn read() -> Result<Self, String> {
        let status = core::get_tun_status().await?;
        Ok(if status.enabled && status.error.is_none() {
            Self::Active
        } else if status.interface_name.is_some() {
            Self::NeedsCleanup
        } else {
            Self::Off
        })
    }

    pub async fn change(enable: bool) -> Result<(), String> {
        if !Self::SUPPORTED {
            return Err("TUN mode is unavailable on this platform".into());
        }
        match (Self::read().await?, enable) {
            (Self::Off, false) | (Self::Active, true) => Ok(()),
            (Self::NeedsCleanup, true) => Err("Disconnect the existing TUN adapter first".into()),
            (_, true) => enable_tunnel().await,
            (_, false) => disable_tunnel().await,
        }
    }
}

async fn enable_tunnel() -> Result<(), String> {
    if !core::is_proxy_running().await? {
        return Err("Start the local proxy before enabling TUN mode".into());
    }
    #[cfg(windows)]
    {
        if !core::native::is_process_elevated().await? {
            return Err("Run ArcadiaPro as administrator to enable TUN mode".into());
        }
        if !core::is_wintun_available().await {
            return Err("The Windows TUN adapter is unavailable".into());
        }
    }
    let mode = super::read_mode()
        .await
        .ok_or("Could not read the routing mode")?;
    let mode = match mode {
        1 => "global",
        2 => "direct",
        _ => "rule",
    };
    let status = core::enable_tun_mode_with_mode(mode.into()).await?;
    check_status(status, true)
}

async fn disable_tunnel() -> Result<(), String> {
    #[cfg(not(windows))]
    let mode = core::get_proxy_mode().await?;
    check_status(core::disable_tun_mode().await?, false)?;
    // Unix restores the mode captured at startup. Keep live routing changes
    // applied to the listeners after the system routes are restored.
    #[cfg(not(windows))]
    if core::get_proxy_mode().await? != mode {
        core::set_proxy_mode(mode).await?;
    }
    Ok(())
}

fn check_status(status: TunStatus, enabled: bool) -> Result<(), String> {
    if let Some(error) = status.error {
        return Err(error);
    }
    if status.enabled != enabled || (!enabled && status.interface_name.is_some()) {
        return Err("The TUN adapter did not reach the requested state".into());
    }
    Ok(())
}
