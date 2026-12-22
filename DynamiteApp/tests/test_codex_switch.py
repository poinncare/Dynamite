"""Fixture-only tests. Never launch Desktop, inspect processes or touch user data."""
import base64
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "DynamiteXPCHelper/CodexSwitcher"))
import switch as backend


def auth(account, token="fixture"):
    claims = {"https://api.openai.com/auth": {"chatgpt_user_id": "user-" + account,
                                             "chatgpt_account_id": account}}
    payload = base64.urlsafe_b64encode(json.dumps(claims).encode()).decode()
    return json.dumps({"tokens": {"account_id": account, "access_token": token,
                                 "refresh_token": "fixture", "id_token": f"x.{payload}.x"}})


class Selection(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        self.registry = root / "registry"
        self.native = root / "auth.json"
        self.config = root / "config.toml"
        self.state = root / "state"
        self.quit = Mock()
        self.launch = Mock()
        self.stop = Mock()
        self.startPatcher = patch.multiple(
            backend, create=True, NATIVE_AUTH_PATH=self.native, NATIVE_CONFIG_PATH=self.config,
            NATIVE_GLOBAL_STATE_PATH=self.state, ORCA_DATA_PATHS=[self.registry],
            ACCOUNTS_ROOT=root, DESKTOP=root / "Desktop.app", stop_desktop_codex_server=self.stop,
            desktop_codex_server_pids=Mock(return_value=[]), subprocess=Mock(run=self.launch))
        self.startPatcher.start()
        self.addCleanup(self.startPatcher.stop)
        self.native.write_text(auth("first", "fresh"))
        self.config.write_text('model = "chosen"\n')
        self.records = []
        for key, account in (("A", "first"), ("B", "second")):
            home = root / key / "home"
            home.mkdir(parents=True)
            (home / "auth.json").write_text(auth(account))
            self.records.append({"id": key, "providerAccountId": account})
        self.registry.write_text(json.dumps({"settings": {"codexManagedAccounts": self.records}}))
        self.saved = root / "A/home/auth.json"
        self.target = root / "B/home/auth.json"

    def test_exact_switch(self):
        owner = backend.renderer_owner_key(("user-first", "first"))
        self.state.write_text(json.dumps({backend.PERSISTED_ATOMS_KEY: {"projects": ["fixture"]},
                                          backend.ACCOUNT_RENDERER_STATE_KEY: {"owner": owner, "inactive": {}}}))
        self.quit.side_effect = lambda: self.native.write_text(auth("first", "final"))
        backend.select_account("B", "second", self.quit)
        self.assertEqual(self.saved.read_text(), auth("first", "final"))
        self.assertEqual(self.native.read_text(), auth("second"))
        self.assertEqual(self.config.read_text(), 'model = "chosen"\n')
        data = json.loads(self.state.read_text())
        self.assertEqual(data[backend.PERSISTED_ATOMS_KEY]["projects"], ["fixture"])
        self.assertEqual(data[backend.ACCOUNT_RENDERER_STATE_KEY]["owner"],
                         backend.renderer_owner_key(("user-second", "second")))
        self.launch.assert_called_once()

    def test_active(self):
        for key in ("A", ""):
            backend.select_account(key, "first", self.quit)
        self.quit.assert_not_called()
        self.assertEqual(self.native.read_text(), auth("first", "fresh"))
        self.assertEqual(self.launch.call_count, 2)

    def test_unregistered_native(self):
        self.registry.unlink()
        backend.select_account("", "first", self.quit)
        self.quit.assert_not_called()
        self.launch.assert_called_once()

    def test_ambiguous_or_changed_registry(self):
        self.records.append({"id": "C", "providerAccountId": "second"})
        self.registry.write_text(json.dumps({"settings": {"codexManagedAccounts": self.records}}))
        with self.assertRaises(ValueError):
            backend.select_account("B", "second", self.quit)
        self.quit.assert_not_called()
        self.launch.assert_not_called()

    def test_target_changes_during_shutdown(self):
        self.quit.side_effect = lambda: self.target.write_text(auth("other"))
        with self.assertRaises(ValueError):
            backend.select_account("B", "second", self.quit)
        self.launch.assert_not_called()
        self.assertEqual(self.native.read_text(), auth("first", "fresh"))

    def test_external(self):
        self.config.write_text('model_provider = "openrouter"\nmodel = "other"\nmodel_catalog_json = "old"')
        backend.select_account("A", "first", self.quit)
        self.stop.assert_called_once()
        self.assertEqual(backend.tomllib.loads(self.config.read_text()),
                         {"model_provider": "openai", "model": "gpt-5.6-luna"})

    def test_reject_before_quit(self):
        for key, provider in [("", "second"), ("A", "second"), ("missing", "first"), ("../A", "first")]:
            with self.assertRaises(ValueError):
                backend.select_account(key, provider, self.quit)
        for invalid in (auth("wrong"), auth("second", ""), "{}"):
            self.target.write_text(invalid)
            with self.assertRaises((ValueError, KeyError)):
                backend.select_account("B", "second", self.quit)
        self.target.write_text(auth("second"))
        self.config.write_text("[broken")
        with self.assertRaises(ValueError):
            backend.select_account("B", "second", self.quit)
        self.quit.assert_not_called()
        self.launch.assert_not_called()
        self.assertEqual(self.native.read_text(), auth("first", "fresh"))

    def test_wrong_workspace(self):
        self.config.write_text('forced_login_workspace_id = "first"')
        with self.assertRaises(ValueError):
            backend.select_account("B", "second", self.quit)
        self.quit.assert_not_called()
        self.launch.assert_not_called()

    def test_rollback(self):
        self.launch.side_effect = OSError()
        with self.assertRaises(OSError):
            backend.select_account("B", "second", self.quit)
        self.assertEqual(self.native.read_text(), auth("first", "fresh"))
        self.assertEqual(self.saved.read_text(), auth("first"))


if __name__ == "__main__":
    unittest.main()
