"""Read the stable pubspec version and print the shared Android and HarmonyOS version code."""

from pathlib import Path
import re


def version_info(pubspec):
    versions = re.findall(r'^version:[ \t]*([0-9]+\.[0-9]+\.[0-9]+)(?:\+([0-9]+))?[ \t]*\r?$', pubspec, re.M)
    if len(versions) != 1:
        raise ValueError('Expected one MAJOR.MINOR.PATCH[+BUILD] version in pubspec.yaml')
    base, build = versions[0]
    major, minor, patch = map(int, base.split('.'))
    revision = int(build or 1)
    code = major * 100_000_000 + minor * 1_000_000 + patch * 10_000 + revision
    if minor > 99 or patch > 99 or revision > 9999 or not 1 <= code <= 2_100_000_000:
        raise ValueError('Version does not fit the mobile version code')
    return base, revision, code


def project_version():
    return version_info((Path(__file__).resolve().parents[1] / 'pubspec.yaml').read_text('utf8'))


if __name__ == '__main__':
    print(project_version()[2])
