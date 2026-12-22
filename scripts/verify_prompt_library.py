#!/usr/bin/env python3
"""Exercise Prompt Library in a temporary host profile, using synthetic data and a private pasteboard."""
import argparse
from contextlib import closing
import json
from pathlib import Path
import shutil
import tempfile
import time
from uuid import uuid4

from package_plugin import package
from verify import APP, Client

PLUGIN = "official.prompt-library"


def sample_library():
    groups = [dict(id=str(uuid4()), name=name) for name in ("内容创作", "工作效率", "编程开发", "图像设计", "学习研究")]
    rows = [
        ("公众号文章大纲", 0, "公众号 写作", True, 26,
         "你是一位资深的公众号编辑。请围绕 {{文章主题}}，为 {{目标读者}} 策划一篇有实用价值的文章大纲。\n\n"
         "大纲需要包含四部分\n1. 拟定 3 个标题，分别突出痛点、收益和反差。\n"
         "2. 用一个具体的生活场景开篇，点出读者的困扰。\n3. 将正文分成 3 到 5 节，每节给出一个观点和一个例子。\n"
         "4. 结尾给出一个读者今天就能尝试的行动。\n\n语言自然，少用术语，不编造案例或数据。"),
        ("会议纪要与行动清单", 1, "办公 总结", True, 14,
         "请将以下会议记录整理为一份能直接发给参会人的纪要。\n\n先写已达成的共识，再列出待确认的问题。"
         "用表格整理行动项、负责人和截止时间。记录中没有写明的内容请标为“待确认”。\n\n会议记录\n{{会议记录}}"),
        ("代码审查助手", 2, "代码 优化", False, 9,
         "请审查我接下来发给你的代码改动，优先检查行为是否符合预期、边界条件和测试覆盖。\n\n"
         "每个问题都写明位置、触发条件、影响和最小修复建议。将命名和格式建议单独列在末尾。若缺少上下文，请先提问。"),
        ("极简产品摄影", 3, "摄影 Midjourney", True, 11,
         "一张 {{产品}} 的极简商业摄影作品。产品置于米白色石材台面，侧后方自然光勾勒轮廓，柔和的阴影落向右前方。\n\n"
         "使用 85mm 镜头，正面略高机位，保留精细材质与真实比例。画面左侧留出三分之一空间供后续排版，无文字、无水印。"),
        ("英文邮件润色", 1, "英文 办公", False, 7,
         "将我提供的英文邮件改写得清楚、自然，保留原意、日期和数字。第一段直接说明目的，末尾明确对方需要回复的内容。\n\n"
         "只输出可发送的英文主题和正文，不额外解释。"),
        ("用费曼学习法理解概念", 4, "学习 拆解", False, 4,
         "请像给第一次接触这个领域的人上课一样解释 {{概念}}。先用日常生活中的例子描述，再说明这个类比的局限。"
         "最后提三个问题，等我回答后再指出理解上的偏差。"),
        ("短视频分镜脚本", 0, "脚本 写作", False, 0, "把 {{故事梗概}} 改写成 45 秒短片。按秒数、景别、画面内容、环境音和对白分列。"),
        ("一周工作复盘", 1, "办公 总结", False, 5, "根据我的工作记录，总结本周进展、阻塞点和下周计划。\n\n{{工作记录}}"),
        ("从论文中提取研究方法", 4, "论文 总结", True, 1, "分析我随后发来的论文，提取研究问题、样本、实验流程、变量和局限。"),
        ("为函数补充单元测试", 2, "代码 测试", False, 0, "请为我提供的 {{编程语言}} 函数列出最少且充分的测试用例。"),
        ("公众号标题改写", 0, "公众号 写作", False, 3, "保留原文事实，围绕 {{原标题}} 给出 5 个风格不同的新标题。"),
        ("水彩旅行海报", 3, "插画 旅行", False, 0, "以 {{城市}} 为主题创作一张竖版旅行海报。"),
        ("整理访谈笔记", 1, "总结 调研", False, 2, "从访谈记录中提炼高频需求，按使用场景归类。"),
        ("技术文档翻译", 2, "英文 代码", False, 0, "将下文翻译为中文。代码、函数名和命令保留原样。"),
        ("播客提问清单", 0, "访谈 写作", True, 2, "针对 {{嘉宾背景}} 设计 8 个访谈问题。"),
        ("建筑摄影构图", 3, "摄影 Midjourney", False, 0, "建筑摄影，清晨低角度光线打在清水混凝土墙上。"),
        ("把长文改成摘要", 0, "写作 总结", False, 1, "请把以下内容压缩成 150 字以内的摘要。\n\n{{长文}}"),
        ("周末散步路线", None, "旅行", False, 0, "请从 {{起点}} 出发，规划一条两小时的步行路线。"),
    ]
    # Swift's default JSON date representation counts seconds since 2001-01-01 UTC.
    now = int(time.time()) - 978307200
    prompts = []
    for i, (title, group, tags, star, uses, text) in enumerate(rows):
        edited = now - ([0, 900, 3600, 7200][i] if i < 4 else (i - 3) * 86400)
        prompt = dict(id=str(uuid4()), title=title, text=text, source="", tags=tags.split(),
                      starred=star, edited=edited, copyCount=uses)
        if group is not None:
            prompt["groupID"] = groups[group]["id"]
        if uses:
            prompt["lastCopied"] = edited
        prompts.append(prompt)
    return dict(version=1, groups=groups, prompts=prompts)


