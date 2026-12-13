#!/usr/bin/env python3
"""Unit and live TCP pairing tests for Pocket Harness in loom-cli.py."""
import base64
import importlib.util
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import unittest
from urllib.parse import parse_qs, urlsplit

LOOM_CLI = Path(__file__).resolve().parent.parent / 'loom-cli.py'
_spec = importlib.util.spec_from_file_location('loom_cli', LOOM_CLI)
loom_cli = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(loom_cli)


def fake_pub(seed_byte, ktype='ssh-ed25519'):
    blob = base64.b64encode(bytes([seed_byte]) * 32).decode('ascii')
    return f'{ktype} {blob}'


class PocketHarnessPairTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.auth = self.root / 'authorized_keys'
        self.host_pub = self.root / 'ssh_host_ed25519_key.pub'
        self.host_pub.write_text(fake_pub(1) + ' root@work\n', encoding='utf-8')

    def tearDown(self):
        self.tmp.cleanup()

    def test_upsert_deduplicates_re_pair_and_preserves_other_keys_without_trailing_newline(self):
        # Existing authorized_keys lacks trailing newline + has an unrelated key
        self.auth.write_text(fake_pub(9) + ' othman@laptop', encoding='utf-8')
        k1 = fake_pub(2)
        line1 = loom_cli._format_authorized_line(k1, 'iphone')
        loom_cli._upsert_paired_phone(self.auth, line1)
        # Re-pair the exact same key with a new device name -> updates in-place, no duplicate!
        line2 = loom_cli._format_authorized_line(k1, 'iphone-renamed')
        loom_cli._upsert_paired_phone(self.auth, line2)
        lines = self.auth.read_text(encoding='utf-8').splitlines()
        self.assertEqual(len(lines), 2)
        self.assertIn('othman@laptop', lines[0])
        self.assertIn('pocket-harness:iphone-renamed', lines[1])
        self.assertEqual(os.stat(self.auth).st_mode & 0o777, 0o600)
        phones = loom_cli.list_paired_phones(self.auth)
        self.assertEqual(len(phones), 1)
        self.assertEqual(phones[0]['device'], 'iphone-renamed')

    def test_revoke_matches_exact_device_name_only(self):
        k1 = fake_pub(3)
        k2 = fake_pub(4, 'ecdsa-sha2-nistp256')
        loom_cli._upsert_paired_phone(self.auth, loom_cli._format_authorized_line(k1, 'phone'))
        loom_cli._upsert_paired_phone(self.auth, loom_cli._format_authorized_line(k2, 'phone-pro'))
        self.assertEqual(len(loom_cli.list_paired_phones(self.auth)), 2)

        rc = loom_cli.cmd_pair(['--authorized-keys', str(self.auth), '--revoke', 'phone'])
        self.assertEqual(rc, 0)
        remaining = loom_cli.list_paired_phones(self.auth)
        self.assertEqual(len(remaining), 1)
        self.assertEqual(remaining[0]['device'], 'phone-pro')

    def test_rejects_malformed_keys_and_unsupported_types(self):
        with self.assertRaises(RuntimeError):
            loom_cli._format_authorized_line('ssh-ed25519 not!valid!base64', 'phone')
        with self.assertRaises(RuntimeError):
            loom_cli._format_authorized_line('ssh-dss AAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'phone')
        with self.assertRaises(RuntimeError):
            loom_cli._format_authorized_line('ssh-ed25519 AAAA', 'phone')

    def test_list_paired_phones_tolerates_corrupt_line(self):
        self.auth.write_text(
            'ssh-ed25519 AAAA pocket-harness:corrupt\n'
            + loom_cli._format_authorized_line(fake_pub(5), 'healthy') + '\n',
            encoding='utf-8',
        )
        phones = loom_cli.list_paired_phones(self.auth)
        self.assertEqual(len(phones), 2)
        self.assertEqual(phones[0]['device'], 'corrupt')
        self.assertEqual(phones[0]['fp'], '?')
        self.assertEqual(phones[1]['device'], 'healthy')
        self.assertTrue(phones[1]['fp'].startswith('SHA256:'))

    def test_live_tcp_pair_window_wrong_code_then_success_and_re_pair_dedup(self):
        phone_key = fake_pub(7)
        for attempt_dev in ('my-phone', 'my-phone-v2'):
            with subprocess.Popen(
                [sys.executable, str(LOOM_CLI), 'pair',
                 '--listen', '127.0.0.1', '--host-key', str(self.host_pub),
                 '--authorized-keys', str(self.auth),
                 '--auto-approve', '--uri-only', '--timeout', '15'],
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
            ) as proc:
                try:
                    uri = proc.stdout.readline().strip()
                    self.assertTrue(uri.startswith('ph://pair?'), f'Unexpected URI: {uri!r}')
                    qs = parse_qs(urlsplit(uri).query)
                    code = qs['code'][0]
                    host, port_s = qs['inbox'][0].split(':')
                    port = int(port_s)

                    # Prematurely dropped probe does not crash the window
                    with socket.create_connection((host, port), timeout=5) as s:
                        s.sendall(b'not-json')

                    # Wrong code refused
                    with socket.create_connection((host, port), timeout=5) as s:
                        s.sendall((json.dumps({'code': '000000', 'key': phone_key, 'device': attempt_dev}) + '\n').encode())
                        resp = json.loads(s.recv(4096).decode())
                        self.assertFalse(resp['ok'])

                    # Correct code accepted
                    with socket.create_connection((host, port), timeout=5) as s:
                        s.sendall((json.dumps({'code': code, 'key': phone_key, 'device': attempt_dev}) + '\n').encode())
                        resp = json.loads(s.recv(4096).decode())
                        self.assertTrue(resp['ok'])

                    self.assertEqual(proc.wait(timeout=5), 0)
                finally:
                    if proc.poll() is None:
                        proc.terminate()
                        proc.wait(timeout=3)

        # After pairing twice with the same phone key, only ONE line exists!
        phones = loom_cli.list_paired_phones(self.auth)
        self.assertEqual(len(phones), 1)
        self.assertEqual(phones[0]['device'], 'my-phone-v2')
        raw_lines = self.auth.read_text(encoding='utf-8').splitlines()
        self.assertEqual(len(raw_lines), 1)


if __name__ == '__main__':
    unittest.main()
