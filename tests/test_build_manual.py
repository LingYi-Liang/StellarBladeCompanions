"""Verify pure-Lua manual archive packaging, stable aliases, and sc_config.lua parity."""

import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import build as build_tool


class ManualPackagingTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.work = Path(self.temp.name)

    def test_manual_archive_is_pure_text_and_mod_archive_stays_clean(self):
        payload = self.work / "mod" / "StellarCompanions"
        build_tool.copy_mod(ROOT / "runtime", payload, "2.3.7")
        mod_zip = self.work / "StellarCompanions-2.3.7-mod.zip"
        build_tool.make_archive(mod_zip, payload)

        with ZipFile(mod_zip) as archive:
            mod_names = set(archive.namelist())
        self.assertNotIn("Runtime/config.json", mod_names)
        self.assertNotIn("HOW_TO_CHANGE_KEYS.txt", mod_names)
        self.assertIn("version.json", mod_names)
        self.assertIn("Scripts/main.lua", mod_names)

        manual_payload = self.work / "manual-mod"
        build_tool.prepare_manual_payload(payload, manual_payload)
        manual_zip = self.work / "StellarCompanions-2.3.7-manual.zip"
        manual_hash = build_tool.make_archive(manual_zip, manual_payload, "StellarCompanions/", runtime_dir=True)
        stable_manual = self.work / "StellarCompanions-Manual.zip"
        build_tool.write_stable_alias(manual_zip, stable_manual, manual_hash)

        self.assertEqual(stable_manual.read_bytes(), manual_zip.read_bytes())
        self.assertEqual(
            (self.work / "StellarCompanions-Manual.zip.sha256").read_text(encoding="ascii"),
            f"{manual_hash}  StellarCompanions-Manual.zip\n",
        )

        with ZipFile(manual_zip) as archive:
            names = set(archive.namelist())
            self.assertIn("StellarCompanions/Runtime/config.json", names)
            self.assertIn("StellarCompanions/HOW_TO_CHANGE_KEYS.txt", names)
            for name in names:
                if name.endswith("/"):
                    continue
                self.assertIn(Path(name).suffix.lower(), (".lua", ".json", ".txt"), f"unexpected file in manual.zip: {name}")
            config_data = json.loads(archive.read("StellarCompanions/Runtime/config.json").decode("utf-8"))
            guide_text = archive.read("StellarCompanions/HOW_TO_CHANGE_KEYS.txt").decode("utf-8")

        self.assertEqual(list(config_data.keys())[0], "keys")
        self.assertEqual(config_data["keys"]["gamepad"]["hold_all"], "None")
        self.assertEqual(config_data["keys"]["keyboard"]["hold_all"], "F10")
        self.assertIn("SB-UE4SS 1.3", guide_text)
        self.assertIn("Runtime\\config.json", guide_text)

        texlua = shutil.which("texlua")
        self.assertIsNotNone(texlua)
        check_script = self.work / "verify_config.lua"
        check_script.write_text(
            'package.path = "runtime/Scripts/?.lua;" .. package.path\n'
            'local Config = require("sc_config")\n'
            'local Json = require("sc_json")\n'
            f'local parsed = Config.read([=[{(manual_payload / "Runtime").as_posix()}]=])\n'
            'assert(parsed.config_error == nil, parsed.config_error)\n'
            'assert(Json.encode(parsed) == Json.encode(Config.defaults()), "manual config differs from Config.defaults()")\n',
            encoding="utf-8",
        )
        completed = subprocess.run([texlua, str(check_script)], cwd=ROOT, capture_output=True, text=True)
        self.assertEqual(completed.returncode, 0, completed.stderr or completed.stdout)


if __name__ == "__main__":
    unittest.main()
