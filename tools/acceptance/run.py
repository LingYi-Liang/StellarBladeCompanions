"""Run the live checks through the development channel in an open game."""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
from copy import deepcopy
from datetime import datetime, timezone
import json
from pathlib import Path
import shutil
import sys
import time
import uuid

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import capture
from dev_deploy import DEFAULT_GAME, MOD_NAME, ROOT, UE4SS_PATH, atomic_write
import lab


HERE = Path(__file__).resolve().parent
DEFAULT_FORMS = (("tachy", "human", "迅驰"), ("raven", "human", "渡鸦"), ("scarlet", "boss", "红莲"))


class CheckError(Exception):
    def __init__(self, message, evidence=None):
        super().__init__(message)
        self.evidence = evidence


def require(condition, message, evidence=None):
    if not condition:
        raise CheckError(message, evidence)


def lua_string(value: str) -> str:
    separator = ""
    while f"]{separator}]" in value:
        separator += "="
    return f"[{separator}[{value}]{separator}]"


class LiveLab:
    def __init__(self, runtime: Path, token: str):
        self.runtime = runtime
        self.directory = runtime / "dev" / "lab"
        self.token = token
        self.export_path = self.directory / f"acceptance-{token}.jsonl"
        self.session = None
        self.world = None
        self.last_job = None

    def status(self):
        status = lab.read_object(self.runtime / "status.json")
        session = status.get("session")
        require(isinstance(session, str) and lab.SESSION.fullmatch(session),
                "运行时状态缺少有效会话。", status)
        require((self.session is None or self.session == session), "运行时会话已变更。", status)
        self.session = session
        return status

    def job(self, action: str, **arguments):
        status = self.status()
        if action == "export":
            source = (HERE / "export.lua").read_text(encoding="utf-8-sig")
            arguments["path"] = str(self.export_path)
            timeout = 125
        else:
            source = (HERE / "scene.lua").read_text(encoding="utf-8-sig")
            timeout = 40 if action in ("follow", "combat") else 15
            arguments.update(action=action, world=self.world, token=self.token)
        # A job drafted before a soft reload must never modify the new session.
        prefix = f"assert(sc.bridge.session == {lua_string(status['session'])}, 'Runtime session changed')\n"
        payload = json.dumps(arguments, ensure_ascii=True, allow_nan=False, separators=(",", ":"))
        prefix += f"local args, parseError = require('sc_json').decode({lua_string(payload)})\n"
        prefix += "assert(args, parseError)\n"
        if self.last_job:
            # Lab publishes the result just before unlinking the running job.
            # Wait only for our already-confirmed previous job to clear.
            running = self.directory / "running.lua"
            deadline = time.monotonic() + 0.6
            while time.monotonic() < deadline:
                try:
                    with running.open("rb") as handle:
                        header = handle.readline(100).strip()
                except FileNotFoundError:
                    break
                if header != f"--@id {self.last_job}".encode("ascii"):
                    break
                time.sleep(0.025)
        result, id_ = lab.submit_job(self.runtime, prefix + source, timeout)
        require(result is not None, f"实验 {id_} 等待超时，结果待确认。")
        self.last_job = id_
        require(result.get("ok") is True, result.get("error") or "实验任务失败。", result)
        return result

    def command(self, name, **args):
        self.status()
        result, id_ = lab.submit_command(self.runtime, name, args, 12, expected_session=self.session)
        require(result is not None, f"命令 {name} ({id_}) 缺少回执，结果待确认。")
        require(result.get("ok") is True, result.get("message") or result.get("code") or "命令失败。", result)
        return result

    def prepare_config(self, document):
        self.status()
        path = self.runtime / "config.json"
        atomic_write(path, json.dumps(document, ensure_ascii=False, allow_nan=False).encode("utf-8"))
        return self.command("reload_config")


def read_optional(path: Path):
    try:
        return path.read_bytes()
    except FileNotFoundError:
        return None


