#!/usr/bin/env python3
"""Validate 64-bit ELF and APK ZIP alignment and optionally check ArcadiaPlus JNI.

The alignment check reads ELF headers with the standard library. With --llvm-nm,
also inspect ArcadiaPlus assets, the bridge and classifier for every ABI, including ARMv7.
With --classifier-dir, compare classifiers with Gradle output before or after NDK stripping.
"""

import argparse
from pathlib import Path
import re
import struct
import subprocess
import zipfile

PAGE = 16384
PT_LOAD = 1
PT_GNU_RELRO = 0x6474E552
JNI = "Java_com_blueokanna_arcadiaplus_"
PROFILE_EXPORTS = {
    "frbgen_arcadiaplus_wire__crate__api__" + method
    for method in ("profile_scripts_available", "transform_profile", "generate_age_key", "preview_qx_resources")
}
# ELF class and e_machine from the Android NDK ELF ABI definitions.
ABI_HEADERS = {"arm64-v8a": (2, 183), "armeabi-v7a": (1, 40), "x86_64": (2, 62)}
REQUIRED_EXPORTS = {
    "libarcadia_bpf.so": {JNI + "ClassifierLoader_changePin"},
    "librust_lib_arcadiaplus.so": {
        JNI + "ArcadiaPlusVpnService_native" + method for method in (
            "InitRustBridge", "ClearRustBridge", "StopProxy", "SaveSession", "RestoreSession",
            "StartPackets", "ForgetSession", "TrafficTotals", "StartRootTransparentProxy",
            "StopRootTransparentProxy", "StartRootDns", "StopRootDns", "ConfigFingerprint",
            "ResolveProbeHost", "NetworkChanged",
        )
    } | PROFILE_EXPORTS,
}


def read_exact(stream, count):
    value = stream.read(count)
    if len(value) != count:
        raise ValueError("Truncated native library or archive header")
    return value


def check_elf(stream):
    header = read_exact(stream, 64)
    if header[:6] != b"\x7fELF\x02\x01":
        raise ValueError("Expected a little-endian ELF64 library")
    phoff = struct.unpack_from("<Q", header, 32)[0]
    phentsize, phnum = struct.unpack_from("<HH", header, 54)
    if phentsize != 56 or not 0 < phnum <= 1024 or phoff > 1024 * 1024:
        raise ValueError("Invalid ELF program header table")
    stream.seek(phoff)
    segments = [struct.unpack("<IIQQQQQQ", read_exact(stream, 56)) for _ in range(phnum)]
    loads = [segment for segment in segments if segment[0] == PT_LOAD]
    if not loads:
        raise ValueError("ELF has no loadable segments")
    for _, _, offset, address, _, _, _, alignment in loads:
        if alignment < PAGE or alignment & (alignment - 1):
            raise ValueError(f"PT_LOAD alignment {alignment} is below 16 KiB or invalid")
        if (address - offset) % PAGE:
            raise ValueError("PT_LOAD offset and address are not congruent modulo 16 KiB")
    for segment in segments:
        if segment[0] != PT_GNU_RELRO:
            continue
        end = segment[3] + segment[6]
        # A partial RELRO page may protect writable data following it in the
        # same LOAD segment. NDK 28 / common-page-size=16384 pads this boundary.
        if end % PAGE and any(
            load[1] & 2 and load[3] <= segment[3] and end < load[3] + load[6]
            for load in loads
        ):
            raise ValueError("GNU_RELRO ends inside a writable 16 KiB page")


def check_app_assets(archive, source_root=None):
    """Check the actual bundle after Flutter has applied platform filters."""
    prefix = "assets/flutter_assets/"
    names = [name.removeprefix(prefix) for name in archive.namelist() if name.startswith(prefix)]
    required = ["assets/Country.mmdb"]
    for font in ("GoogleSansCode", "GoogleSansFlex", "NotoSansSC"):
        required.extend([f"assets/fonts/{font}.ttf", f"assets/fonts/LICENSE-{font}.txt"])
    required.append("assets/fonts/LICENSE-HarmonyOSSans.txt")
    for family, weights in (
        ("HarmonyOS_Sans", ("Regular", "Medium", "Bold")),
        ("HarmonyOS_Sans_SC", ("Regular", "Bold")),
        ("HarmonyOS_Sans_TC", ("Regular", "Bold")),
    ):
        required.extend(f"assets/fonts/{family}_{weight}.ttf" for weight in weights)
    for asset in required:
        if names.count(asset) != 1 or not archive.getinfo(prefix + asset).file_size:
            raise ValueError(f"Expected one nonempty app asset {asset}")
        if (asset.endswith((".ttf", ".mmdb")) and
                archive.getinfo(prefix + asset).compress_type != zipfile.ZIP_STORED):
            raise ValueError(f"Expected uncompressed Android asset {asset}")
        if source_root is not None:
            source = source_root / asset
            if archive.getinfo(prefix + asset).file_size != source.stat().st_size:
                raise ValueError(f"Packaged size differs from {asset}")
            with archive.open(prefix + asset) as packed, source.open('rb') as original:
                while chunk := original.read(64 * 1024):
                    if packed.read(len(chunk)) != chunk:
                        raise ValueError(f"Packaged bytes differ from {asset}")
                if packed.read(1):
                    raise ValueError(f"Unexpected trailing bytes in {asset}")
    for asset in names:
        if asset.startswith(("assets/wintun/", "packages/material_design_icons_flutter/",
                             "assets/fonts/Roboto-", "assets/fonts/LICENSE-Roboto")):
            raise ValueError(f"Unexpected Android asset {asset}")


