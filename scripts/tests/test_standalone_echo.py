from pathlib import Path
import sys
import unittest
from unittest.mock import patch

with patch.object(sys, 'path', [str(Path(__file__).resolve().parents[1]), *sys.path]):
    import benchmark_standalone_windows as benchmark


class FragmentedEcho:
    def __init__(self):
        self.messages = 0
        self.pending = bytearray()

    def sendall(self, data):
        self.messages += 1
        self.pending.extend(data)

    def recv(self, size):
        count = min(size, 83)
        chunk = self.pending[:count]
        del self.pending[:count]
        return chunk


class StandaloneEchoTest(unittest.TestCase):
    def test_verified_rate_counts_one_payload_and_excludes_warmup(self):
        peer = FragmentedEcho()
        timestamps = [0, 800000, 1000000, 1000001, 1001001, 1001002, 1004002, 1010000]
        with patch.object(benchmark.time, 'perf_counter_ns', side_effect=timestamps):
            sample = benchmark.timed_echoes(peer, 256, 1, 2)
        self.assertEqual(peer.messages, 3)
        self.assertFalse(peer.pending)
        self.assertEqual(sample['n'], 2)
        self.assertEqual(sample['medianUs'], 2)
        self.assertEqual(sample['p95Us'], 3)
        self.assertEqual(sample['elapsedNs'], 10000)
        self.assertEqual(sample['verifiedMiBPerSecond'], 48.828125)

    def test_corrupt_or_truncated_echo_cannot_produce_a_sample(self):
        for payload, error in ((bytes(256), ValueError), (b'', EOFError)):
            peer = FragmentedEcho()
            with patch.object(peer, 'recv', return_value=payload), self.assertRaises(error):
                benchmark.timed_echoes(peer, 256, 0, 1)