def verify(root, screenshots):
    data = root / "data"
    business = data / "business" / PLUGIN
    library = business / "library.json"
    settings = business / "settings.json"
    registry = data / "registry.json"
    bundled = APP.parent / "Development/Bundled" / PLUGIN
    version = json.loads((bundled / "manifest.json").read_text())["version"]
    if screenshots:
        screenshots.mkdir(parents=True, exist_ok=True)

    def state():
        return json.loads(registry.read_text())[PLUGIN]

    def expect(operation, expected="ok", /, **values):
        reply = client.command(operation, values)
        assert reply["action"] == expected, (operation, values, reply)
        return reply["values"]

    def invoke(command, expected, **values):
        return expect("invoke", expected, plugin=PLUGIN, command=command, **values)

    def step(**values):
        return invoke("prompt-library.test", "ok", **values)

    def capture(name):
        if screenshots:
            time.sleep(0.35)
            destination = screenshots / (name + ".png")
            invoke("window.chrome.test", "window.chrome", export=str(destination))
            assert destination.stat().st_size > 0, destination

    def inspect(**matches):
        deadline = time.monotonic() + 8
        while True:
            reply = client.command("plugin.inspect", {"plugin": PLUGIN})
            current = reply["values"]
            if reply["action"] == "metrics" and current["windows"] == "1" and all(
                    current[key] == str(value) for key, value in matches.items()):
                return current
            assert time.monotonic() < deadline, (matches, reply)
            time.sleep(0.05)

    def launch(query="提示词", title="提示词库", **options):
        expect("window.open", "opened")
        expect("navigate", page="home")
        expect("ui.search", query=query)
        assert PLUGIN in expect("ui.launcher", "launcher")["ids"].split(",")
        expect("ui.click", title=title, **options)
        current = inspect()
        return current["pid"], current["windowNumber"]

    with closing(Client(data, root / "host.log")) as client:
        expect("install", plugin=PLUGIN)
        assert state()["installed"] and state()["enabled"] and state()["version"] == version
        expect("plugin.inspect", "absent", plugin=PLUGIN)
        expect("context", theme="light", skin="clear-sky", language="zh-CN")
        window = launch()
        inspect(count=0, visible=0, readFailed="false", start="all")
        capture("empty")
        assert window == launch(query="prompt", keyCode="36")
        step(editor="new")
        capture("new")
        step(editor="cancel")
        step(close="true")
        client.wait_absent(PLUGIN)

        sample = sample_library()
        business.mkdir(parents=True, exist_ok=True)
        library.write_text(json.dumps(sample, ensure_ascii=False))
        window = launch()
        inspect(count=18, visible=18, readFailed="false")
        capture("library")
        step(editor="edit")
        capture("edit")
        step(editor="cancel")
        step(editor="group")
        capture("group")
        step(editor="cancel")
        assert step(scope="star")["visible"] == "5"
        assert step(scope="recent")["visible"] == "12"
        assert step(group=sample["groups"][0]["id"])["visible"] == "5"
        assert step(tag="写作")["visible"] == "5"
        assert step(tag="公众号")["visible"] == "2"
        assert step(query="反差")["visible"] == "1"
        assert step(query="__no_results__")["visible"] == "0"
        capture("no-results")
        assert step(scope="all")["visible"] == "18"
        assert step(query="mIDjourney")["visible"] == "2"
        step(query="")
        step(move="1")
        assert step(copy="raw")["copied"] == sample["prompts"][1]["text"]
        step(move="-1")
        original = sample["prompts"][0]["text"]
        assert step(copy="raw")["copied"] == original
        assert not step(copy="filled")["copied"]
        capture("required")
        values = {"文章主题": "如何建立阅读习惯", "目标读者": "忙碌的上班族"}
        step(fill=json.dumps(values, ensure_ascii=False))
        expected = original.replace("{{文章主题}}", values["文章主题"]).replace("{{目标读者}}", values["目标读者"])
        assert step(copy="filled")["copied"] == expected
        saved = json.loads(library.read_text())["prompts"][0]
        assert saved["text"] == original and saved["copyCount"] == 28
        assert values["文章主题"] not in library.read_text()
        expect("context", theme="dark", skin="clear-sky", language="zh-CN")
        if screenshots:
            time.sleep(2.7)  # Let the copy feedback dismiss before exporting the preview.
        capture("filled-dark")
        assert step(market="true")["market"] == "true"
        capture("market-dark")
        expect("context", theme="light", skin="clear-sky", language="zh-CN")
        capture("market")
        step(editor="collect")
        capture("collect")
        added = dict(id=str(uuid4()), title="摘录示例", text="复述 {{主题}}，再向我提一个问题。", tags=["摘录"],
                     source="https://www.aishort.top/", starred=False, edited=0, copyCount=0)
        assert step(save=json.dumps(added, ensure_ascii=False))["count"] == "19"
        assert step(query="摘录示例")["visible"] == "1"
        stored = next(item for item in json.loads(library.read_text())["prompts"] if item["title"] == added["title"])
        assert stored["text"] == added["text"] and stored["source"] == added["source"]
        step(scope="all")
        expect("context", theme="light", skin="lavender", language="en")
        assert window == launch(query="prompt", title="Prompt Library", keyCode="36")
        if screenshots:
            time.sleep(2.7)
        capture("english")
        step(market="true")
        capture("market-english")
        step(market="false")
        frame = invoke("window.placement.test", "window.frame")
        invoke("window.placement.test", "window.frame", operation="set", x=frame["x"], y=frame["y"], width="900", height="600")
        expect("context", theme="dark", skin="minimal", language="en")
        capture("compact")
        step(editor="new")
        capture("compact-editor")
        step(editor="cancel")
        invoke("window.placement.test", "window.frame", operation="set", **{k: frame[k] for k in ("x", "y", "width", "height")})
        expect("context", theme="light", skin="clear-sky", language="zh-CN")
        invoke("window.chrome.test", "window.chrome", click="settings")
        expect("ui.resize", width="1180", height="870")
        categories = expect("ui.settings.state", "settings")["categories"].split(",")
        assert set(categories) == {"基础设置", "应用数据", "应用快捷键"}, categories
        if screenshots:
            expect("ui.export", path=str(screenshots / "settings.png"))
        assert expect("shortcut.inspect", "shortcut", plugin=PLUGIN)["configured"] == "false"
        expect("shortcut.bind", plugin=PLUGIN, code="79", flags="1835008")
        assert expect("shortcut.inspect", "shortcut", plugin=PLUGIN)["registered"] == "true"
        for choice in ("star", "all", "star"):
            expect("ui.click", identifier="prompt-library.start." + choice)
            inspect(start=choice)
        expect("ui.click", identifier="prompt-library.open")
        current = inspect()
        assert window == (current["pid"], current["windowNumber"])
        step(close="true")
        client.wait_absent(PLUGIN)
        launch()
        inspect(count=19, visible=5, start="star")
        step(editor="edit")
        step(dirty="true")
        expect("disable", "cancelled", plugin=PLUGIN, decision="cancel")
        inspect(dirty="true")
        assert state()["enabled"]
        expect("disable", plugin=PLUGIN, decision="discard")
        client.wait_absent(PLUGIN)
        assert expect("shortcut.inspect", "shortcut", plugin=PLUGIN)["registered"] == "false"
        snapshot = library.read_bytes()
        prefs = json.loads(settings.read_text())
        assert prefs["start"] == "star"

    # Make only the temporary installed copy look older than the bundled light app.
    records = json.loads(registry.read_text())
    local_manifest = data / state()["packagePath"] / "manifest.json"
    local_manifest.write_text(json.dumps(dict(json.loads(local_manifest.read_text()), version="0.9.0")))
    records[PLUGIN]["version"] = "0.9.0"
    registry.write_text(json.dumps(records))
    with closing(Client(data, root / "restart.log")) as client:
        assert state()["version"] != version and not state()["enabled"]
        expect("install", plugin=PLUGIN)
        assert state()["version"] == version and not state()["enabled"]
        assert json.loads(settings.read_text()) == prefs and library.read_bytes() == snapshot
        assert json.loads(expect("actions.invoke", "error", plugin=PLUGIN, action="open")["json"])["code"] == "unavailable"
        expect("plugin.inspect", "absent", plugin=PLUGIN)
        expect("enable", plugin=PLUGIN)
        assert expect("shortcut.inspect", "shortcut", plugin=PLUGIN)["registered"] == "true"
        launch()
        inspect(count=19, visible=5, start="star")
        expect("disable", plugin=PLUGIN)
        client.wait_absent(PLUGIN)
        expect("uninstall", plugin=PLUGIN)
        assert not state()["installed"] and library.read_bytes() == snapshot
        expect("install", plugin=PLUGIN)
        expect("plugin.inspect", "absent", plugin=PLUGIN)
        assert json.loads(settings.read_text()) == prefs and library.read_bytes() == snapshot
        launch()
        inspect(count=19, visible=5, start="star")
        step(close="true")
        client.wait_absent(PLUGIN)
        library.write_text("invalid JSON")
        launch()
        inspect(readFailed="true")
        capture("read-failed")
        step(close="true")
        client.wait_absent(PLUGIN)
        assert library.read_text() == "invalid JSON"

        # The import path reserves official.* IDs. Repackage a copy under a disposable ID.
        independent = "example.prompt-library"
        source = root / "independent"
        shutil.copytree(bundled, source)
        path = source / "manifest.json"
        metadata = dict(json.loads(path.read_text()), id=independent, name="提示词库导入测试")
        path.write_text(json.dumps(metadata))
        archive = root / "prompt-library.zbox"
        package(source, archive)
        expect("package.import", "installed", path=str(archive))
        expect("plugin.inspect", "absent", plugin=independent)
        expect("invoke", "opened", plugin=independent, command="open")
        metrics = expect("plugin.inspect", "metrics", plugin=independent)
        assert metrics["count"] == "0" and metrics["readFailed"] == "false", metrics
        manifest = data / json.loads(registry.read_text())[independent]["packagePath"] / "manifest.json"
        icons = (manifest.parent / metadata["entry"]).parents[1] / "Resources/PromptMarkets"
        assert {"aishort", "chat", "base", "hero", "guide", "flow"} <= {p.stem for p in icons.glob("*.png")}
        path.write_text(json.dumps(dict(metadata, version="999.0.0", minimumHostVersion="999.0.0")))
        package(source, archive)
        failure = expect("package.import", "error", path=str(archive))
        assert "999.0.0" in failure["message"], failure
        assert expect("plugin.inspect", "metrics", plugin=independent)["pid"] == metrics["pid"]
        expect("uninstall", plugin=independent)
        client.wait_absent(independent)
    print("Prompt Library", version, "GUI checks passed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--screenshots", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="zbox-prompts-") as tmp:
        verify(Path(tmp), args.screenshots.resolve() if args.screenshots else None)
