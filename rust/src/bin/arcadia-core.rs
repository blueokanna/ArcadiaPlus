use std::env;
use std::error::Error;
use std::fs::File;
use std::io::{self, BufWriter, Read, Write};
use std::path::Path;
use std::process::ExitCode;

use corduit::api;
use corduit::engine::{
    Config,
    script::{ProfileScript, TrustedProfileScript},
};

const USAGE: &str = "Usage: arcadia-core --config <profile>\n       arcadia-core --check <profile>\n       arcadia-core --transform <module.wasm> <profile>\n       arcadia-core --transform-trusted <module.wasm> <profile>\n       arcadia-core --version";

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
        (Some("--check"), Some(path), None) => check(path),
        (Some("--config"), Some(path), None) => run(path),
        (Some("--transform"), Some(module), Some(profile)) => transform(module, profile, false),
        (Some("--transform-trusted"), Some(module), Some(profile)) => {
            transform(module, profile, true)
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

fn transform(module: &Path, profile: &Path, trusted: bool) -> Result<(), Box<dyn Error>> {
    let module_limit = if trusted {
        TRUSTED_MODULE_BYTES
    } else {
        MODULE_BYTES
    };
    let bytes = read_input(module, module_limit)?;
    let source = String::from_utf8(read_input(profile, PROFILE_BYTES)?)?;
    let mut output = BufWriter::new(io::stdout().lock());
    if trusted {
        let script = TrustedProfileScript::compile(&bytes)?;
        drop(bytes);
        let (profile, usage) = script.apply_metered(&source, (), |_, store| {
            store.set_limits(TRUSTED_MEMORY_BYTES, TRUSTED_TABLE_ELEMENTS, TRUSTED_FUEL);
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
        // Register shutdown before the engine can bind a port or install routes.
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

        // Corduit installs the configured log level while building the engine.
        // Initializing FFI tracing first would override it with debug tracing.
        api::start_proxy_from_file(path.to_owned())?;
        tokio::select! {
            _ = interrupt.recv() => {},
            _ = terminate.recv() => {},
        }
        api::stop_corduit()?;
        Ok(())
    })
}
