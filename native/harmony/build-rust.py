"""Build the native HarmonyOS archive for the XComponent host."""

import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

APP = Path(__file__).resolve().parent
ROOT = APP.parents[1]
TARGET = "aarch64-unknown-linux-ohos"


def find_ndk(override):
    if configured := override or os.environ.get("OHOS_NDK"):
        return Path(configured).resolve(strict=True)
    if sdk := os.environ.get("DEVECO_SDK_HOME"):
        return (Path(sdk) / "default" / "openharmony" / "native").resolve(strict=True)
    locations = [Path("/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/native")]
    if os.name == "nt":
        locations.extend(Path(path) for path in (
            "D:/DevEco Studio/sdk/default/openharmony/native",
            "C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/native",
        ))
    for path in locations:
        if (path / "sysroot").is_dir():
            return path
    raise ValueError("Set DEVECO_SDK_HOME or pass --ndk with the OpenHarmony native SDK directory")


def environment(ndk):
    executable = ".exe" if os.name == "nt" else ""
    tools = ndk / "llvm" / "bin"
    clang = tools / f"clang{executable}"
    archiver = tools / f"llvm-ar{executable}"
    sysroot = ndk / "sysroot"
    if not clang.is_file() or not archiver.is_file() or not sysroot.is_dir():
        raise ValueError(f"Incomplete OpenHarmony native SDK at {ndk}")
    flags = ["-Clink-arg=--target=aarch64-linux-ohos", f"-Clink-arg=--sysroot={sysroot}",
             f"--remap-path-prefix={ROOT}=/src"]
    return dict(os.environ, **{
        "CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_LINKER": str(clang),
        "CARGO_ENCODED_RUSTFLAGS": "\x1f".join(flags),
        f"CC_{TARGET}": str(clang),
        f"AR_{TARGET}": str(archiver),
        f"CFLAGS_{TARGET}": f'--target=aarch64-linux-ohos "--sysroot={sysroot.as_posix()}"',
        "CC_SHELL_ESCAPED_FLAGS": "1",
    })


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ndk")
    parser.add_argument("--debug", action="store_true")
    args = parser.parse_args()
    target_dir = ROOT / "native" / "target" / "harmony"
    output = APP / "entry" / "src" / "main" / "cpp" / "rust" / "arm64-v8a"
    try:
        env = environment(find_ndk(args.ndk))
    except (OSError, ValueError) as error:
        parser.exit(1, f"HarmonyOS SDK: {error}\n")
    command = ["cargo", "rustc", "--locked", "--lib", "--crate-type", "staticlib",
               "--manifest-path", "native/Cargo.toml", "--target", TARGET,
               "--target-dir", os.fspath(target_dir)]
    if not args.debug:
        command.append("--release")
    subprocess.run(command, cwd=ROOT, env=env, check=True)
    archive = target_dir / TARGET / ("debug" if args.debug else "release") / "libarcadia_native.a"
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output) as temporary:
        part = Path(temporary) / archive.name
        shutil.copyfile(archive, part)
        part.replace(output / archive.name)
    print(output / archive.name)


if __name__ == "__main__":
    main()