class RuntimeFiles:
    def __init__(self, runtime: Path, output: Path):
        self.runtime = runtime
        self.config = read_optional(runtime / "config.json")
        self.squad = read_optional(runtime / "squad.json")
        self.document = {} if self.config is None else json.loads(self.config.decode("utf-8-sig"))
        require(isinstance(self.document, dict), "config.json 需要包含一个 JSON 对象。")
        for name, content in (("config", self.config), ("squad", self.squad)):
            if content is not None:
                atomic_write(output / f"original-{name}.json", content)

    def restore(self, name):
        original = getattr(self, name)
        path = self.runtime / f"{name}.json"
        if original is None:
            path.unlink(missing_ok=True)
        else:
            atomic_write(path, original)
        require(read_optional(path) == original, f"{name}.json 恢复后读回不一致。")


def value_of(result):
    value = result.get("value")
    require(isinstance(value, dict), "实验缺少结构化读回。", result)
    return value


def clean_markdown(value):
    return " ".join(str(value).split()).replace("|", r"\|")


def markdown(report):
    lines = [
        "# 实机验收", "",
        f"运行时间 {report['started']}", "",
        f"总耗时 {report['elapsed_seconds']:.1f} 秒。结果保留在同目录 report.json。", "",
        "| 步骤 | 结果 | 耗时（秒） | 说明 |",
        "| --- | --- | ---: | --- |",
    ]
    label = {"pass": "完成", "fail": "失败", "skip": "跳过"}
    for item in report["steps"]:
        details = item.get("details") or {}
        data = details.get("value") if isinstance(details.get("value"), dict) else details
        interesting = {
            "expectedTribe": "预期阵营", "tribe": "实例阵营", "expectedActorType": "经读回的生成表输入类型",
            "tableActorType": "恢复后的表类型", "treeRunning": "树已运行", "stance": "姿态",
            "runSpeed": "离场跑速读回（cm/s）", "originalSpeed": "认领时原值（cm/s）",
            "approached": "已接近假人", "attacked": "观察到出招",
            "dummyRemoved": "假人离场", "eveCrowdControl": "伊芙受击事件数",
            "companionCrowdControl": "迅驰受击事件数", "monsterAttacked": "观察到怪物出招",
            "path": "导出文件", "video": "录屏",
            "bossOverlayVisible": "观察到 Boss 血条控件",
            "speedRestored": "实例跑速已还原",
            "videoError": "录屏说明", "reason": "原因",
        }
        summary = [item.get("reason")] if item.get("reason") else []
        for key, name in interesting.items():
            if data.get(key) is not None:
                observed = data[key]
                if isinstance(observed, bool):
                    observed = "是" if observed else "否"
                summary.append(f"{name} {observed}")
        companions = data.get("companions", {})
        for id_, _, name in DEFAULT_FORMS:
            member = companions.get(id_)
            if not member:
                continue
            if "requests" in member:
                delays = "/".join(str(delay) if delay is not None else "未读到"
                                  for delay in member["startDelaysMs"])
                stops = "/".join(f"{stop.get('distance')} cm、{stop.get('cameraAngle', '未读到')}°"
                                 for stop in member["stops"]) or "未读到"
                summary.append(f"{name} 起步 {delays} ms，最大间距 {member['maxDistance']} cm，"
                               f"停步距离与夹角 {stops}，移动请求 {member['requests']} 次")
            elif "expectedNormal" in member:
                summary.append(f"{name} 常速 {member.get('initialSpeed', '未读到')} cm/s，"
                               f"追赶 {member.get('catchupSpeed', '未读到')} cm/s")
        context = "，".join(clean_markdown(entry) for entry in summary)
        lines.append(f"| {item['label']} | {label[item['outcome']]} | {item['elapsed_seconds']:.2f} | {context} |")
    if report.get("tables"):
        lines.extend(("", f"原始数据表导出 [{report['tables']}]({report['tables']})。"))
    lines += ["", "受击统计基于受控事件，记录中没有攻击者或生命值。"
              "生成表的 ActorType 输入可读回，SDK 未暴露实例 ActorType。"
              "血条控件能读回时附带观测值，画面可作为补充证据。", ""]
    return "\n".join(lines)


