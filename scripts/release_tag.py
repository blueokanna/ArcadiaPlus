"""Pin or verify a stable release tag against the commit selected by CI."""

import argparse
import re
import subprocess
import sys


def git(*args, capture=False):
    return subprocess.run(['git', *args], stdout=subprocess.PIPE if capture else None,
                          text=True, encoding='utf-8', timeout=60)


def remote_refs(*refs):
    result = git('ls-remote', '--exit-code', 'origin', *refs, capture=True)
    if result.returncode == 2:
        return {}
    result.check_returncode()
    return {ref: sha for sha, ref in (line.split('\t', 1) for line in result.stdout.splitlines())
            if ref in refs}


def tag_commit(ref):
    peeled = f'{ref}^{{}}'
    matches = remote_refs(ref, peeled)
    return matches.get(peeled) or matches.get(ref)


def pin_or_verify(mode, tag, commit, branch):
    ref = f'refs/tags/{tag}'
    try:
        actual = tag_commit(ref)
    except subprocess.SubprocessError as error:
        raise ValueError(f'Could not check remote release tag {tag!r}') from error
    if actual is None:
        if mode == 'verify':
            raise ValueError(f'Remote release tag {tag!r} is missing')
        branch_ref = f'refs/heads/{branch}'
        try:
            head = remote_refs(branch_ref).get(branch_ref)
        except subprocess.SubprocessError as error:
            raise ValueError(f'Could not read the head of the default branch {branch!r}') from error
        if head is None:
            raise ValueError(f'Could not read the head of the default branch {branch!r}')
        if head != commit:
            raise ValueError(f'The default branch moved since dispatch. Start a new release from '
                             f'{branch!r} for its current commit.')
        # Push the selected SHA without force. Re-read the tag even after a
        # failed or timed-out push in case another runner has just created it.
        try:
            pushed = git('push', 'origin', f'{commit}:{ref}').returncode == 0
        except subprocess.TimeoutExpired:
            pushed = False
        if not pushed:
            print(f'Could not create release tag {tag!r}. Checking whether it was created concurrently.',
                  file=sys.stderr)
        try:
            actual = tag_commit(ref)
        except subprocess.SubprocessError as error:
            raise ValueError(f'Could not verify release tag {tag!r} after push') from error
        if actual is None:
            raise ValueError(f'Release tag {tag!r} is unavailable. Check repository tag rules '
                             'and the job\'s contents: write permission.')
    if actual != commit:
        raise ValueError(f'Release tag {tag!r} already points to a different commit ({actual}), '
                         f'expected {commit}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='mode', required=True)
    for name in ('verify', 'pin'):
        command = commands.add_parser(name)
        command.add_argument('tag')
        command.add_argument('commit')
        if name == 'pin':
            command.add_argument('branch')
    args = parser.parse_args()
    if not re.fullmatch(r'v[0-9]+\.[0-9]+\.[0-9]+(?:\+[0-9]+)?', args.tag) or not re.fullmatch(
            r'[0-9a-f]{40}', args.commit):
        parser.error('Expected a stable release tag and a full commit SHA')
    branch = getattr(args, 'branch', None)
    try:
        if branch is not None and (not branch or git('check-ref-format', f'refs/heads/{branch}').returncode):
            parser.error('Expected a valid default branch name')
        pin_or_verify(args.mode, args.tag, args.commit, branch)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f'{error}\n')
    print(f'Verified remote release tag {args.tag} at {args.commit}')


if __name__ == '__main__':
    main()
