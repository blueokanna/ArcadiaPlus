"""Cross-compile and stage the ARM64 HarmonyOS engine for the Flutter HAP."""

import argparse
import mmap
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
TARGET = 'aarch64-unknown-linux-ohos'
TARGET_ENV = TARGET.replace('-', '_')
LIBRARY = 'librust_lib_arcadiaplus'
EXTENSION_ABI = (
    'arcadia_ohos_start', 'arcadia_ohos_stop', 'arcadia_ohos_running',
    'arcadia_network_changed', 'arcadia_ohos_network_changed',
    'arcadia_ohos_selector', 'arcadia_ohos_query', 'arcadia_ohos_set_proxy_mode',
    'arcadia_ohos_set_protect_callback',
)


def tool(ndk, name):
    return ndk / 'llvm' / 'bin' / (name + ('.exe' if os.name == 'nt' else ''))


def find_ndk(override):
    configured = override or os.environ.get('OHOS_NDK')
    if configured:
        return Path(configured).resolve(strict=True)
    candidates = []
    if sdk := os.environ.get('DEVECO_SDK_HOME'):
        candidates.append(Path(sdk) / 'default/openharmony/native')
    if os.name == 'nt':
        candidates.extend(Path(location) for location in (
            'D:/DevEco Studio/sdk/default/openharmony/native',
            'C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/native',
        ))
        if local := os.environ.get('LOCALAPPDATA'):
            candidates.append(Path(local) / 'Huawei/Sdk/openharmony/native')
    else:
        candidates.extend(Path.home() / f'OpenHarmony/Sdk/{version}/native'
                          for version in ('latest', '12'))
        candidates.append(Path('/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/native'))
    for candidate in candidates:
        if tool(candidate, 'clang').is_file():
            return candidate.resolve()
    raise ValueError('Pass --ndk or set OHOS_NDK to the OpenHarmony native SDK directory')


def environment(ndk):
    clang, ar = (tool(ndk, name) for name in ('clang', 'llvm-ar'))
    sysroot = ndk / 'sysroot'
    if not clang.is_file() or not ar.is_file() or not sysroot.is_dir():
        raise ValueError(f'Expected Clang, llvm-ar and sysroot in {ndk}')
    flags = ['-Clink-arg=--target=aarch64-linux-ohos', f'-Clink-arg=--sysroot={sysroot}']
    flags.extend(f'--remap-path-prefix={path}={label}' for path, label in (
        (Path.home(), '/build'), (ROOT.parent, '/src'),
    ))
    # Cargo separates target and host invocations under --target. Encoded
    # Rust flags and cc-rs shell-escaped flags preserve paths with spaces.
    return dict(os.environ, **{
        f'CARGO_TARGET_{TARGET_ENV.upper()}_LINKER': str(clang),
        'CARGO_ENCODED_RUSTFLAGS': '\x1f'.join(flags),
        f'CC_{TARGET}': str(clang),
        f'AR_{TARGET}': str(ar),
        f'CFLAGS_{TARGET}': f'--target=aarch64-linux-ohos "--sysroot={sysroot.as_posix()}"',
        'CC_SHELL_ESCAPED_FLAGS': '1',
        'CARGO_TERM_COLOR': 'never',
    })


def stage(source, destination):
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as folder:
        part = Path(folder) / destination.name
        shutil.copyfile(source, part)
        part.replace(destination)
    print(destination)


def build(args):
    ndk = find_ndk(args.ndk)
    env = environment(ndk)
    targets = subprocess.check_output(['rustup', 'target', 'list', '--installed'], cwd=ROOT, text=True)
    if TARGET not in targets.splitlines():
        subprocess.run(['rustup', 'target', 'add', TARGET], cwd=ROOT, check=True)
    print(f'Compiling {TARGET} with {ndk}', flush=True)
    cmd = ['cargo']
    if args.sibling_corduit:
        cmd.extend(['--config', '.cargo/sibling-corduit.toml'])
    for config in args.cargo_config:
        cmd.extend(['--config', config])
    cmd.extend(['build', '--manifest-path', 'rust/Cargo.toml', '--target-dir', args.target_dir,
                '--target', TARGET, '--release', '--locked', '--lib'])
    subprocess.run(cmd, cwd=ROOT, env=env, check=True)
    release = args.target_dir / TARGET / 'release'
    archive, shared = (release / f'{LIBRARY}{ext}' for ext in ('.a', '.so'))
    # The NDK's llvm-nm may predate the LLVM version used by rustc. Check for
    # exact null-terminated names here. The HAP verifier checks linked exports.
    with archive.open('rb') as stream, mmap.mmap(stream.fileno(), 0, access=mmap.ACCESS_READ) as symbols:
        missing = [name for name in EXTENSION_ABI if symbols.find(name.encode('ascii') + b'\0') < 0]
        if missing:
            raise ValueError(f'HarmonyOS native archive lacks {", ".join(missing)}')
    with shared.open('rb') as stream:
        header = stream.read(20)
    if header[:7] != b'\x7fELF\x02\x01\x01' or header[16:20] != b'\x03\0\xb7\0':
        raise ValueError(f'Expected an AArch64 ELF library at {shared}')
    entry = args.stage_root / 'ohos/entry'
    stage(archive, entry / 'src/main/cpp/thirdparty/arm64-v8a' / archive.name)
    stage(shared, entry / 'libs/arm64-v8a' / shared.name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--ndk', type=Path)
    parser.add_argument('--target-dir', type=Path, default=ROOT / 'rust/target')
    parser.add_argument('--stage-root', type=Path, default=ROOT, help='stage into a prepared HAP checkout')
    parser.add_argument('--sibling-corduit', action='store_true', help='build with the local Corduit checkout')
    parser.add_argument('--cargo-config', action='append', default=[], metavar='CONFIG',
                        help='forward a per-build configuration value or TOML file to Cargo')
    args = parser.parse_args()
    args.target_dir = args.target_dir.resolve()
    args.stage_root = args.stage_root.resolve()
    try:
        build(args)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f'HarmonyOS engine build failed: {error}\n')


if __name__ == '__main__':
    main()
