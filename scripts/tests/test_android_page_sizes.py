import io
from pathlib import Path
import re
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

with patch.object(sys, 'path', [str(Path(__file__).resolve().parents[2]), *sys.path]):
    from scripts import check_android_page_sizes as page_sizes
    from scripts import calivene_bindings as bindings

HARMONY_FONTS = (
    'assets/fonts/HarmonyOS_Sans_Regular.ttf',
    'assets/fonts/HarmonyOS_Sans_Medium.ttf',
    'assets/fonts/HarmonyOS_Sans_Bold.ttf',
    'assets/fonts/HarmonyOS_Sans_SC_Regular.ttf',
    'assets/fonts/HarmonyOS_Sans_SC_Bold.ttf',
    'assets/fonts/HarmonyOS_Sans_TC_Regular.ttf',
    'assets/fonts/HarmonyOS_Sans_TC_Bold.ttf',
    'assets/fonts/LICENSE-HarmonyOSSans.txt',
)


def elf(alignment=16384, relro_end=None, offset=0):
    header = bytearray(64)
    header[:6] = b"\x7fELF\x02\x01"
    struct.pack_into('<HH', header, 16, 3, 183)
    struct.pack_into("<Q", header, 32, 64)
    struct.pack_into("<HH", header, 54, 56, 1 + (relro_end is not None))
    data = header + struct.pack("<IIQQQQQQ", 1, 6, offset, 0, 0, 128, 32768, alignment)
    if relro_end is not None:
        data += struct.pack("<IIQQQQQQ", 0x6474E552, 4, 0, 0, 0, 128, relro_end, 1)
    return data


