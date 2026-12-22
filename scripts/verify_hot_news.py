#!/usr/bin/env python3
"""Exercise Trending News in a temporary macOS profile. Fetches all eleven public feeds."""
import argparse
from contextlib import closing
from datetime import datetime, timezone
import json
from pathlib import Path
import re
import tempfile
import time
from urllib.parse import parse_qs, urlsplit

from verify import APP, Client

PLUGIN = "official.hot-news"
ALL = ["weibo", "zhihu", "baidu", "github", "ai", "douyin", "red", "kuaishou", "x", "sina", "hn"]
DEFAULT = ALL[:9]
CACHED = set(ALL) - {"x"}


def verify_x_posts(items):
    now = datetime.now(timezone.utc)
    ids = set()
    replies = []
    languages = []
    for item in items:
        post = item["post"]
        assert item["kind"] == "post" and item["title"].strip() and post["author"].strip()
        link = re.fullmatch(r"https://x\.com/([A-Za-z0-9_]{1,15})/status/([0-9]+)", item["url"])
        assert link and link[1] == post["handle"] and link[2] not in ids, item["url"]
        ids.add(link[2])
        created = datetime.fromisoformat(post["createdAt"].replace("Z", "+00:00"))
        assert 0 <= (now - created).total_seconds() <= 86400 + 60, created
        assert post["language"] in ("zh", "en") and post["replyCount"] > 0
        languages.append(post["language"])
        replies.append(post["replyCount"])
    assert replies and replies == sorted(replies, reverse=True)
    print("X direct links verified:", len(ids), "Chinese:", languages.count("zh"), "English:", languages.count("en"))


