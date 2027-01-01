"""Verify the locked engines, tunnel backend and shared runtime dependencies."""

import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
import tomllib

PACKAGES = ('calivene', 'corduit', 'fastun', 'recurse-x', 'courierust', 'nextjson', 'nextjson-derive', 'tokio')
REGISTRY = 'registry+https://github.com/rust-lang/crates.io-index'


def read_toml(file):
    with file.open('rb') as stream:
        return tomllib.load(stream)


def validate_manifest(manifest):
    if manifest.get('patch') or manifest.get('replace'):
        raise ValueError('Engine builds must not use patch or replace overrides')
    dependencies = manifest.get('dependencies', {})
    for name in ('calivene', 'corduit', 'recurse-x', 'nextjson', 'tokio'):
        value = dependencies.get(name)
        if isinstance(value, str):
            value = {'version': value}
        if (not isinstance(value, dict) or not value.get('version')
                or any(key in value for key in ('path', 'git', 'registry', 'workspace'))):
            raise ValueError(f'{name} must use a crates.io version dependency')


def check_runtimes(packages):
    for package in packages:
        name = package['name'].lower().replace('_', '-')
        if re.search(r'(^|-)(rustls|(?:lib|r)?quick-?js)(-|$)', name):
            raise ValueError(f'{name}: use Courierust for TLS and WebAssembly for profile transforms')


def validate_lock(lock):
    check_runtimes(lock.get('package', ()))
    expected = {}
    for name in PACKAGES:
        entries = [entry for entry in lock.get('package', []) if entry['name'] == name]
        if len(entries) != 1:
            raise ValueError(f'{name}: expected one locked package, found {len(entries)}')
        entry = entries[0]
        if (entry.get('source') != REGISTRY
                or not re.fullmatch(r'[0-9a-f]{64}', entry.get('checksum', ''))):
            raise ValueError(f'{name}: expected a checksummed crates.io release')
        expected[name] = entry['version']
    return expected


def validate_graph(metadata, expected, *, sibling=None):
    resolve = metadata.get('resolve')
    if not resolve or not resolve.get('root'):
        raise ValueError('Cargo metadata must include the resolved bridge graph')
    nodes = {node['id']: node for node in resolve['nodes']}
    check_runtimes(package for package in metadata['packages'] if package['id'] in nodes)
    identities = {}
    for name, version in expected.items():
        packages = [package for package in metadata['packages']
                    if package['id'] in nodes and package['name'] == name]
        if len(packages) != 1:
            raise ValueError(f'{name}: expected one shared package, found {len(packages)}')
        package = packages[0]
        if name == 'corduit' and sibling is not None:
            if (package['source'] is not None or package['version'] != version
                    or Path(package['manifest_path']).resolve() != sibling.resolve()):
                raise ValueError('Corduit must resolve to the selected sibling checkout')
        elif package['source'] != REGISTRY or package['version'] != version:
            raise ValueError(f'{name}: Cargo resolved an unexpected source: {package["id"]}')
        identities[name] = package['id']

    def edge(owner, name):
        dependencies = [item['pkg'] for item in nodes[owner]['deps'] if item['name'] == name]
        if len(dependencies) != 1:
            raise ValueError(f'{owner}: expected exactly one {name} dependency')
        return dependencies[0]

    bridge = resolve['root']
    core = identities['corduit']
    resolver = identities['recurse-x']
    if edge(bridge, 'corduit') != core:
        raise ValueError('Bridge is not using the selected Corduit package')
    if edge(core, 'fastun') != identities['fastun']:
        raise ValueError('Corduit must use the locked Fastun tunnel backend')
    if edge(bridge, 'nextjson') != identities['nextjson'] or edge(core, 'nextjson') != identities['nextjson']:
        raise ValueError('Bridge and Corduit must share NextJson')
    if edge(identities['nextjson'], 'nextjson_derive') != identities['nextjson-derive']:
        raise ValueError('NextJson must use the locked nextjson-derive package')
    if edge(bridge, 'recurse_x') != resolver or edge(core, 'recurse_x') != resolver:
        raise ValueError('Bridge and Corduit must share RecurseX')
    if (edge(core, 'courierust') != identities['courierust']
            or edge(resolver, 'courierust') != identities['courierust']):
        raise ValueError('Corduit and RecurseX must share the Courierust socket factory')
    # Metadata is deliberately not filtered by the host platform. This checks
    # Android FFI types even when CI runs on a desktop host.
    if edge(bridge, 'jni') != edge(core, 'jni'):
        raise ValueError('Bridge and Corduit must share the Android JNI crate')
    calivene = edge(bridge, 'calivene')
    if calivene != identities['calivene']:
        raise ValueError('Bridge must use the locked Calivene runtime')
    if edge(bridge, 'tokio') != identities['tokio'] or edge(calivene, 'tokio') != identities['tokio']:
        raise ValueError('ArcadiaPlus and Calivene must share Tokio')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--offline', action='store_true')
    parser.add_argument('--sibling-corduit', action='store_true',
                        help='Require ../Corduit and verify the remaining registry dependencies')
    options = parser.parse_args()
    rust = Path(__file__).resolve().parents[1] / 'rust'
    manifest = read_toml(rust / 'Cargo.toml')
    validate_manifest(manifest)
    expected = validate_lock(read_toml(rust / 'Cargo.lock'))
    command = ['cargo']
    sibling = None
    if options.sibling_corduit:
        sibling = rust.parent.parent / 'Corduit' / 'Cargo.toml'
        expected['corduit'] = read_toml(sibling)['package']['version']
        command.extend(['--config', str(rust.parent / '.cargo/sibling-corduit.toml')])
    command.extend(['metadata', '--manifest-path', str(rust / 'Cargo.toml'),
                    '--format-version=1', '--locked', '--all-features'])
    if options.offline:
        command.append('--offline')
    result = subprocess.run(command, cwd=rust.parent, check=True, capture_output=True, text=True, encoding='utf-8')
    validate_graph(json.loads(result.stdout), expected, sibling=sibling)
    for name, version in expected.items():
        if name == 'corduit' and sibling is not None:
            print(f'{name} {version}: {sibling}')
        else:
            print(f'{name} {version}: one checksummed crates.io package')
    print('Corduit tunnel backend, shared NextJson, RecurseX, Courierust, Android JNI and Tokio verified')


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        print(f'Engine dependency check failed: {error}', file=sys.stderr)
        if isinstance(error, subprocess.CalledProcessError) and error.stderr:
            print(error.stderr, file=sys.stderr)
        sys.exit(1)
