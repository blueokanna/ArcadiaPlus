import copy
import importlib.util
from pathlib import Path
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "check_engine_dependencies.py"
SPEC = importlib.util.spec_from_file_location("engine_dependencies", SCRIPT)
engine = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(engine)


class DependencyChecks(unittest.TestCase):
    def setUp(self):
        self.expected = {
            "corduit": "0.5.3",
            "calivene": "1.1.0",
            "recurse-x": "0.2.7",
            "courierust": "1.1.4",
            "nextjson": "0.1.6",
            "nextjson-derive": "0.1.6",
            "tokio": "1.55.1",
            "fastun": "0.2.0",
        }
        self.manifest = {
            "dependencies": {
                "calivene": self.expected["calivene"],
                "corduit": {"version": self.expected["corduit"]},
                "recurse-x": self.expected["recurse-x"],
                "nextjson": self.expected["nextjson"],
                "tokio": self.expected["tokio"],
            }
        }
        self.lock = {
            "package": [
                dict(
                    name=name,
                    version=version,
                    source=engine.REGISTRY,
                    checksum="a" * 64,
                )
                for name, version in self.expected.items()
            ]
        }
        self.metadata = {
            "resolve": {
                "root": "bridge",
                "nodes": [
                    {
                        "id": "bridge",
                        "deps": [
                            {"name": "corduit", "pkg": "corduit"},
                            {"name": "recurse_x", "pkg": "recurse-x"},
                            {"name": "jni", "pkg": "jni-0.22"},
                            {"name": "nextjson", "pkg": "nextjson"},
                            {"name": "tokio", "pkg": "tokio"},
                            {"name": "calivene", "pkg": "calivene"},
                        ],
                    },
                    {
                        "id": "corduit",
                        "deps": [
                            {"name": "recurse_x", "pkg": "recurse-x"},
                            {"name": "courierust", "pkg": "courierust"},
                            {"name": "jni", "pkg": "jni-0.22"},
                            {"name": "nextjson", "pkg": "nextjson"},
                            {"name": "fastun", "pkg": "fastun"},
                        ],
                    },
                    {
                        "id": "recurse-x",
                        "deps": [{"name": "courierust", "pkg": "courierust"}],
                    },
                    {"id": "courierust", "deps": []},
                    {"id": "nextjson", "deps": [{"name": "nextjson_derive", "pkg": "nextjson-derive"}]},
                    {"id": "nextjson-derive", "deps": []},
                    {"id": "tokio", "deps": []},
                    {"id": "fastun", "deps": []},
                    {"id": "calivene", "deps": [{"name": "tokio", "pkg": "tokio"}]},
                ],
            },
            "packages": [
                dict(id=name, name=name, version=version, source=engine.REGISTRY)
                for name, version in self.expected.items()
            ],
        }

    def test_shared_registry_graph_is_accepted(self):
        engine.validate_manifest(self.manifest)
        self.assertEqual(engine.validate_lock(self.lock), self.expected)
        engine.validate_graph(self.metadata, self.expected)

    def test_local_manifest_override_is_rejected(self):
        self.manifest["dependencies"]["corduit"]["path"] = "../../Other"
        with self.assertRaisesRegex(ValueError, "crates.io version"):
            engine.validate_manifest(self.manifest)

    def test_git_manifest_override_is_rejected(self):
        self.manifest["dependencies"]["corduit"]["git"] = "https://example.test/engine"
        with self.assertRaisesRegex(ValueError, "crates.io version"):
            engine.validate_manifest(self.manifest)

    def test_duplicate_locked_resolver_is_rejected(self):
        self.lock["package"].append(copy.deepcopy(self.lock["package"][1]))
        with self.assertRaisesRegex(ValueError, "one locked package"):
            engine.validate_lock(self.lock)

    def test_additional_tls_and_script_runtimes_are_rejected(self):
        for name in ("rustls", "rustls-webpki", "tokio-rustls", "rustls-pki-types",
                     "quick-js", "libquickjs-sys", "rquickjs-sys"):
            with self.subTest(name=name):
                package = {"id": name, "name": name}
                with self.assertRaisesRegex(ValueError, "Courierust"):
                    engine.validate_lock({"package": [*self.lock["package"], package]})
                graph = copy.deepcopy(self.metadata)
                graph["resolve"]["nodes"].append({"id": name, "deps": []})
                graph["packages"].append(package)
                with self.assertRaisesRegex(ValueError, "WebAssembly"):
                    engine.validate_graph(graph, self.expected)

    def test_missing_checksum_is_rejected(self):
        self.lock["package"][0].pop("checksum")
        with self.assertRaisesRegex(ValueError, "checksummed"):
            engine.validate_lock(self.lock)

    def test_local_lock_entry_is_rejected(self):
        self.lock["package"][0].pop("source")
        with self.assertRaisesRegex(ValueError, "checksummed"):
            engine.validate_lock(self.lock)

    def test_duplicate_resolved_package_is_rejected(self):
        duplicate = copy.deepcopy(self.metadata["packages"][1])
        duplicate.update(id="local-recurse-x", source=None)
        self.metadata["packages"].append(duplicate)
        self.metadata["resolve"]["nodes"].append({"id": duplicate["id"], "deps": []})
        with self.assertRaisesRegex(ValueError, "one shared package"):
            engine.validate_graph(self.metadata, self.expected)

    def test_source_patch_is_rejected_even_if_lock_is_clean(self):
        self.metadata["packages"][0]["source"] = None
        with self.assertRaisesRegex(ValueError, "unexpected source"):
            engine.validate_graph(self.metadata, self.expected)

    def test_wrong_courierust_edge_is_rejected(self):
        self.metadata["resolve"]["nodes"][2]["deps"][0]["pkg"] = "another-courierust"
        with self.assertRaisesRegex(ValueError, "socket factory"):
            engine.validate_graph(self.metadata, self.expected)

    def test_wrong_fastun_edge_is_rejected(self):
        corduit = next(node for node in self.metadata['resolve']['nodes'] if node['id'] == 'corduit')
        fastun = next(dep for dep in corduit['deps'] if dep['name'] == 'fastun')
        fastun['pkg'] = 'other-fastun'
        with self.assertRaisesRegex(ValueError, 'Fastun tunnel backend'):
            engine.validate_graph(self.metadata, self.expected)

    def test_sibling_mode_checks_exact_manifest_and_preserves_registry_checks(self):
        sibling = Path('../Corduit/Cargo.toml')
        package = self.metadata['packages'][0]
        with self.assertRaisesRegex(ValueError, 'sibling checkout'):
            engine.validate_graph(self.metadata, self.expected, sibling=sibling)
        package.update(source=None, manifest_path=str(sibling.absolute()))
        engine.validate_graph(self.metadata, self.expected, sibling=sibling)
        for problem in ({'manifest_path': 'other/Cargo.toml'}, {'version': '0.4.3'}):
            metadata = copy.deepcopy(self.metadata)
            metadata['packages'][0].update(problem)
            with self.assertRaisesRegex(ValueError, 'sibling checkout'):
                engine.validate_graph(metadata, self.expected, sibling=sibling)
        self.metadata['packages'][1]['source'] = None
        with self.assertRaisesRegex(ValueError, 'unexpected source'):
            engine.validate_graph(self.metadata, self.expected, sibling=sibling)

    def test_local_json_override_is_rejected_with_published_corduit(self):
        for package in self.metadata["packages"]:
            if package["name"] == "nextjson":
                package["source"] = None
        with self.assertRaisesRegex(ValueError, "nextjson: Cargo resolved an unexpected source"):
            engine.validate_graph(self.metadata, self.expected)

    def test_unused_registry_derive_does_not_mask_a_different_derive(self):
        nextjson = next(n for n in self.metadata["resolve"]["nodes"] if n["id"] == "nextjson")
        nextjson["deps"][0]["pkg"] = "alternate-derive"
        with self.assertRaisesRegex(ValueError, "locked nextjson-derive"):
            engine.validate_graph(self.metadata, self.expected)

    def test_android_jni_version_split_is_rejected(self):
        self.metadata["resolve"]["nodes"][0]["deps"][2]["pkg"] = "jni-0.21"
        with self.assertRaisesRegex(ValueError, "Android JNI"):
            engine.validate_graph(self.metadata, self.expected)

    def test_flutter_bridge_tokio_version_split_is_rejected(self):
        calivene = next(node for node in self.metadata['resolve']['nodes']
                   if node['id'] == 'calivene')
        calivene['deps'][0]['pkg'] = 'other-tokio'
        with self.assertRaisesRegex(ValueError, 'share Tokio'):
            engine.validate_graph(self.metadata, self.expected)

    def test_missing_resolution_is_rejected(self):
        self.metadata["resolve"] = None
        with self.assertRaisesRegex(ValueError, "resolved bridge graph"):
            engine.validate_graph(self.metadata, self.expected)

    def test_manifest_overrides_are_rejected_before_cargo_runs(self):
        for override in ["patch", "replace"]:
            manifest = copy.deepcopy(self.manifest)
            manifest[override] = {"crates-io": {"corduit": {"path": "../../Corduit"}}}
            with self.assertRaisesRegex(ValueError, "patch or replace"):
                engine.validate_manifest(manifest)

    def test_sibling_override_cannot_leak_into_release_manifest(self):
        self.manifest['dependencies']['corduit']['path'] = '../../Corduit'
        with self.assertRaisesRegex(ValueError, 'crates.io version'):
            engine.validate_manifest(self.manifest)

    def test_checked_in_manifest_matches_lock(self):
        rust = SCRIPT.parents[1] / "rust"
        manifest = engine.read_toml(rust / 'Cargo.toml')
        engine.validate_manifest(manifest)
        locked = engine.validate_lock(engine.read_toml(rust / 'Cargo.lock'))
        self.assertEqual(locked['calivene'], self.expected['calivene'])
        self.assertEqual(manifest['dependencies']['calivene']['version'], '=' + locked['calivene'])
        pubspec = (rust.parent / 'pubspec.yaml').read_text(encoding='utf-8')
        self.assertIn('  calivene: ' + locked['calivene'], pubspec.splitlines())
        self.assertEqual(manifest['dependencies']['corduit']['version'], '=' + locked['corduit'])
        self.assertEqual(locked['courierust'], self.expected['courierust'])
        self.assertEqual(set(locked), set(engine.PACKAGES))
        self.assertEqual(locked['corduit'], self.expected['corduit'])
        self.assertEqual(locked['tokio'], self.expected['tokio'])
        self.assertEqual(locked['fastun'], self.expected['fastun'])


if __name__ == "__main__":
    unittest.main()
