import contextlib
import io
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import retry_gradle_network as retry


class GradleNetworkRetryTests(unittest.TestCase):
    def test_retries_the_reported_429_and_preserves_command_arguments(self):
        command = ['flutter', 'build', 'apk', '--debug', '--no-pub']
        with (
            patch.object(retry, 'run_command', side_effect=[(1, True), (1, True), (0, False)]) as run,
            patch.object(retry.time, 'sleep') as sleep,
            contextlib.redirect_stdout(io.StringIO()),
        ):
            self.assertEqual(retry.run_with_retry(command), 0)
        self.assertEqual([call.args for call in run.call_args_list], [(command,)] * 3)
        self.assertEqual([call.args[0] for call in sleep.call_args_list], [20, 60])

    def test_ordinary_failures_stop_immediately(self):
        with (
            patch.object(retry, 'run_command', return_value=(7, False)) as run,
            patch.object(retry.time, 'sleep') as sleep,
        ):
            self.assertEqual(retry.run_with_retry(['gradle']), 7)
        run.assert_called_once()
        sleep.assert_not_called()

    def test_retry_budget_is_bounded(self):
        with (
            patch.object(retry, 'run_command', return_value=(3, True)) as run,
            patch.object(retry.time, 'sleep') as sleep,
            contextlib.redirect_stdout(io.StringIO()),
        ):
            self.assertEqual(retry.run_with_retry(['gradle']), 3)
        self.assertEqual(run.call_count, 4)
        self.assertEqual([call.args[0] for call in sleep.call_args_list], [20, 60, 120])

    def test_classifies_gradle_http_messages(self):
        for log in (
            b'Received status code 429 from server: Too Many Requests',
            b'Server returned HTTP response code: 503 for URL: https://repo.example/gradle.zip',
            b'HTTP 502 Bad Gateway',
        ):
            self.assertIsNotNone(retry.TRANSIENT_HTTP_ERROR.search(log))
        for log in (
            b'Received status code 404 from server: Not Found',
            b'Received status code 401 from server: Unauthorized',
            b'Build failed with 429 compilation errors',
        ):
            self.assertIsNone(retry.TRANSIENT_HTTP_ERROR.search(log))
