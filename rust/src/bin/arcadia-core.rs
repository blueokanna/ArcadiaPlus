use std::env;
use std::error::Error;
use std::fs::File;
use std::io::{self, BufWriter, Read, Write};
use std::path::Path;
use std::process::ExitCode;

use corduit::api;
use corduit::engine::{
    Config,
    script::{ProfileScript, ScriptError, TrustedProfileScript},
};

const USAGE: &str = "Usage: arcadia-core --config <profile>
       arcadia-core --check <profile>
       arcadia-core --rules-copy <rules> <profile>
       arcadia-core --module-copy <module> <profile>
       arcadia-core --transform <module.wasm|policy.js> <profile>
       arcadia-core --transform-trusted <reviewed.wasm|policy.js> <profile>
       arcadia-core --transform-unbounded <reviewed.wasm|policy.js> <profile>
       arcadia-core --version
Copy commands require Corduit 0.5.0 and emit a private JSON report with the merged profile.
They do not fetch resources, run scripts or enable HTTPS inspection.
JavaScript uses the embedded QuickJS WASM guest and requires a JSON profile.
Unbounded execution has no fuel or memory budget. Run only reviewed code in a disposable process.";

#[derive(Clone, Copy, PartialEq, Eq)]
enum Policy {
    Standard,
    Trusted,
    Unbounded,
}

const PROFILE_BYTES: u64 = 16 * 1024 * 1024;
const MODULE_BYTES: u64 = 4 * 1024 * 1024;
const TRUSTED_MODULE_BYTES: u64 = 16 * 1024 * 1024;
const TRUSTED_MEMORY_BYTES: usize = 256 * 1024 * 1024;
const TRUSTED_TABLE_ELEMENTS: usize = 262_144;
const TRUSTED_FUEL: u64 = 2_400_000_000;

fn main() -> ExitCode {
    let mut args = env::args_os().skip(1);
    let command = args.next();
    let first = args.next();
    let second = args.next();
    if args.next().is_some() {
        eprintln!("{USAGE}");
        return ExitCode::from(2);
    }
    let result = match (
        command.as_deref().and_then(|arg| arg.to_str()),
        first.as_deref().map(Path::new),
        second.as_deref().map(Path::new),
    ) {
        (Some("--help" | "-h"), None, None) => {
            println!("{USAGE}");
            return ExitCode::SUCCESS;
        }
        (Some("--version" | "-V"), None, None) => {
            println!(
                "arcadia-core {} ({})",
                env!("CARGO_PKG_VERSION"),
                api::get_version()
            );
            return ExitCode::SUCCESS;
        }
        (Some("--reviewed-stdio-v1"), None, None) => return reviewed_stdio(),
        (Some("--check"), Some(path), None) => check(path),
        (Some("--config"), Some(path), None) => run(path),
        (Some("--rules-copy"), Some(rules), Some(profile)) => copy_profile(rules, profile, false),
        (Some("--module-copy"), Some(module), Some(profile)) => copy_profile(module, profile, true),
        (Some("--transform"), Some(module), Some(profile)) => {
            transform(module, profile, Policy::Standard)
        }
        (Some("--transform-trusted"), Some(module), Some(profile)) => {
            transform(module, profile, Policy::Trusted)
        }
        (Some("--transform-unbounded"), Some(module), Some(profile)) => {
            transform(module, profile, Policy::Unbounded)
        }
        _ => {
            eprintln!("{USAGE}");
            return ExitCode::from(2);
        }
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("arcadia-core: {error}");
            ExitCode::FAILURE
        }
    }
}