def check_classifier(data, abi, classifier_dir, llvm_nm):
    built = classifier_dir / abi / 'libarcadia_bpf.so'
    if data == built.read_bytes():
        return
    # Android Gradle Plugin may strip the library when packaging it. Write to
    # stdout so verification never modifies the original Gradle output.
    nm = Path(llvm_nm)
    strip = nm.with_name('llvm-strip' + nm.suffix)
    result = subprocess.run([strip, '--strip-unneeded', '-o', '-', built], capture_output=True)
    if result.returncode:
        raise ValueError(f"Cannot strip {built}: {result.stderr.decode(errors='replace').strip()}")
    if data != result.stdout:
        raise ValueError(f"Packaged {abi} classifier does not match {built}")


def check_bridge(archive, llvm_nm, classifier_dir=None):
    """Check the app_process entry point and actual defined dynamic symbols."""
    entries = archive.namelist()
    if not any(b"Lcom/blueokanna/arcadiaplus/ClassifierLoader;\0" in archive.read(name)
               for name in entries if re.fullmatch(r"classes\d*\.dex", name)):
        raise ValueError("Missing ClassifierLoader descriptor in APK dex files")
    abis = {name.split('/')[1] for name in entries if re.fullmatch(r"lib/[^/]+/[^/]+\.so", name)}
    if not abis:
        raise ValueError("APK contains no native code")
    for abi in sorted(abis):
        if abi not in ABI_HEADERS:
            raise ValueError(f"Unsupported Android ABI {abi}")
        elf_class, machine = ABI_HEADERS[abi]
        for library, required in REQUIRED_EXPORTS.items():
            name = f"lib/{abi}/{library}"
            if entries.count(name) != 1 or archive.getinfo(name).compress_type != zipfile.ZIP_STORED:
                raise ValueError(f"Expected one uncompressed {name}")
            data = archive.read(name)
            if (len(data) < 20 or data[:7] != b"\x7fELF" + bytes([elf_class, 1, 1]) or
                    struct.unpack_from("<HH", data, 16) != (3, machine)):
                raise ValueError(f"Expected a little-endian {abi} ELF shared object in {name}")
            if classifier_dir is not None and library == 'libarcadia_bpf.so':
                check_classifier(data, abi, classifier_dir, llvm_nm)
            result = subprocess.run([llvm_nm, "-D", "--defined-only", "--extern-only", "-j", "-"],
                                    input=data, capture_output=True)
            del data
            if result.returncode:
                raise ValueError(f"Cannot inspect {name}: {result.stderr.decode(errors='replace').strip()}")
            symbols = set(result.stdout.decode(errors="replace").splitlines())
            missing = required.difference(symbols)
            if missing:
                raise ValueError(f"{name} lacks native exports: {', '.join(sorted(missing))}")
            if library == "libarcadia_bpf.so" and symbols != required:
                raise ValueError(f"Unexpected exports in privileged classifier {name}")
        print(f"PASS {abi}: classifier, VPN service JNI and profile script exports verified")


def check_apk(path, llvm_nm=None, classifier_dir=None):
    if classifier_dir is not None and not llvm_nm:
        raise ValueError('--classifier-dir requires --llvm-nm')
    checked = 0
    errors = []
    with zipfile.ZipFile(path) as archive, open(path, "rb") as raw:
        if llvm_nm:
            check_app_assets(archive, Path(__file__).resolve().parents[1])
            check_bridge(archive, llvm_nm, classifier_dir)
        libraries = [
            entry for entry in archive.infolist()
            if entry.filename.startswith(("lib/arm64-v8a/", "lib/x86_64/"))
            and entry.filename.endswith(".so")
        ]
        if not libraries:
            raise ValueError("APK contains no arm64-v8a or x86_64 native libraries")
        for entry in libraries:
            try:
                with archive.open(entry) as library:
                    check_elf(library)
                raw.seek(entry.header_offset)
                local = read_exact(raw, 30)
                if local[:4] != b"PK\x03\x04":
                    raise ValueError("Invalid local ZIP header")
                name_size, extra_size = struct.unpack_from("<HH", local, 26)
                offset = entry.header_offset + 30 + name_size + extra_size
                if entry.compress_type != zipfile.ZIP_STORED:
                    raise ValueError("Native library must be stored uncompressed for mmap loading")
                if offset % PAGE:
                    raise ValueError(f"ZIP data offset {offset} is not 16 KiB aligned")
                checked += 1
                print(f"PASS {path.name}: {entry.filename}")
            except (ValueError, OSError, struct.error) as error:
                errors.append(f"{entry.filename}: {error}")
    if errors:
        raise ValueError("\n".join(errors))
    return checked


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path, nargs="+")
    parser.add_argument("--llvm-nm", type=Path, help="NDK llvm-nm executable for additional JNI checks")
    parser.add_argument("--classifier-dir", type=Path, help="Gradle output containing the per-ABI Rust classifiers")
    args = parser.parse_args()
    failures = []
    for path in args.apk:
        try:
            count = check_apk(path, args.llvm_nm, args.classifier_dir)
            print(f"PASS {path}: {count} native libraries verified")
        except (ValueError, OSError, zipfile.BadZipFile) as error:
            failures.append(f"FAIL {path}: {error}")
    if failures:
        parser.exit(1, "\n".join(failures) + "\n")


if __name__ == "__main__":
    main()
