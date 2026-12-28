"""Build the Rust QuickJS guest with Python 3.12+, Rust wasm32-unknown-unknown, Clang and wasm-ld."""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request

HERE = Path(__file__).resolve().parent
ASSETS = HERE.parents[1] / 'assets'
SDK = 'https://github.com/WebAssembly/wasi-sdk/releases/download/wasi-sdk-25/'
sys.path.insert(0, str(HERE.parent))
from check_profile_assets import check_guest  # noqa: E402


def verify_digest(path, expected):
    with path.open('rb') as stream:
        if hashlib.file_digest(stream, 'sha256').hexdigest() != expected:
            raise ValueError(f'Invalid checksum for {path}')


def unpack(cache, dest, url, digest):
    archive = cache / url.split('/')[-1]
    if archive.exists():
        verify_digest(archive, digest)
    else:
        with tempfile.TemporaryDirectory(dir=cache) as download:
            part = Path(download) / archive.name
            with urllib.request.urlopen(url, timeout=120) as response, part.open('wb') as out:
                shutil.copyfileobj(response, out)
            verify_digest(part, digest)
            part.replace(archive)
    with tarfile.open(archive) as package:
        package.extractall(dest, members=(item for item in package if item.isfile()), filter='data')


def build(cache, tmp, output):
    cache.mkdir(exist_ok=True, parents=True)
    unpack(cache, tmp, SDK + 'wasi-sysroot-25.0.tar.gz',
           'd09c62c18efcddffe4b2fdd8c5830109cc8e36130cdbc9acdc0bd1b204c942bb')
    unpack(cache, tmp, SDK + 'libclang_rt.builtins-wasm32-wasi-25.0.tar.gz',
           '13aca55665321200b9659b292615adf5110ace9e891ab94511badd970553ca18')
    unpack(cache, tmp, 'https://static.crates.io/crates/rquickjs-sys/rquickjs-sys-0.15.0.crate',
           'a0204d8d85764c3e52c58764a91cfcd962d4f3eeb7cba6f37f570e86d4c3a940')
    quickjs = tmp / 'rquickjs-sys-0.15.0'
    src = quickjs / 'quickjs'
    guest = tmp / 'libprofile_guest.a'
    subprocess.run([
        'rustc', '--edition=2024', '--target=wasm32-unknown-unknown', '--crate-type=staticlib',
        '-C', 'panic=abort', '-C', 'opt-level=z', '-C', 'codegen-units=1',
        '-C', 'target-feature=-reference-types,-multivalue',
        '--remap-path-prefix', f'{tmp}=/quickjs-build',
        HERE / 'guest.rs', '-o', guest,
    ], check=True, env=dict(os.environ, QUICKJS_BINDINGS_SRC=str(quickjs / 'src')))
    wasm = tmp / 'profile-js.wasm'
    wrapped = ['clock_time_get', 'random_get', 'fd_close', 'fd_fdstat_get', 'fd_seek', 'fd_write']
    subprocess.run([
        'clang', '--target=wasm32-wasi', f'--sysroot={tmp / "wasi-sysroot-25.0"}',
        '-std=c11', '-Oz', '-DNDEBUG', '-D_GNU_SOURCE', '-D_WASI_EMULATED_PROCESS_CLOCKS',
        '-D_WASI_EMULATED_SIGNAL', '-nostdlib', '-I', src,
        *(src / f'{unit}.c' for unit in ['dtoa', 'libregexp', 'libunicode', 'quickjs']),
        '-Wl,--no-entry,--strip-all,--export=alloc,--export=transform,-z,stack-size=1048576',
        *(f'-Wl,--wrap=__wasi_{symbol}' for symbol in wrapped),
        guest, '-lc', '-lwasi-emulated-process-clocks', '-lwasi-emulated-signal',
        tmp / 'libclang_rt.builtins-wasm32-wasi-25.0/libclang_rt.builtins-wasm32.a', '-o', wasm,
    ], check=True)
    check_guest(wasm.read_bytes())
    output.mkdir(exist_ok=True, parents=True)
    shutil.copyfile(wasm, output / wasm.name)
    notice = (src / 'LICENSE').read_text(encoding='utf-8')
    (output / 'QuickJS-LICENSE.txt').write_text(
        '\n'.join(line.rstrip() for line in notice.splitlines()) + '\n', encoding='utf-8', newline='\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cache', type=Path, default=HERE.parents[1] / '.build/quickjs')
    parser.add_argument('--output-dir', type=Path, default=ASSETS)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as folder:
        build(args.cache, Path(folder), args.output_dir)
