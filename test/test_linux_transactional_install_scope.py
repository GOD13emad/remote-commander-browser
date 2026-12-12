#!/usr/bin/env python3
"""Hermetic path scope tests; no privileged sandbox, install, or GUI."""
import importlib.util
import os
import pwd
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts" / "linux_transactional_install.py"
SPEC = importlib.util.spec_from_file_location("browser_linux_txn_scope", SCRIPT)
MOD = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MOD)


class InstallScopeTest(unittest.TestCase):
    def test_owner_app_namespace_permitted(self):
        approved = Path(pwd.getpwuid(os.getuid()).pw_dir).resolve() / ".local" / "share" / "chatgpt-cef-v2"
        fixture = ROOT / "test" / "linux-swap-fixture-r1"
        for candidate in (approved, approved / "runtime-v0.8.3"):
            MOD.validate_install_namespace(candidate, fixture)

    def test_private_qa_fixture_permitted_but_not_fixture_itself(self):
        fixture = ROOT / "test" / "linux-swap-fixture-r1"
        MOD.validate_install_namespace(fixture / "case-123" / "app", fixture)
        with self.assertRaisesRegex(MOD.InstallError, "INSTALL_ROOT_OUTSIDE_PRIVATE_SCOPE"):
            MOD.validate_install_namespace(fixture, fixture)

    def test_other_owned_directories_and_prefix_siblings_rejected(self):
        fixture = ROOT / "test" / "linux-swap-fixture-r1"
        home = Path(pwd.getpwuid(os.getuid()).pw_dir).resolve()
        candidates = (home / ".ssh", home / "Documents", home / ".local" / "share" / "other-app",
                      home / ".local" / "share" / "chatgpt-cef-v2evil",
                      fixture.parent / "linux-swap-fixture-r1-escape")
        for candidate in candidates:
            with self.subTest(path=candidate):
                with self.assertRaisesRegex(MOD.InstallError, "INSTALL_ROOT_OUTSIDE_PRIVATE_SCOPE"):
                    MOD.validate_install_namespace(candidate, fixture)

    def test_home_environment_cannot_redirect_install_scope(self):
        from unittest import mock
        fixture = ROOT / "test" / "linux-swap-fixture-r1"
        with mock.patch.dict(os.environ, {"HOME": "/tmp/attacker-chosen-home"}):
            with self.assertRaisesRegex(MOD.InstallError, "INSTALL_ROOT_OUTSIDE_PRIVATE_SCOPE"):
                MOD.validate_install_namespace(
                    Path("/tmp/attacker-chosen-home/.local/share/chatgpt-cef-v2"), fixture)

    def test_traversal_normalized_before_scope_check(self):
        fixture = ROOT / "test" / "linux-swap-fixture-r1"
        approved = Path(pwd.getpwuid(os.getuid()).pw_dir).resolve() / ".local" / "share" / "chatgpt-cef-v2"
        escaped = (approved / ".." / ".." / ".." / ".ssh").resolve(strict=False)
        with self.assertRaisesRegex(MOD.InstallError, "INSTALL_ROOT_OUTSIDE_PRIVATE_SCOPE"):
            MOD.validate_install_namespace(escaped, fixture)


if __name__ == "__main__":
    unittest.main()