/// Local desktop profile editor entry point. The framed request and result
/// travel over pipes; stdout never contains diagnostic text.
fn reviewed_stdio() -> ExitCode {
    let (module, source) = {
        fn read_request(mut input: impl Read) -> io::Result<(Vec<u8>, String)> {
            let mut header = [0; 8];
            input.read_exact(&mut header)?;
            let [module, text] = [0, 4]
                .map(|offset| u32::from_le_bytes(header[offset..offset + 4].try_into().unwrap()));
            if module == 0
                || u64::from(module) > TRUSTED_MODULE_BYTES
                || text == 0
                || u64::from(text) > PROFILE_BYTES
            {
                return Err(io::ErrorKind::InvalidData.into());
            }
            let mut bytes = vec![0; module as usize];
            input.read_exact(&mut bytes)?;
            let mut source = vec![0; text as usize];
            input.read_exact(&mut source)?;
            let source = String::from_utf8(source).map_err(|_| io::ErrorKind::InvalidData)?;
            Ok((bytes, source))
        }

        let Ok(request) = read_request(io::stdin().lock()) else {
            return ExitCode::from(2);
        };
        request
    };

    if std::thread::Builder::new()
        .spawn(|| {
            let _ = io::stdin().read_exact(&mut [0]);
            std::process::exit(3);
        })
        .is_err()
    {
        return ExitCode::FAILURE;
    }
    match TrustedProfileScript::compile(&module).and_then(|script| {
        drop(module);
        script.apply_json(&source, (), |_, _| Ok(()))
    }) {
        Ok(text) if text.len() as u64 <= PROFILE_BYTES => {
            let mut output = io::stdout().lock();
            match output
                .write_all(text.as_bytes())
                .and_then(|_| output.flush())
            {
                Ok(()) => ExitCode::SUCCESS,
                Err(_) => ExitCode::FAILURE,
            }
        }
        Ok(_) | Err(ScriptError::Output) => ExitCode::from(4),
        Err(ScriptError::Execution) => ExitCode::from(5),
        Err(_) => ExitCode::FAILURE,
    }
}

fn read_input(path: &Path, limit: u64) -> io::Result<Vec<u8>> {
    let input = File::open(path)?;
    let metadata = input.metadata()?;
    if !metadata.is_file() || metadata.len() > limit {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            format!("expected a regular file of at most {limit} bytes"),
        ));
    }
    let mut bytes = Vec::with_capacity(metadata.len() as usize);
    input.take(limit + 1).read_to_end(&mut bytes)?;
    if bytes.len() as u64 > limit {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "file grew beyond its size limit",
        ));
    }
    Ok(bytes)
}

fn copy_profile(input: &Path, profile: &Path, module: bool) -> Result<(), Box<dyn Error>> {
    use std::ffi::{CStr, CString};

    if !corduit::rpc::CORDUIT_METHODS.contains(&"profile_copy") {
        return Err("Profile copy requires Corduit 0.5.0 or later".into());
    }

    let request = {
        let source = String::from_utf8(read_input(profile, PROFILE_BYTES)?)?;
        let text = String::from_utf8(read_input(input, 2 << 20)?)?;
        let args = nextjson::json!({"source": source, "text": text, "module": module});
        CString::new(nextjson::to_string(&args).map_err(|_| "Could not encode profile copy")?)?
    };
    let mut output = BufWriter::new(io::stdout().lock());
    let write = unsafe {
        let response = corduit::ffi::corduit_call(c"profile_copy".as_ptr(), request.as_ptr());
        let result = (response.code == 0 && !response.data.is_null())
            .then(|| output.write_all(CStr::from_ptr(response.data).to_bytes()));
        corduit::ffi::corduit_string_free(response.data);
        result
    };
    write.ok_or("Profile copy failed. Check the source, module syntax and rule targets")??;
    writeln!(output)?;
    output.flush()?;
    Ok(())
}

