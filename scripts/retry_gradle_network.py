"""Retry a Gradle command after transient HTTP download failures."""

import re
import subprocess
import sys
import time
from collections.abc import Sequence


RETRY_DELAYS = (20, 60, 120)
TRANSIENT_HTTP_ERROR = re.compile(
    rb'\b(?:received status code|server returned HTTP response code:|HTTP(?: (?:error|status(?: code)?))?:?)'
    rb'\s+(?:408|429|500|502|503|504)\b',
    re.IGNORECASE,
)


def run_command(command: Sequence[str]) -> tuple[int, bool]:
    transient = False
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as process:
        assert process.stdout is not None
        for line in process.stdout:
            sys.stdout.buffer.write(line)
            sys.stdout.buffer.flush()
            if TRANSIENT_HTTP_ERROR.search(line):
                transient = True
        return process.wait(), transient


def run_with_retry(command: Sequence[str]) -> int:
    for attempt, delay in enumerate(RETRY_DELAYS, start=1):
        status, transient = run_command(command)
        if status == 0 or not transient:
            return status
        print(f'Gradle download failed on attempt {attempt}; retrying in {delay} seconds.', flush=True)
        time.sleep(delay)
    return run_command(command)[0]


def main(argv: Sequence[str]) -> int:
    if not argv:
        print('Usage: retry_gradle_network.py COMMAND [ARGS ...]', file=sys.stderr)
        return 2
    try:
        return run_with_retry(argv)
    except OSError as error:
        print(f'Could not start {argv[0]}: {error}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main(sys.argv[1:]))
