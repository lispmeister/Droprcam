"""Render the production boot hook from a legacy fixture without a sibling checkout."""
from pathlib import Path
import subprocess
import tempfile
import unittest

RENDER = Path(__file__).resolve().parents[1] / "network" / "prepare-boot-hook.sh"
LEGACY = """#!/bin/sh
/usr/sbin/telnetd -l /bin/sh &
if [ ! -f /mnt/dropcam/dropbear_host_key ]; then
  /bin/dropbearkey -t rsa -f /mnt/dropcam/dropbear_host_key
fi
/sbin/dropbear -B -r /mnt/dropcam/dropbear_host_key
/root/droprcam
"""


class BootHookTest(unittest.TestCase):
    def test_legacy_to_usb_only_is_idempotent(self):
        with tempfile.TemporaryDirectory() as work:
            hook = Path(work) / "ie_auto.sh"
            hook.write_text(LEGACY)
            prepared = subprocess.check_output([RENDER, hook], text=True)
            self.assertNotIn("/usr/sbin/telnetd", prepared)
            self.assertNotIn("/sbin/dropbear -B", prepared)
            self.assertEqual(prepared.count("/usr/local/bin/usb-telnet "), 1)
            self.assertIn("dropbear -s -j -k -p 22 -r /mnt/dropcam/dropbear_ed25519_host_key", prepared)
            self.assertIn("ifconfig usb0 192.168.75.2", prepared)
            self.assertIn("/root/droprcam\n", prepared)
            hook.write_text(prepared)
            subprocess.run(["sh", "-n", hook], check=True)
            self.assertEqual(subprocess.check_output([RENDER, hook], text=True), prepared)

    def test_unrecognized_additional_listener_rejected(self):
        with tempfile.TemporaryDirectory() as work:
            hook = Path(work) / "ie_auto.sh"
            hook.write_text(LEGACY + "telnetd -p 23 &\n")
            result = subprocess.run([RENDER, hook], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Unrecognized Telnet startup", result.stderr)
