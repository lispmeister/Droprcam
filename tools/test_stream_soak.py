"""Regression tests for the timestamp and progress failures in the Dec 6 soak."""

import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest


script = Path(__file__).with_name("stream-soak.py")
spec = importlib.util.spec_from_file_location("stream_soak", script)
soak = importlib.util.module_from_spec(spec)
spec.loader.exec_module(soak)


class MonitorTest(unittest.TestCase):
    def test_interleaved_warning_incomplete_progress_and_clock_jumps(self):
        with tempfile.TemporaryDirectory() as work:
            ffmpeg = Path(work) / "ffmpeg"
            ffmpeg.write_text("""#!/bin/sh
printf '[null @ test] ' >&2
printf 'frame=29\\nout_time_us=2000000\\nprogress=continue\\n'
printf 'non monotonically increasing dts\\n' >&2
printf 'out_time_us=3000000\\nprogress=continue\\n'
printf 'frame=58\\nout_time_us=35795394500\\nprogress=continue\\n'
printf 'frame=87\\nout_time_us=-59000000\\nprogress=continue\\n'
printf 'frame=116\\nout_time_us=-57000000\\nprogress=end\\n'
""")
            ffmpeg.chmod(0o700)
            stats = dict(sessions=1, ffmpeg_warnings=0, frames=0, media_us=0,
                         timestamp_jumps=0, invalid_progress=0)
            events = []
            reason = soak.decode(str(ffmpeg), "localhost", time.monotonic() + 10, stats,
                                 lambda kind, **fields: events.append((kind, fields)))
            self.assertIn("early EOF", reason)
            self.assertEqual(stats["frames"], 116)
            self.assertEqual(stats["media_us"], 4_000_000)
            self.assertEqual(stats["invalid_progress"], 1)
            self.assertEqual(stats["timestamp_jumps"], 2)
            self.assertEqual([e["message"] for k, e in events if k == "ffmpeg_warning"],
                             ["[null @ test] non monotonically increasing dts"])

    def test_launch_failure_still_writes_summary(self):
        with tempfile.TemporaryDirectory() as work:
            output = Path(work) / "run"
            proc = subprocess.run([sys.executable, str(script), "--ffmpeg",
                                   str(output / "absent"), "--output", str(output)],
                                  capture_output=True)
            self.assertEqual(proc.returncode, 1)
            summary = json.loads((output / "summary.json").read_text())
            self.assertEqual(summary["result"], "monitor error")
            self.assertIn("FileNotFoundError", summary["monitor_error"])


if __name__ == "__main__":
    unittest.main()
