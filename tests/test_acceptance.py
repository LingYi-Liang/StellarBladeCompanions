"""Exercise the acceptance plan without a deployed game or game files."""

from contextlib import redirect_stdout
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from acceptance import run


class FakeLab:
    def __init__(self, runtime, *, fail_combat=False, fail_export=False,
                 partial_squad=False, playable=True):
        self.runtime = runtime
        self.world = None
        self.export_path = runtime / "export.jsonl"
        self.fail_combat = fail_combat
        self.fail_export = fail_export
        self.partial_squad = partial_squad
        self.playable = playable
        self.calls = []

    def job(self, action, **args):
        self.calls.append(("job", action, args))
        data = {"passed": True, "perf": {"pump": {"count": 200}, "frameGap": {"count": 800}}}
        if action == "export":
            self.export_path.write_text('{"kind":"effect","name":"Passive_Immortal"}\n', encoding="utf-8")
            data["complete"] = not self.fail_export
        elif action == "prepare":
            data.update(passed=self.playable, worldKey="fake-world")
        elif action == "combat" and self.fail_combat and args["id"] == "tachy" and not args.get("attackable"):
            data.update(passed=False, reason="could not observe the training dummy", attacked=False)
        elif action == "follow":
            data["companions"] = {id_: {"maxDistance": 730, "startDelaysMs": [310, 420],
                                       "stops": [{"distance": 260, "cameraAngle": 70}], "requests": 4}
                                  for id_, _, _ in run.DEFAULT_FORMS}
        return {"ok": True, "value": data, "totalMs": 10}

    def command(self, name, **args):
        self.calls.append(("command", name, args))
        if name == "summon_all":
            members = [{"id": id_, "ok": True, "data": {"uid": f"mock-{id_}"}}
                       for id_, _, _ in run.DEFAULT_FORMS]
            if self.partial_squad:
                members[-1] = {"id": "scarlet", "ok": False, "code": "dlc_unavailable"}
                raise run.CheckError("dlc_unavailable", {"ok": False, "data": {"results": members}})
            return {"ok": True, "data": {"results": members}}
        return {"ok": True, "code": "ok", "data": {"uid": f"mock-{args.get('id')}"}} if name == "summon" else {"ok": True}

    def prepare_config(self, config):
        self.calls.append(("config", config["tribe_mode"], config))
        (self.runtime / "config.json").write_text(json.dumps(config), encoding="utf-8")
        (self.runtime / "squad.json").write_text('{"active":{"fake":true}}', encoding="utf-8")
        return {"ok": True}


class AcceptanceTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.runtime = Path(self.directory.name) / "Runtime"
        self.output = Path(self.directory.name) / "acceptance"
        self.runtime.mkdir()
        self.output.mkdir()

    def run_fake(self, with_monster=True, **options):
        client = FakeLab(self.runtime, **options)
        with redirect_stdout(io.StringIO()):
            acceptance = run.Acceptance(client, self.output)
            acceptance.with_monster = with_monster
            result = acceptance.execute()
        disk_result = json.loads((self.output / "report.json").read_text(encoding="utf-8"))
        self.assertEqual(disk_result, result)
        return client, result

    def test_sequence_continues_after_failures_and_restores_original_files(self):
        original_config, original_squad = b'{"sprint":true}\r\n', b'{"active":{}}\r\n'
        (self.runtime / "config.json").write_bytes(original_config)
        (self.runtime / "squad.json").write_bytes(original_squad)
        client, result = self.run_fake(fail_combat=True, fail_export=True)
        self.assertEqual(client.calls[0], ("job", "export", {}))
        summons = [args for kind, action, args in client.calls if kind == "command" and action == "summon"]
        self.assertEqual(summons, [
            {"id": "tachy", "form": "human"}, {"id": "raven", "form": "human"},
            {"id": "scarlet", "form": "boss"}, {"id": "tachy", "form": "human"},
        ])
        dismissals = [args["id"] for kind, action, args in client.calls if kind == "command" and action == "dismiss"]
        self.assertEqual(dismissals, ["tachy", "raven", "scarlet"] + [args["id"] for args in summons])
        self.assertTrue(any(action == "combat" and args.get("attackable") for _, action, args in client.calls))
        self.assertEqual([stage["outcome"] for stage in result["steps"]].count("fail"), 2)
        self.assertEqual((self.runtime / "config.json").read_bytes(), original_config)
        self.assertEqual((self.runtime / "squad.json").read_bytes(), original_squad)
        self.assertEqual((self.output / "original-config.json").read_bytes(), original_config)
        self.assertIn("Passive_Immortal", (self.output / "tables.jsonl").read_text(encoding="utf-8"))
        rendered = (self.output / "report.md").read_text(encoding="utf-8")
        self.assertIn("could not observe the training dummy", rendered)
        self.assertIn("730", rendered)
        self.assertTrue(any(stage.get("details", {}).get("value", {}).get("perf") for stage in result["steps"]))

    def test_squad_runs_one_route_and_checks_instance_speeds(self):
        client, result = self.run_fake()
        self.assertFalse(any(stage["outcome"] == "fail" for stage in result["steps"]))
        squad_config = next(args for kind, _, args in client.calls if kind == "config")
        for id_, form, _ in run.DEFAULT_FORMS:
            self.assertEqual(squad_config["companions"][id_], {
                "form": form, "stance": "passive", "follow": "near", "sprint": True, "regroup": False,
            })
        self.assertNotIn("boss_speed_override", squad_config)
        first_summon = client.calls.index(("command", "summon_all", {}))
        follow = client.calls.index(("job", "follow", {}))
        speed = client.calls.index(("job", "speed", {}))
        self.assertEqual(client.calls.count(("job", "follow", {})), 1)
        self.assertEqual(client.calls.count(("job", "speed", {})), 1)
        self.assertLess(first_summon, follow)
        self.assertLess(follow, speed)
        self.assertEqual([args["id"] for _, action, args in client.calls[first_summon:follow]
                          if action == "inspect"], ["tachy", "raven", "scarlet"])
        self.assertEqual([args["id"] for _, action, args in client.calls[speed:]
                          if action == "dismissed" and args.get("verifySpeed")],
                         ["tachy", "raven", "scarlet"])
        self.assertFalse((self.runtime / "config.json").exists())
        self.assertFalse((self.runtime / "squad.json").exists())
        self.assertEqual(client.calls[-1], ("job", "finish", {}))

    def test_partial_batch_only_dismisses_confirmed_summons(self):
        client, result = self.run_fake(partial_squad=True)
        first_combat_summon = next(i for i, (kind, action, _) in enumerate(client.calls)
                                   if kind == "command" and action == "summon")
        squad_calls = client.calls[:first_combat_summon]
        self.assertEqual([args["id"] for _, action, args in squad_calls if action == "dismiss"],
                         ["tachy", "raven"])
        self.assertFalse(any(action in ("follow", "speed") for _, action, _ in squad_calls))
        self.assertTrue(any(stage.get("reason") == "dlc_unavailable" for stage in result["steps"]))

    def test_preflight_failure_avoids_all_game_mutations(self):
        client, result = self.run_fake(playable=False)
        self.assertEqual([action for _, action, _ in client.calls], ["export", "prepare"])
        self.assertEqual([step["outcome"] for step in result["steps"]], ["pass", "fail", "skip"])

    def test_attackable_case_uses_native_npc(self):
        client, _ = self.run_fake()
        npc_config = next(args for kind, mode, args in client.calls if (kind, mode) == ("config", "npc"))
        self.assertEqual(npc_config["tribe_mode"], "npc")
        hits = client.calls.index(("job", "combat", {"id": "tachy", "attackable": True}))
        self.assertEqual(client.calls[hits - 1], ("job", "inspect", {
            "id": "tachy", "uid": "mock-tachy", "form": "human", "tribe": "NPC",
        }))

    def test_lua_literal_handles_windows_path_and_bracket_delimiters(self):
        data = json.dumps({"path": r"D:\StellarBlade\a]]b]=]c.jsonl"})
        self.assertEqual(run.lua_string(data), "[==[" + data + "]==]")


class MonsterStepOptIn(unittest.TestCase):
    def test_default_run_has_no_hostile_monster_step(self):
        acceptance = run.Acceptance.__new__(run.Acceptance)
        self.assertFalse(getattr(acceptance, "with_monster", False))


if __name__ == "__main__":
    unittest.main()
