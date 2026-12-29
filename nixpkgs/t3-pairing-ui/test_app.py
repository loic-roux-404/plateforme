#!/usr/bin/env python3
"""Tests for the T3 pairing page; never invokes a real T3 server.

Run from this directory: python -m unittest discover -v
(the nix build runs them in checkPhase with flask + waitress on PATH).
"""

import json
import os
import sys
import tempfile
import unittest
from pathlib import Path

from app import create_app, local_base_url

PAGE_HEADER = {"X-Requested-With": "t3-pairing"}


class PairingPageTest(unittest.TestCase):
    def setUp(self):
        self.tempdir = tempfile.TemporaryDirectory()
        self.addCleanup(self.tempdir.cleanup)
        root = Path(self.tempdir.name)
        self.log = root / "argv.log"
        fake_t3 = root / "t3"
        fake_t3.write_text(
            f"#!{sys.executable}\n"
            "import json, os, sys\n"
            "with open(os.environ['FAKE_T3_LOG'], 'a') as stream:\n"
            "    stream.write(json.dumps(sys.argv[1:]) + '\\n')\n"
            "print(json.dumps({'credential': 'TEST-TOKEN', 'expiresAt': '2026-12-25T00:00:00Z', "
            "'pairUrl': 'https://t3.mesh.example/pair#token=TEST-TOKEN'}))\n",
            encoding="utf-8",
        )
        fake_t3.chmod(0o755)
        os.environ["FAKE_T3_LOG"] = str(self.log)
        self.fake_t3 = str(fake_t3)
        self.client = create_app(self.fake_t3, "https://t3.mesh.example").test_client()

    def test_page_and_mint(self):
        with self.client.get("/") as page:
            self.assertEqual(page.status_code, 200)
            text = page.get_data(as_text=True)
            self.assertIn("one-time", text)
            self.assertIn("ops-only NetBird", text)
            self.assertIn('href="style.css"', text)
            self.assertIn('src="app.js"', text)
            self.assertNotIn("unsafe-inline", page.headers["Content-Security-Policy"])

        response = self.client.post("/mint", json={"label": "phone"}, headers=PAGE_HEADER)
        self.assertEqual(response.status_code, 200)
        payload = response.get_json()
        self.assertEqual(payload["credential"], "TEST-TOKEN")
        self.assertEqual(payload["pairUrl"], "https://t3.mesh.example/pair#token=TEST-TOKEN")
        argv = json.loads(self.log.read_text().splitlines()[0])
        self.assertEqual(
            argv,
            ["auth", "pairing", "create", "--ttl", "5m", "--label", "phone",
             "--base-url", "https://t3.mesh.example", "--json"],
        )

    def test_mint_prints_a_loopback_link_for_the_same_token(self):
        client = create_app(
            self.fake_t3, "https://t3.mesh.example", "http://127.0.0.1:3773"
        ).test_client()
        response = client.post("/mint", json={"label": "mac"}, headers=PAGE_HEADER)
        self.assertEqual(response.status_code, 200)
        payload = response.get_json()
        self.assertEqual(payload["pairUrl"], "https://t3.mesh.example/pair#token=TEST-TOKEN")
        self.assertEqual(payload["localPairUrl"], "http://127.0.0.1:3773/pair#token=TEST-TOKEN")
        # One credential, two origins: the second link must not mint again.
        self.assertEqual(len(self.log.read_text().splitlines()), 1)

    def test_no_loopback_link_when_not_configured(self):
        response = self.client.post("/mint", json={"label": "phone"}, headers=PAGE_HEADER)
        self.assertNotIn("localPairUrl", response.get_json())

    def test_local_base_url_accepts_only_loopback_http(self):
        for value in ("http://127.0.0.1:3773", "http://localhost:3773", "http://[::1]:3773"):
            self.assertEqual(local_base_url(value), value)
        self.assertEqual(local_base_url("http://127.0.0.1:3773/"), "http://127.0.0.1:3773")
        for value in (
            "https://127.0.0.1:3773",  # loopback serves plain http
            "http://mac.mesh.example",  # clear-text token off the machine
            "http://100.94.105.4:3773",
            "http://127.0.0.1.evil.example:3773",
            "ftp://127.0.0.1:3773",
        ):
            with self.assertRaises(ValueError, msg=value):
                local_base_url(value)

    def test_static_assets_are_served_locally(self):
        for asset in ("/style.css", "/app.js"):
            with self.client.get(asset) as response:
                self.assertEqual(response.status_code, 200)

    def test_mint_requires_page_header(self):
        response = self.client.post("/mint", json={})
        self.assertEqual(response.status_code, 403)
        self.assertFalse(self.log.exists())

    def test_mint_requires_json_content_type(self):
        response = self.client.post("/mint", data="{}", content_type="text/plain", headers=PAGE_HEADER)
        self.assertEqual(response.status_code, 415)
        self.assertFalse(self.log.exists())

    def test_mint_rejects_non_object_json(self):
        response = self.client.post("/mint", json=[], headers=PAGE_HEADER)
        self.assertEqual(response.status_code, 400)
        self.assertFalse(self.log.exists())

    def test_mint_rejects_unsafe_label(self):
        # Shell metacharacters, flag injection, overlong and empty labels must
        # never reach the T3 CLI.
        for label in ("phone; rm -rf /", "$(reboot)", "--ttl=1h", "a" * 33, ""):
            response = self.client.post("/mint", json={"label": label}, headers=PAGE_HEADER)
            self.assertEqual(response.status_code, 400, label)
        self.assertFalse(self.log.exists())

    def test_healthz(self):
        self.assertEqual(self.client.get("/healthz").get_data(), b"ok\n")

    def test_unknown_path_is_json_404(self):
        response = self.client.get("/nope")
        self.assertEqual(response.status_code, 404)
        self.assertEqual(response.get_json(), {"error": "not found"})


if __name__ == "__main__":
    unittest.main()
