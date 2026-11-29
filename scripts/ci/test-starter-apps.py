#!/usr/bin/env python3
"""Check Starter's catalog, read-only planner, and package transaction boundary."""

import importlib.machinery
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from contextlib import redirect_stdout
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[2]
HELPER = ROOT / "quickshell/scripts/system/nyvorel-starter"
LOADER = importlib.machinery.SourceFileLoader("starter", str(HELPER))
SPEC = importlib.util.spec_from_loader(LOADER.name, LOADER)
STARTER = importlib.util.module_from_spec(SPEC)
LOADER.exec_module(STARTER)


def result(stdout="", code=0):
    return subprocess.CompletedProcess([], code, stdout, "")


class StarterTests(unittest.TestCase):
    def setUp(self):
        self.catalog = STARTER.read_catalog()

    def test_defaults_are_optional_and_do_not_change_base_setup(self):
        self.assertEqual(
            {app["id"] for app in self.catalog.values() if app.get("recommended")},
            {"calculator", "ark", "okular"},
        )
        self.assertEqual(
            {app["id"] for app in self.catalog.values() if app["category"] == "base"},
            {"firefox", "dolphin", "kitty"},
        )
        core = (ROOT / "setup.sh").read_text().split("core=(\n", 1)[1].split("\n)", 1)[0].split()
        self.assertTrue({"firefox", "dolphin", "kitty"}.issubset(core))
        self.assertTrue({"gnome-calculator", "ark", "okular"}.isdisjoint(core))
        rows = json.loads(STARTER.CATALOG.read_text())
        self.assertEqual(len(rows), len(self.catalog))
        self.assertGreaterEqual(sum(app["category"] != "base" for app in rows), 50)
        for app in rows:
            self.assertTrue(app["packages"])
            for package in app["packages"]:
                self.assertRegex(package, r"^[a-z0-9][a-z0-9._+-]*$")

    def test_welcome_navigation_labels_are_available_in_each_bundled_locale(self):
        keys = {"System language", "Step %1 of %2", "Make it yours", "Choose apps",
                "Ready", "Back", "Continue", "Skip for now", "Review selection"}
        for path in (ROOT / "quickshell/translations").glob("*.json"):
            if path.stem == "en_US":
                continue
            translations = json.loads(path.read_text())
            with self.subTest(locale=path.stem):
                self.assertTrue(keys.issubset(translations))
                for marker in ("%1", "%2"):
                    self.assertIn(marker, translations["Step %1 of %2"])

    def test_listing_and_planning_use_only_local_official_package_data(self):
        with patch.object(STARTER, "run_pacman", side_effect=[
            result("firefox\ntesseract\n"),
            result("extra tesseract-data-eng 1\ncustom tesseract-data-eng 2\nextra ark 2\n"),
        ]) as pacman:
            self.assertEqual(STARTER.targets_for(self.catalog, ["ocr", "ark", "ark"]),
                             ["extra/tesseract-data-eng", "extra/ark"])
        self.assertEqual([call.args for call in pacman.call_args_list],
                         [("-Qq",), ("-Sl", "core", "extra")])
        with patch.object(STARTER, "run_pacman", return_value=result("127\n269\n")) as pacman:
            self.assertEqual(STARTER.estimate(["extra/ark"]), 396)
        pacman.assert_called_once_with("-Sup", "--needed", "--print-format", "%s", "--", "extra/ark")

    def test_unknown_or_base_targets_are_never_passed_to_pacman(self):
        with patch.object(STARTER, "package_state") as state:
            for selection in ([], ["firefox"], ["--noconfirm"], ["https://example.com/package"]):
                with self.assertRaisesRegex(RuntimeError, "Starter catalog"):
                    STARTER.targets_for(self.catalog, selection)
        state.assert_not_called()

    def test_missing_repo_and_unknown_estimate(self):
        with patch.object(STARTER, "package_state", return_value=(set(), {}, False)):
            with self.assertRaisesRegex(RuntimeError, "local Arch package lists"):
                STARTER.targets_for(self.catalog, ["ark"])
        with patch.object(STARTER, "package_state", return_value=(set(), {}, True)):
            with self.assertRaisesRegex(RuntimeError, "official Arch repositories"):
                STARTER.targets_for(self.catalog, ["ark"])
        with patch.object(STARTER, "run_pacman", return_value=result("unexpected provider prompt\n")):
            self.assertIsNone(STARTER.estimate(["extra/ark"]))

    def test_transaction_is_interactive_and_never_performs_partial_updates(self):
        with tempfile.TemporaryDirectory() as runtime, \
                patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime}), \
                patch.object(STARTER.sys, "argv", [str(HELPER), "transaction", "ark"]), \
                patch.object(STARTER.os, "geteuid", return_value=1000), \
                patch.object(STARTER, "package_state", return_value=(set(), {"ark": "extra"}, True)), \
                patch.object(STARTER.subprocess, "run", return_value=result()) as run, \
                redirect_stdout(io.StringIO()):
            self.assertEqual(STARTER.main(), 0)
        run.assert_called_once_with(
            ["/usr/bin/sudo", "/usr/bin/pacman", "-Syu", "--needed", "--", "extra/ark"], check=False)

    def test_review_launches_a_separate_terminal_without_running_sudo(self):
        with tempfile.TemporaryDirectory() as runtime, \
                patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime}), \
                patch.object(STARTER.sys, "argv", [str(HELPER), "launch", "ark"]), \
                patch.object(STARTER.os, "geteuid", return_value=1000), \
                patch.object(STARTER, "package_state", return_value=(set(), {"ark": "extra"}, True)), \
                patch.object(STARTER.shutil, "which", side_effect=lambda path: path), \
                patch.object(STARTER.subprocess, "Popen") as spawn, \
                patch.object(STARTER.subprocess, "run") as run, \
                redirect_stdout(io.StringIO()) as output:
            self.assertEqual(STARTER.main(), 0)
        run.assert_not_called()
        self.assertTrue(spawn.call_args.kwargs["start_new_session"])
        self.assertEqual(spawn.call_args.args[0][-3:], [str(HELPER), "transaction", "ark"])
        self.assertEqual(json.loads(output.getvalue()), {"opened": True})


if __name__ == "__main__":
    unittest.main()