class Acceptance:
    def __init__(self, client, output, *, video=False, output_index=0):
        self.client = client
        self.output = output
        self.video = video
        self.output_index = output_index
        self.start = time.monotonic()
        self.report = {"started": datetime.now(timezone.utc).isoformat(timespec="seconds"), "steps": []}

    def save(self):
        self.report["elapsed_seconds"] = time.monotonic() - self.start
        atomic_write(self.output / "report.json",
                     json.dumps(self.report, ensure_ascii=False, indent=2, allow_nan=False).encode("utf-8"))
        atomic_write(self.output / "report.md", markdown(self.report).encode("utf-8"))

    def step(self, label, action=None, *, why=None):
        start = time.monotonic()
        item = {"label": label, "outcome": "pass"}
        try:
            if action is None:
                item.update(outcome="skip", reason=why)
            else:
                details = action()
                if details is not None:
                    item["details"] = details
        except CheckError as error:
            item.update(outcome="fail", reason=str(error))
            if error.evidence is not None:
                item["details"] = error.evidence
        except (OSError, ValueError, RuntimeError) as error:
            item.update(outcome="fail", reason=str(error))
        except KeyboardInterrupt:
            item.update(outcome="fail", reason="操作被中断，已投递的任务结果待确认。")
            raise
        finally:
            item["elapsed_seconds"] = time.monotonic() - start
            self.report["steps"].append(item)
            self.save()
            print(f"[{item['outcome']}] {label} ({item['elapsed_seconds']:.2f}s)", flush=True)
        return item

    def export(self):
        result = None
        try:
            result = self.client.job("export")
            data = value_of(result)
            require(data.get("complete") is True, "数据导出含未完成的表。", result)
            return result
        finally:
            source = self.client.export_path
            if source.is_file():
                target = self.output / "tables.jsonl"
                temporary = target.with_suffix(".tmp")
                shutil.copyfile(source, temporary)
                temporary.replace(target)
                self.report["tables"] = target.name
                # The last file published by the job remains recoverable after
                # a timeout, because the job may still be appending to it.
                if result:
                    source.unlink()
                    result.setdefault("value", {})["path"] = target.name

    def check(self, action, **args):
        result = self.client.job(action, **args)
        data = value_of(result)
        require(data.get("passed") is True, data.get("reason") or "读回未达到验收条件。", result)
        return result

    def follow(self):
        if not self.video:
            return self.check("follow")
        filename = "squad-follow.mp4"
        with ThreadPoolExecutor(max_workers=1) as executor:
            recording = executor.submit(capture.capture_game_clip, self.output / filename,
                                        26, 30, self.output_index)
            failure = None
            try:
                result = self.check("follow")
            except CheckError as error:
                failure, result = error, error.evidence
            detail = result.get("value") if isinstance(result, dict) else None
            try:
                recording.result()
                if isinstance(detail, dict):
                    detail["video"] = filename
            except (OSError, ValueError) as error:
                if isinstance(detail, dict):
                    detail["videoError"] = str(error)
                else:
                    print(f"三人跟随录屏跳过 {error}", file=sys.stderr)
            if failure:
                raise failure
            return result

    def settings(self, files, tribe, *, squad=False):
        document = deepcopy(files.document)
        profiles = document.get("companions")
        if not isinstance(profiles, dict):
            profiles = {}
        for id_, form, _ in DEFAULT_FORMS:
            profile = profiles.get(id_)
            profile = profile.copy() if isinstance(profile, dict) else {}
            profile.update(form=form, stance="passive", sprint=squad, regroup=False)
            if squad:
                # Near allows all three to cross the 5 m normal-speed threshold.
                profile["follow"] = "near"
            profiles[id_] = profile
        document.update(tribe_mode=tribe, companions=profiles)
        return self.client.prepare_config(document)

    def squad_case(self, files):
        tag = "三人小队"
        config = self.step(f"{tag} · 应用测试设置", lambda: self.settings(files, "drone", squad=True))
        if config["outcome"] != "pass":
            self.step(f"{tag} · 跟随与跑速读回", why="测试设置未生效。")
            return
        owned = {}
        try:
            def summon():
                failure = None
                try:
                    result = self.client.command("summon_all")
                except CheckError as error:
                    failure, result = error, error.evidence
                    if not isinstance(result, dict):
                        raise
                for member in (result.get("data") or {}).get("results", []):
                    uid = (member.get("data") or {}).get("uid")
                    if member["ok"] and uid:
                        owned[member["id"]] = uid
                if failure:
                    raise failure
                require(set(owned) == {id_ for id_, _, _ in DEFAULT_FORMS},
                        "批量召唤缺少三人的成功回执。", result)
                return result

            summoned = self.step(f"{tag} · 召唤", summon)
            if summoned["outcome"] != "pass":
                self.step(f"{tag} · 跟随与跑速读回", why="小队召唤未收到完整成功回执。")
                return
            for id_, form, name in DEFAULT_FORMS:
                inspected = self.step(f"{tag} · {name} 实例读回", lambda: self.check(
                    "inspect", id=id_, uid=owned[id_], form=form, tribe="Drone"))
                if inspected["outcome"] != "pass":
                    self.step(f"{tag} · 跟随与跑速读回", why="小队实例读回失败。")
                    return
            self.step(f"{tag} · 跟随", self.follow)
            self.step(f"{tag} · 常速与追赶速度读回", lambda: self.check("speed"))
        finally:
            for id_, _, name in DEFAULT_FORMS:
                if uid := owned.get(id_):
                    self.step(f"{tag} · 解散{name}", lambda: self.disband(id_, uid))
                    self.step(f"{tag} · 确认{name}离场与跑速恢复",
                              lambda: self.check("dismissed", id=id_, verifySpeed=True))
            self.step(f"{tag} · 还原起点", lambda: self.check("reset"))

    def combat_case(self, files, id_, form, name, *, attackable=False):
        tag = f"{name} · " + ("可受击阵营" if attackable else "协战")
        tribe = "NPC" if attackable else "Drone"
        reset = self.step(f"{tag} · 还原起点与清理道具", lambda: self.check("reset"))
        if reset["outcome"] != "pass":
            self.step(f"{tag} · 战斗", why="场景重置失败。")
            return
        config = self.step(f"{tag} · 应用测试设置",
                           lambda: self.settings(files, "npc" if attackable else "drone"))
        if config["outcome"] != "pass":
            self.step(f"{tag} · 战斗", why="测试设置未生效。")
            return
        uid = None
        try:
            summon = self.step(f"{tag} · 召唤", lambda: self.client.command("summon", id=id_, form=form))
            if summon["outcome"] != "pass":
                self.step(f"{tag} · 战斗", why="召唤未收到成功回执。")
                return
            uid = summon["details"].get("data", {}).get("uid")
            passive = self.step(f"{tag} · 切换被动",
                                lambda: self.client.command("set_stance", id=id_, stance="passive"))
            if passive["outcome"] != "pass":
                self.step(f"{tag} · 战斗", why="被动树未确认安装。")
                return
            inspect = self.step(f"{tag} · 阵营、类型与树读回",
                                lambda: self.check("inspect", id=id_, uid=uid, form=form, tribe=tribe))
            if inspect["outcome"] != "pass":
                self.step(f"{tag} · 战斗", why="实例读回失败。")
                return
            if attackable:
                self.step(f"{tag} · 怪物攻击迅驰", lambda: self.check("combat", id=id_, attackable=True))
            else:
                configured = self.step(f"{tag} · 开启协战",
                                       lambda: self.client.command("set_stance", id=id_, stance="assist"))
                if configured["outcome"] == "pass":
                    self.step(f"{tag} · 假人战斗与误伤观察", lambda: self.check("combat", id=id_))
                else:
                    self.step(f"{tag} · 假人战斗与误伤观察", why="协战设置未生效。")
        finally:
            # Remove the hostile test fixtures before dismantling the squad.
            self.step(f"{tag} · 清理道具", lambda: self.check("clean_fixtures"))
            if uid:
                self.step(f"{tag} · 解散", lambda: self.disband(id_, uid))
            else:
                self.step(f"{tag} · 解散", why="召唤无可确认实例 UID。")
            self.step(f"{tag} · 确认离场", lambda: self.check("dismissed", id=id_))

    def disband(self, id_, uid):
        # Only the scene prepared by this run may be modified.
        self.check("guard", id=id_, uid=uid)
        try:
            return self.client.command("dismiss", id=id_)
        except CheckError as error:
            if isinstance(error.evidence, dict) and error.evidence.get("code") == "not_active":
                return error.evidence
            raise

    def execute(self):
        self.step("只读数据导出", self.export)
        ready = self.step("场景准备与性能基线", lambda: self.check("prepare"))
        if ready["outcome"] != "pass":
            self.step("实机场景", why="准备失败，未改动游戏设置或场景。")
            return self.report
        data = value_of(ready["details"])
        self.client.world = data["worldKey"]
        files = None

        def backup():
            nonlocal files
            files = RuntimeFiles(self.client.runtime, self.output)

        try:
            saved = self.step("备份运行时设置和名单", backup)
            if saved["outcome"] != "pass":
                self.step("实机场景", why="无法创建原始文件快照。")
                return self.report
            self.squad_case(files)
            for id_, form, name in DEFAULT_FORMS:
                self.combat_case(files, id_, form, name)
            if getattr(self, "with_monster", False):
                # Opt-in: a hostile Cricket removed directly can leave EVE in battle state.
                self.combat_case(files, "tachy", "human", "迅驰", attackable=True)
        finally:
            if files:
                self.step("恢复原始配置文件", lambda: files.restore("config"))
                self.step("重新加载原始配置", lambda: self.reload_at_end())
            self.step("还原伊芙、移除监听并记录最终性能", lambda: self.check("finish"))
            if files:
                self.step("恢复原始名单文件", lambda: files.restore("squad"))
        return self.report

    def reload_at_end(self):
        self.check("guard")
        return self.client.command("reload_config")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, default=DEFAULT_GAME, help="Stellar Blade installation directory")
    parser.add_argument("--video", action="store_true", help="Record a 26s clip during the squad follow check")
    parser.add_argument("--output-index", type=int, default=0, help="Desktop Duplication monitor index")
    parser.add_argument("--with-monster", action="store_true",
                        help="Also spawn a hostile Cricket to check whether monsters attack companions")
    options = parser.parse_args()
    if options.output_index < 0:
        parser.error("The monitor index must be nonnegative.")
    token = uuid.uuid4().hex
    timestamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    output = ROOT / ".lab" / "acceptance" / f"{timestamp}-{token[:8]}"
    runtime = options.game.resolve() / UE4SS_PATH / "Mods" / MOD_NAME / "Runtime"
    try:
        output.mkdir(parents=True)
        acceptance = Acceptance(LiveLab(runtime, token), output, video=options.video,
                                output_index=options.output_index)
        acceptance.with_monster = options.with_monster
        report = acceptance.execute()
    except KeyboardInterrupt:
        print(f"验收已中断。保留的报告目录 {output}", file=sys.stderr)
        return 130
    except (OSError, ValueError, RuntimeError) as error:
        print(f"验收启动失败 {error}", file=sys.stderr)
        return 1
    print(f"验收报告 {output / 'report.md'}")
    return int(any(item["outcome"] == "fail" for item in report["steps"]))


if __name__ == "__main__":
    raise SystemExit(main())
