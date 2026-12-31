"""Derive the native export contract from the checked-in Calivene bindings."""

from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[1]
SYMBOL = r'\bcalivene_gen_arcadiaplus_\w+\b'
REQUIRED = {'calivene_gen_arcadiaplus_wire__crate__api__' + name for name in (
    'core_heap_bytes', 'profile_scripts_available', 'transform_profile', 'generate_age_key',
    'preview_qx_resources', 'speed_proxy_tags', 'SpeedProbe_new', 'SpeedProbe_measure',
    'SpeedProbe_cancel', 'validate_binary_rules_file',
)}


def checked_exports(dart, io, rust):
    def field(source, pattern):
        values = re.findall(pattern, source)
        if len(values) != 1:
            raise ValueError('Missing or ambiguous Calivene binding metadata')
        return values[0]

    dart_version = field(dart, r"get codegenVersion\s*=>\s*'([^']+)'")
    rust_version = field(rust, r'CALIVENE_CODEGEN_VERSION:\s*&str\s*=\s*"([^"]+)"')
    dart_hash = field(dart, r'get rustContentHash\s*=>\s*(-?\d+)')
    rust_hash = field(rust, r'CALIVENE_CODEGEN_CONTENT_HASH:\s*i32\s*=\s*(-?\d+)')
    if (dart_version, dart_hash) != (rust_version, rust_hash):
        raise ValueError('Calivene version or content hash differs between Dart and Rust')
    symbols = set(re.findall(SYMBOL, io))
    native = set(re.findall(SYMBOL, rust))
    if missing := REQUIRED - symbols:
        raise ValueError(f'Missing required Calivene bindings {sorted(missing)}')
    if native != symbols:
        raise ValueError(f'Calivene exports differ between Dart and Rust {sorted(native ^ symbols)}')
    return symbols


def required_exports():
    return checked_exports(*(path.read_text(encoding='utf-8') for path in (
        ROOT / 'lib/src/rust/calivene_generated.dart',
        ROOT / 'lib/src/rust/calivene_generated.io.dart',
        ROOT / 'rust/src/calivene_generated.rs',
    )))