def verify(root, screenshots):
    data = root / "data"
    business = data / "business" / PLUGIN
    registry = data / "registry.json"
    manifest = APP.parent / "Development/Bundled" / PLUGIN / "manifest.json"
    version = json.loads(manifest.read_text())["version"]

    def state():
        return json.loads(registry.read_text())[PLUGIN]

    def expect(operation, expected="ok", /, **values):
        reply = client.command(operation, values)
        assert reply["action"] == expected, (operation, reply)
        return reply["values"]

    def invoke(command, expected="ok", **values):
        return expect("invoke", expected, plugin=PLUGIN, command=command, **values)

    def wait_for_sources(feeds):
        deadline = time.monotonic() + 45
        while True:
            current = expect("plugin.inspect", "metrics", plugin=PLUGIN)
            if current["loading"] == "false" and current["feeds"] == ",".join(feeds):
                assert current["windows"] == "1" and not current["failed"], current
                return current
            assert time.monotonic() < deadline, current
            time.sleep(0.1)

    def capture(name):
        if screenshots:
            screenshots.mkdir(parents=True, exist_ok=True)
            time.sleep(0.35)
            invoke("window.chrome.test", "window.chrome", export=str(screenshots / (name + ".png")))

    def move(source, target, capture_drag=False):
        values = {"from": "hot-news.handle." + source, "to": "hot-news.handle." + target}
        if capture_drag and screenshots:
            values["export"] = str(screenshots / "dragging.png")
        expect("ui.drag", **values)

    def home(**options):
        expect("window.open", "opened")
        expect("navigate", page="home")
        expect("ui.search", query="热点")
        assert PLUGIN in expect("ui.launcher", "launcher")["ids"].split(",")
        expect("ui.click", title="热点新闻", **options)

    def saved():
        return {p.stem for p in (business / "boards").glob("*.json")}

    with closing(Client(data, root / "host.log")) as client:
        expect("install", plugin=PLUGIN)
        assert state()["installed"] and state()["enabled"] and state()["version"] == version
        expect("plugin.inspect", "absent", plugin=PLUGIN)
        expect("context", theme="light", skin="clear-sky", language="zh-CN")
        home()
        first = wait_for_sources(DEFAULT)
        assert saved() == set(DEFAULT) - {"x"}
        print("Default sources:", first["count"], "stories")
        capture("overview")
        weibo = json.loads((business / "boards/weibo.json").read_text())
        assert weibo.get("source") in {None, "soso.re", "solarhell.github.io", "60s.viki.moe"}
        for item in weibo["items"]:
            link = urlsplit(item["url"])
            assert (link.scheme, link.netloc, link.path) == ("https", "s.weibo.com", "/weibo")
            assert parse_qs(link.query)["q"][0].strip(), link
        for source in ["weibo", "x", "zhihu", "kuaishou", "github"]:
            count = int(invoke("hot-news.test", view="list", feed=source)["visible"])
            assert count > 0, source
            if source == "weibo":
                assert count == len(weibo["items"])
                print("Weibo source:", weibo.get("source", "weibo.com"))
            if source == "x":
                posts = []
                while len(posts) < count:
                    page = json.loads(invoke("hot-news.test", postsFrom=str(len(posts)))["posts"])
                    assert page
                    posts.extend(page)
                assert count == len(posts)
                verify_x_posts(posts)
                post = posts[0]["post"]
                for query in ("@" + post["handle"], post["author"], posts[0]["title"][:10]):
                    assert int(invoke("hot-news.test", query=query)["visible"]) > 0
                invoke("hot-news.test", query="")
            print(source, "ranked items:", count)
            capture(source)
        invoke("hot-news.test", view="grid")
        home(keyCode="36")
        again = wait_for_sources(DEFAULT)
        assert (first["pid"], first["windowNumber"]) == (again["pid"], again["windowNumber"])
        invoke("window.chrome.test", "window.chrome", click="settings")
        expect("ui.resize", width="1180", height="870")
        categories = expect("ui.settings.state", "settings")["categories"].split(",")
        assert set(categories) == {"基础设置", "应用数据", "应用快捷键"}, categories
        if screenshots:
            expect("ui.export", path=str(screenshots / "settings.png"))
        move("github", "weibo", capture_drag=True)
        reordered = wait_for_sources(["github"] + [f for f in DEFAULT if f != "github"])
        assert (first["pid"], first["windowNumber"]) == (reordered["pid"], reordered["windowNumber"])
        capture("github-first")
        expect("ui.click", identifier="hot-news.reset-order")
        wait_for_sources(DEFAULT)
        move("x", "weibo")
        wait_for_sources(["x"] + DEFAULT[:-1])
        capture("x-overview")
        expect("ui.click", identifier="hot-news.reset-order")
        wait_for_sources(DEFAULT)
        for source in ["sina", "hn"]:
            expect("ui.click", identifier="hot-news.feed." + source)
        current = wait_for_sources(ALL)
        assert current["windowNumber"] == first["windowNumber"]
        assert saved() == CACHED
        counts = {}
        for file in (business / "boards").glob("*.json"):
            items = json.loads(file.read_text())["items"]
            assert items and all(urlsplit(row["url"]).scheme == "https" and row["title"] for row in items)
            if file.stem == "zhihu":
                assert all(i["kind"] == "question" and i["url"].startswith("https://www.zhihu.com/question/") for i in items)
            if file.stem == "kuaishou":
                assert all(i["kind"] == "video" and i["url"].startswith("https://www.kuaishou.com/short-video/") for i in items)
            if file.stem == "github":
                assert all(i["kind"] == "repository" and i["url"] == "https://github.com/" + i["title"] for i in items)
                assert all(len(i.get("summary", "").splitlines()) <= 1 for i in items)
                assert any(i.get("summary") and i.get("metric") for i in items)
            counts[file.stem] = len(items)
        counts["x"] = int(current["count"]) - sum(counts.values())
        assert counts["x"] > 0
        print("All enabled:", counts)
        visible = int(invoke("hot-news.test", view="grid")["visible"])
        assert visible == sum(min(10, count) for count in counts.values()), visible
        print("Overview:", visible, "visible stories")
        if len(weibo["items"]) > 10:
            assert int(invoke("hot-news.test", query=weibo["items"][10]["title"])["visible"]) > 0
            invoke("hot-news.test", query="")
        assert int(invoke("hot-news.test", view="list")["visible"]) == int(current["count"])
        assert int(invoke("hot-news.test", view="list", feed="ai")["visible"]) == counts["ai"]
        expect("context", theme="dark", skin="clear-sky", language="zh-CN")
        capture("full-list")
        invoke("hot-news.test", view="list", feed="x")
        capture("x-dark")
        assert invoke("hot-news.test", query="__zbox_no_such_headline__")["visible"] == "0"
        capture("empty")
        invoke("hot-news.test", view="grid", query="")
        expect("context", theme="light", skin="lavender", language="en")
        capture("english")
        frame = invoke("window.placement.test", "window.frame")
        invoke("window.placement.test", "window.frame", operation="set", x=frame["x"], y=frame["y"], width="780", height="560")
        expect("context", theme="dark", skin="minimal", language="en")
        capture("compact")
        invoke("hot-news.test", view="list", feed="github")
        capture("github-compact")
        invoke("hot-news.test", view="list", feed="x")
        capture("x-compact")
        invoke("hot-news.test", view="grid")
        expect("context", theme="light", skin="clear-sky", language="zh-CN")
        invoke("window.chrome.test", "window.chrome", click="settings")
        expect("ui.click", identifier="hot-news.clear-cache", dialogs=json.dumps([{"button": "取消"}]))
        assert saved() == CACHED
        for source in sorted(ALL):
            expect("ui.click", identifier="hot-news.feed." + source)
        assert wait_for_sources([])["count"] == "0"
        capture("no-sources")
        for source in sorted(ALL):
            expect("ui.click", identifier="hot-news.feed." + source)
        assert wait_for_sources(ALL)["windowNumber"] == first["windowNumber"]
        move("github", "weibo")
        custom = ["github"] + [f for f in ALL if f != "github"]
        wait_for_sources(custom)
        invoke("hot-news.test", close="true")
        client.wait_absent(PLUGIN)
        expect("disable", plugin=PLUGIN)
        prefs = json.loads((business / "settings.json").read_text())
        assert prefs["feedOrder"].split(",") == custom
        assert prefs["feed.sina"] == prefs["feed.hn"] == "true"

    # Simulate an older local installation in the isolated profile, preserving settings and cached boards.
    records = json.loads(registry.read_text())
    local_manifest = data / state()["packagePath"] / "manifest.json"
    local_manifest.write_text(json.dumps(dict(json.loads(local_manifest.read_text()), version="1.1.0")))
    records[PLUGIN]["version"] = "1.1.0"
    registry.write_text(json.dumps(records))
    with closing(Client(data, root / "restart.log")) as client:
        assert state()["version"] != version and not state()["enabled"]
        expect("install", plugin=PLUGIN)
        assert state()["version"] == version and not state()["enabled"]
        assert json.loads((business / "settings.json").read_text()) == prefs and saved() == CACHED
        assert json.loads(expect("actions.invoke", "error", plugin=PLUGIN, action="open")["json"])["code"] == "unavailable"
        expect("plugin.inspect", "absent", plugin=PLUGIN)
        expect("enable", plugin=PLUGIN)
        home()
        expect("disable", plugin=PLUGIN)
        client.wait_absent(PLUGIN)
        expect("uninstall", plugin=PLUGIN)
        assert not state()["installed"] and saved() == CACHED
        expect("install", plugin=PLUGIN)
        expect("plugin.inspect", "absent", plugin=PLUGIN)
        assert json.loads((business / "settings.json").read_text()) == prefs
        expect("window.open", "opened")
        expect("navigate", page=PLUGIN)
        expect("ui.click", identifier="hot-news.clear-cache", dialogs=json.dumps([{"button": "清除"}]))
        assert not saved()
    print("Trending News", version, "GUI checks passed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--screenshots", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="zbox-news-") as tmp:
        verify(Path(tmp), args.screenshots.resolve() if args.screenshots else None)