class PageSizesTest(unittest.TestCase):
    def test_mobile_assets_keep_fonts_and_exclude_windows_driver(self):
        prefix = "assets/flutter_assets/"
        for extra in ("assets/wintun/wintun.dll", "assets/wintun/LICENSE.txt",
                      "assets/fonts/Roboto-Regular.ttf", "packages/material_design_icons_flutter/fonts/icon.ttf"):
            with self.subTest(asset=extra), zipfile.ZipFile(io.BytesIO(), "w") as archive:
                archive.writestr(prefix + "assets/Country.mmdb", b"GeoIP")
                for font in ("GoogleSansCode", "GoogleSansFlex", "NotoSansSC"):
                    archive.writestr(prefix + f"assets/fonts/{font}.ttf", b"font")
                    with self.assertRaisesRegex(ValueError, "LICENSE"):
                        page_sizes.check_app_assets(archive)
                    archive.writestr(prefix + f"assets/fonts/LICENSE-{font}.txt", b"license")
                for asset in HARMONY_FONTS[:-1]:
                    archive.writestr(prefix + asset, b"font")
                with self.assertRaisesRegex(ValueError, "LICENSE-HarmonyOSSans"):
                    page_sizes.check_app_assets(archive)
                archive.writestr(prefix + HARMONY_FONTS[-1], b"license")
                page_sizes.check_app_assets(archive)
                archive.writestr(prefix + extra, b"unused")
                with self.assertRaisesRegex(ValueError, "Unexpected Android asset"):
                    page_sizes.check_app_assets(archive)

    def test_android_assets_require_directly_mappable_geoip_and_fonts(self):
        prefix = "assets/flutter_assets/assets/"
        for compressed in ("Country.mmdb", "fonts/GoogleSansCode.ttf"):
            with self.subTest(compressed=compressed), zipfile.ZipFile(io.BytesIO(), "w") as archive:
                for asset in ("Country.mmdb", "fonts/GoogleSansCode.ttf"):
                    archive.writestr(prefix + asset, b"payload", zipfile.ZIP_DEFLATED
                                     if compressed == asset else zipfile.ZIP_STORED)
                with self.assertRaisesRegex(ValueError, "uncompressed Android asset"):
                    page_sizes.check_app_assets(archive)

    def test_checks_actual_font_license_and_database_bytes_across_chunk_boundaries(self):
        with tempfile.TemporaryDirectory() as directory, zipfile.ZipFile(io.BytesIO(), 'w') as archive:
            root = Path(directory)
            (root / 'assets/fonts').mkdir(parents=True)
            assets = ['assets/Country.mmdb', *HARMONY_FONTS]
            for name in ('GoogleSansCode', 'GoogleSansFlex', 'NotoSansSC'):
                assets.extend([f'assets/fonts/{name}.ttf', f'assets/fonts/LICENSE-{name}.txt'])
            for asset in assets:
                data = b'a' * 65536 + asset.encode()
                archive.writestr('assets/flutter_assets/' + asset, data)
                (root / asset).write_bytes(data)
            page_sizes.check_app_assets(archive, root)
            for asset in assets:
                source = root / asset
                data = source.read_bytes()
                with self.subTest(asset=asset):
                    source.write_bytes(data[:-1])
                    with self.assertRaisesRegex(ValueError, 'size differs'):
                        page_sizes.check_app_assets(archive, root)
                    source.write_bytes(data[:-1] + b'!')
                    with self.assertRaisesRegex(ValueError, 'bytes differ'):
                        page_sizes.check_app_assets(archive, root)
                    source.write_bytes(data)

    def test_required_exports_cover_all_vpn_service_declarations(self):
        source = (Path(__file__).resolve().parents[2] / "android/app/src/main/kotlin"
                  / "com/blueokanna/arcadiaplus/ArcadiaPlusVpnService.kt").read_text(encoding="utf-8")
        methods = re.findall(r"\bexternal\s+fun\s+(\w+)\s*\(", source)
        self.assertTrue(methods)
        self.assertEqual({page_sizes.JNI + "ArcadiaPlusVpnService_" + name for name in methods},
                         page_sizes.REQUIRED_EXPORTS["librust_lib_arcadiaplus.so"] - page_sizes.BRIDGE_EXPORTS)

    def test_rejects_mismatched_calivene_bindings(self):
        dart = "get codegenVersion => '1.1.0'; get rustContentHash => -1;"
        rust = 'CALIVENE_CODEGEN_VERSION: &str = "1.1.0"; CALIVENE_CODEGEN_CONTENT_HASH: i32 = -1;'
        io = '\n'.join(bindings.REQUIRED)
        self.assertEqual(bindings.checked_exports(dart, io, rust + io), bindings.REQUIRED)
        for invalid in (rust.replace('-1', '2') + io, rust.replace('1.1.0', '1.1.1') + io,
                        rust + io + '\ncalivene_gen_arcadiaplus_extra', rust):
            with self.assertRaises(ValueError):
                bindings.checked_exports(dart, io, invalid)
        with self.assertRaises(ValueError):
            bindings.checked_exports(dart, '', rust)

    def test_rejects_missing_profile_or_speed_entry_points_even_with_complete_jni(self):
        for symbol in (b'core_heap_bytes', b'cst_new_box_autoadd_bool', b'validate_binary_rules_file',
                       b'profile_scripts_available', b'transform_profile', b'generate_age_key', b'preview_qx_resources',
                       b'speed_proxy_tags', b'SpeedProbe_new', b'SpeedProbe_measure', b'SpeedProbe_cancel'):
            with self.subTest(symbol=symbol), patch.object(page_sizes.subprocess, 'run') as nm:
                nm.side_effect = lambda args, **kw: page_sizes.subprocess.CompletedProcess(
                    args, 0, kw['input'][20:].replace(symbol, b'absent'))
                with self.assertRaisesRegex(ValueError, symbol.decode()):
                    page_sizes.check_bridge(self.bridge_archive(), 'llvm-nm')

    def bridge_archive(self, *, loader=True, missing=None, compressed=None, wrong_abi=None):
        archive = self.enterContext(zipfile.ZipFile(io.BytesIO(), "w"))
        if loader:
            archive.writestr("classes2.dex", b"Lcom/blueokanna/arcadiaplus/ClassifierLoader;\0")
        for abi, bits, machine in (("arm64-v8a", 2, 183), ("armeabi-v7a", 1, 40), ("x86_64", 2, 62)):
            for library, symbols in page_sizes.REQUIRED_EXPORTS.items():
                path = f"lib/{abi}/{library}"
                if path != missing:
                    header = struct.pack("<4sBBB9xHH", b"\x7fELF", bits, 1, 1, 3,
                                         0 if path == wrong_abi else machine)
                    archive.writestr(path, header + "\n".join(sorted(symbols)).encode(),
                                      zipfile.ZIP_DEFLATED if path == compressed else zipfile.ZIP_STORED)
        return archive

    def test_checks_both_bridge_libraries_in_each_abi(self):
        with patch.object(page_sizes.subprocess, "run") as nm:
            nm.side_effect = lambda args, **kw: page_sizes.subprocess.CompletedProcess(args, 0, kw["input"][20:])
            page_sizes.check_bridge(self.bridge_archive(), "llvm-nm")
            self.assertEqual(nm.call_count, 6)
            for call in nm.call_args_list:
                self.assertEqual(call.args[0], ["llvm-nm", "-D", "--defined-only", "--extern-only", "-j", "-"])

    def test_rejects_missing_loader_or_incomplete_abi(self):
        with patch.object(page_sizes.subprocess, "run") as nm:
            nm.side_effect = lambda args, **kw: page_sizes.subprocess.CompletedProcess(args, 0, kw["input"][20:])
            for kwargs, message in [({"loader": False}, "ClassifierLoader"),
                                    ({"missing": "lib/armeabi-v7a/libarcadia_bpf.so"}, "armeabi-v7a"),
                                    ({"compressed": "lib/arm64-v8a/librust_lib_arcadiaplus.so"}, "uncompressed")]:
                with self.subTest(kwargs=kwargs), self.assertRaisesRegex(ValueError, message):
                    page_sizes.check_bridge(self.bridge_archive(**kwargs), "llvm-nm")

    def test_rejects_mispackaged_abi_even_with_valid_symbol_names(self):
        with patch.object(page_sizes.subprocess, "run") as nm:
            nm.side_effect = lambda args, **kw: page_sizes.subprocess.CompletedProcess(args, 0, kw["input"][20:])
            for abi in ("arm64-v8a", "armeabi-v7a", "x86_64"):
                for library in page_sizes.REQUIRED_EXPORTS:
                    archive = self.bridge_archive(wrong_abi=f"lib/{abi}/{library}")
                    with self.subTest(abi=abi, library=library), self.assertRaisesRegex(ValueError, "ELF shared object"):
                        page_sizes.check_bridge(archive, "llvm-nm")

    def test_privileged_classifier_must_only_export_change_pin(self):
        with patch.object(page_sizes.subprocess, "run") as nm:
            nm.side_effect = lambda args, **kw: page_sizes.subprocess.CompletedProcess(
                args, 0, kw["input"][20:] + b"\nextra_entry_point\n")
            with self.assertRaisesRegex(ValueError, "Unexpected exports in privileged classifier"):
                page_sizes.check_bridge(self.bridge_archive(), "llvm-nm")

    def test_classifier_matches_gradle_or_its_stripped_copy_only(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(page_sizes.subprocess, 'run') as run:
            root = Path(directory)
            built = root / 'arm64-v8a' / 'libarcadia_bpf.so'
            built.parent.mkdir()
            built.write_bytes(b'original')
            nm = root / 'bin' / 'llvm-nm.exe'
            page_sizes.check_classifier(b'original', 'arm64-v8a', root, nm)
            run.assert_not_called()
            run.return_value = page_sizes.subprocess.CompletedProcess([], 0, b'stripped')
            page_sizes.check_classifier(b'stripped', 'arm64-v8a', root, nm)
            run.assert_called_once_with([nm.with_name('llvm-strip.exe'), '--strip-unneeded', '-o', '-', built],
                                        capture_output=True)
            with self.assertRaisesRegex(ValueError, 'does not match'):
                page_sizes.check_classifier(b'stale', 'arm64-v8a', root, nm)
            with self.assertRaises(FileNotFoundError):
                page_sizes.check_classifier(b'original', 'x86_64', root, nm)
            run.return_value = page_sizes.subprocess.CompletedProcess([], 1, b'stripped', b'strip failed')
            with self.assertRaisesRegex(ValueError, 'strip failed'):
                page_sizes.check_classifier(b'stripped', 'arm64-v8a', root, nm)
            self.assertEqual(built.read_bytes(), b'original')

    def test_classifier_check_is_required_for_every_packaged_abi_when_requested(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(page_sizes.subprocess, 'run') as run:
            root = Path(directory)
            with self.assertRaisesRegex(ValueError, 'requires --llvm-nm'):
                page_sizes.check_apk(root / 'unread.apk', classifier_dir=root)
            run.side_effect = lambda args, **kw: page_sizes.subprocess.CompletedProcess(args, 0, kw['input'][20:])
            archive = self.bridge_archive()
            for abi in ('arm64-v8a', 'armeabi-v7a'):
                path = root / abi / 'libarcadia_bpf.so'
                path.parent.mkdir()
                path.write_bytes(archive.read(f'lib/{abi}/libarcadia_bpf.so'))
            with self.assertRaisesRegex(FileNotFoundError, 'x86_64'):
                page_sizes.check_bridge(archive, 'llvm-nm', root)

    def test_symbol_must_be_exported_even_when_library_contains_its_name(self):
        with patch.object(page_sizes.subprocess, "run") as nm:
            nm.return_value = page_sizes.subprocess.CompletedProcess([], 0, b"unrelated_symbol\n")
            with self.assertRaisesRegex(ValueError, "ClassifierLoader_changePin"):
                page_sizes.check_bridge(self.bridge_archive(), "llvm-nm")
            nm.return_value = page_sizes.subprocess.CompletedProcess([], 1, b"", b"invalid ELF")
            with self.assertRaisesRegex(ValueError, "invalid ELF"):
                page_sizes.check_bridge(self.bridge_archive(), "llvm-nm")

    def test_accepts_16k_and_64k(self):
        for size in [16384, 65536]:
            page_sizes.check_elf(io.BytesIO(elf(size, 16384)))

    def test_rejects_4k_and_misaligned_relro_and_offset(self):
        for data in [elf(4096), elf(relro_end=4096), elf(offset=4096), b"bad"]:
            with self.assertRaises(ValueError):
                page_sizes.check_elf(io.BytesIO(data))

    def test_checks_zip_alignment_and_compression(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "app.apk"
            for aligned, compressed in [(True, False), (False, False), (True, True)]:
                entry = zipfile.ZipInfo("lib/arm64-v8a/libtest.so")
                entry.compress_type = zipfile.ZIP_DEFLATED if compressed else zipfile.ZIP_STORED
                if aligned:
                    padding = 16384 - 30 - len(entry.filename)
                    entry.extra = struct.pack("<HH", 0xD935, padding - 4) + bytes(padding - 4)
                with zipfile.ZipFile(path, "w") as archive:
                    archive.writestr(entry, elf())
                if aligned and not compressed:
                    self.assertEqual(page_sizes.check_apk(path), 1)
                else:
                    with self.assertRaises(ValueError):
                        page_sizes.check_apk(path)

    def test_armv7_split_requires_arm_elf32_and_4k_alignment(self):
        header = bytearray(52)
        header[:6] = b'\x7fELF\x01\x01'
        struct.pack_into('<HH', header, 16, 3, 40)
        struct.pack_into('<I', header, 28, len(header))
        struct.pack_into('<HH', header, 42, 32, 1)
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'app-armeabi-v7a-release.apk'
            entry = zipfile.ZipInfo('lib/armeabi-v7a/libflutter.so')
            padding = 4096 - 30 - len(entry.filename)
            entry.extra = struct.pack('<HH', 0xD935, padding - 4) + bytes(padding - 4)
            for align in [1024, 4096]:
                with zipfile.ZipFile(path, 'w') as archive:
                    archive.writestr(entry, header + struct.pack('<8I', 1, 0, 0, 0, 84, 84, 5, align))
                with self.assertRaisesRegex(ValueError, 'architectures'):
                    page_sizes.check_apk(path, expected_abis={'arm64-v8a'})
                if align == 4096:
                    self.assertEqual(page_sizes.check_apk(path, expected_abis={'armeabi-v7a'}), 1)
                else:
                    with self.assertRaisesRegex(ValueError, 'PT_LOAD'):
                        page_sizes.check_apk(path)
            with self.assertRaises(ValueError):
                page_sizes.check_elf(io.BytesIO(elf()), 'armeabi-v7a')

    def test_rejects_archive_without_native_libraries(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "app.apk"
            with zipfile.ZipFile(path, "w") as archive:
                archive.writestr("assets/readme", "test")
            with self.assertRaises(ValueError):
                page_sizes.check_apk(path)