fn javascript_request(path: &Path, profile: &str) -> Result<String, Box<dyn Error>> {
    use std::fmt::Write as _;
    use std::time::{SystemTime, UNIX_EPOCH};

    let source = String::from_utf8(read_input(path, 1 << 20)?)?;
    let source = source.trim_start_matches('\u{feff}');
    let profile = profile.trim_start_matches('\u{feff}').trim();

    if source.trim().is_empty()
        || !profile.starts_with('{')
        || !nextjson::from_str::<nextjson::Value>(profile).is_ok_and(|v| v.is_object())
    {
        return Err("Expected main(config) and a JSON profile object".into());
    }
    let now = u64::try_from(SystemTime::now().duration_since(UNIX_EPOCH)?.as_nanos())?;
    let mut entropy = [0; 96];
    getrandom::fill(&mut entropy).map_err(|_| "Could not obtain system entropy")?;
    let mut seed = format!("{now:016x}");
    for byte in entropy {
        write!(&mut seed, "{byte:02x}")?;
    }
    let code = nextjson::to_string(source).map_err(|_| "Invalid script")?;
    let request = format!(r#"{{"args":["{seed}",{code},{profile}]}}"#);
    if request.len() > PROFILE_BYTES as usize {
        return Err("The combined script and profile exceed 16 MiB".into());
    }
    Ok(request)
}

fn transform(module: &Path, profile: &Path, policy: Policy) -> Result<(), Box<dyn Error>> {
    let module_limit = match policy {
        Policy::Standard => MODULE_BYTES,
        Policy::Trusted => TRUSTED_MODULE_BYTES,
        Policy::Unbounded => (isize::MAX as u64).min(u32::MAX.into()),
    };
    let source = String::from_utf8(read_input(profile, PROFILE_BYTES)?)?;
    let (bytes, source) = if module
        .extension()
        .is_some_and(|ext| ext.eq_ignore_ascii_case("js"))
    {
        let guest = include_bytes!("../../../assets/profile-js.wasm");
        (
            std::borrow::Cow::Borrowed(guest.as_slice()),
            javascript_request(module, &source)?,
        )
    } else {
        (
            std::borrow::Cow::Owned(read_input(module, module_limit)?),
            source,
        )
    };
    let mut output = BufWriter::new(io::stdout().lock());
    if policy != Policy::Standard {
        let script = TrustedProfileScript::compile(&bytes)?;
        drop(bytes);
        let (profile, usage) = script.apply_metered(&source, (), |_, store| {
            if policy == Policy::Trusted {
                store.set_limits(TRUSTED_MEMORY_BYTES, TRUSTED_TABLE_ELEMENTS, TRUSTED_FUEL);
            }
            Ok(())
        })?;
        let document = nextjson::to_string(&profile)
            .map_err(|error| io::Error::new(io::ErrorKind::InvalidData, error.to_string()))?;
        if document.len() as u64 >= PROFILE_BYTES {
            return Err("Transformed native profile exceeds the 16 MiB limit".into());
        }
        output.write_all(document.as_bytes())?;
        eprintln!(
            "WASM fuel={} linear_memory_bytes={} input_bytes={} output_bytes={}",
            usage.fuel, usage.linear_memory_bytes, usage.input_bytes, usage.output_bytes
        );
    } else {
        let script = ProfileScript::compile(&bytes)?;
        drop(bytes);
        let document = script.apply_json(&source)?;
        output.write_all(document.as_bytes())?;
    }
    writeln!(output)?;
    output.flush()?;
    Ok(())
}

fn check(path: &Path) -> Result<(), Box<dyn Error>> {
    Config::import_file(path)?;
    println!("Profile is valid");
    Ok(())
}

fn run(path: &Path) -> Result<(), Box<dyn Error>> {
    let path = path.to_str().ok_or("Profile path must be valid UTF-8")?;
    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_io()
        .build()?;
    runtime.block_on(async {
        #[cfg(unix)]
        let (mut interrupt, mut terminate) = {
            use tokio::signal::unix::{SignalKind, signal};
            (
                signal(SignalKind::interrupt())?,
                signal(SignalKind::terminate())?,
            )
        };
        #[cfg(windows)]
        let (mut interrupt, mut terminate) = {
            use tokio::signal::windows::{ctrl_break, ctrl_c};
            (ctrl_c()?, ctrl_break()?)
        };

        api::start_proxy_from_file(path.to_owned())?;
        tokio::select! {
            _ = interrupt.recv() => {},
            _ = terminate.recv() => {},
        }
        api::stop_corduit()?;
        Ok(())
    })
}
