#!/usr/bin/env python3
"""Exercise native tools through a test host without recording, pasting or using personal data."""
import argparse
from contextlib import closing
import gzip
import json
import os
from pathlib import Path
import sqlite3
import tempfile
import time
from unittest.mock import patch
import uuid

from verify import Client


class App:
    def __init__(self, client, data, name):
        self.client = client
        self.id = "official." + name
        self.business = data / "business" / self.id

    def expect(self, host_action, expected="ok", **values):
        reply = self.client.command(host_action, dict(plugin=self.id, **values))
        assert reply["action"] == expected, (self.id, host_action, values, reply)
        return reply["values"]

    def invoke(self, command, expected="ok", **values):
        return self.expect("invoke", expected, command=command, **values)

    def inspect(self):
        return self.expect("plugin.inspect", "metrics")

    def open_twice(self):
        self.invoke("open", "opened")
        first = self.inspect()
        self.invoke("open", "opened")
        second = self.inspect()
        assert first["windows"] == second["windows"] == "1", (first, second)
        assert first["pid"] == second["pid"], (first, second)
        assert first.get("windowNumber") == second.get("windowNumber"), (first, second)
        return second

    def disable(self):
        self.expect("disable")
        self.client.wait_absent(self.id)
        assert self.invoke("open", "error")["code"] == "unavailable"
        self.expect("plugin.inspect", "absent")


def recording(app, root):
    # Another editor can veto a quit after the recording selector has prepared to close.
    app.invoke("open", "opened")
    first = app.inspect()
    assert first["state"] == "selecting" and int(first["screenCount"]) > 0, first
    assert app.invoke("recording.stop", "error")["code"] == "not_recording"
    assert app.invoke("prepareClose", "close.prepared")["allowed"] == "true"
    prepared = app.inspect()
    assert prepared["state"] == "idle" and prepared["screenCount"] == "0", prepared

    def usage():
        return json.loads(app.expect("statistics.inspect", "statistics")["json"])[app.id]

    closed = usage()
    time.sleep(0.05)
    assert closed == usage(), "An invisible recording selector still contributes usage time"
    app.invoke("open", "opened")
    reopened = app.inspect()
    assert reopened["state"] == "selecting" and reopened["screenCount"] == first["screenCount"], reopened
    assert not reopened["output"], reopened
    assert usage()["count"] == "2"
    app.disable()


def recorder(app, root):
    state = app.open_twice()
    assert state["state"] == "idle" and not state["temporary"] and not state["path"], state
    for command in ("recorder.pause-toggle", "recorder.stop"):
        assert app.invoke(command, "error")["code"] == "invalid_state"
    controls = app.invoke("recorder.test", width="440", clickTime="true")
    for field in ("timeSelectable", "subtitleSelectable", "textEditorActive"):
        assert controls[field] == "false", controls
    assert app.inspect()["state"] == "idle"
    app.disable()


def habits(app, root):
    state = app.open_twice()
    assert Path(state["database"]).samefile(app.business / "rituals.sqlite")
    assert state["background"] == "false" and state["habits"] == "0", state

    def step(**values):
        return app.invoke("habit.test", **values)

    # Freeze the plugin clock so checking in across local midnight is deterministic.
    now = str(time.time())
    result = step(now=now, create="water", times="12:00", name="Synthetic water")
    occurrence, = json.loads(result["records"])
    event, habit = occurrence["id"], occurrence["habit"]["id"]
    assert occurrence["status"] == "pending"
    assert json.loads(step(snooze=event)["records"])[0]["snoozes"] == 1
    completed = step(complete=event, progress=habit)
    assert json.loads(completed["records"])[0]["status"] == "completed"
    assert float(completed["progressAmount"]) == occurrence["habit"]["increment"]
    for action, paused in [("pauseToday", "true"), ("resume", "false")]:
        app.invoke("reminders." + action)
        assert step()["paused"] == paused
    backup = root / "habits.sqlite"
    step(backup=str(backup))
    app.invoke("habit.test", "cancelled", deleteHabit=habit, decision="cancel")
    assert step()["habits"] == "1"
    assert step(deleteHabit=habit, decision="delete")["habits"] == "0"
    restored = step(restore=str(backup))
    assert restored["habits"] == "1" and json.loads(restored["records"]) == json.loads(completed["records"])
    app.disable()
    app.expect("enable")
    app.invoke("open", "opened")
    assert json.loads(step(now=now)["records"])[0]["status"] == "completed"
    app.disable()


def input_source(app, root):
    settings = json.loads((app.business / "settings.json").read_text())
    assert settings["automaticSwitching"] == "false" and not settings.get("defaultInputSourceID")
    assert app.invoke("input-source.status")["state"] == "stopped"
    app.client.wait_absent(app.id)
    assert app.invoke("input-source.start", "error")["code"] == "disabled"
    app.client.wait_absent(app.id)

    # The new profile has no app rules and keeps the current OS input source.
    app.expect("window.open", "opened")
    app.expect("navigate", page=app.id)
    app.expect("ui.click", identifier="input-source.automatic")
    assert app.invoke("input-source.start")["state"] == "running"
    first = app.inspect()
    assert app.invoke("input-source.status")["state"] == "running"
    assert app.inspect()["pid"] == first["pid"]
    app.expect("ui.click", identifier="input-source.automatic")
    app.client.wait_absent(app.id)
    assert json.loads((app.business / "settings.json").read_text())["automaticSwitching"] == "false"
    app.disable()


def replies(app, root):
    assert app.open_twice()["phrases"] == "0"
    # ReplyLibrary.copy writes to the system pasteboard. Exercise editing and search only.
    phrase = "First line\n回归测试"
    app.invoke("utility.test", "saved", operation="phrase.add", title="Sample", text=phrase)
    app.invoke("utility.test", operation="search", query="回归", focus="true")
    assert app.inspect()["query"] == "回归"
    saved = app.business / "phrases.json"
    row, = json.loads(saved.read_text())["phrases"]
    assert row["title"] == "Sample" and row["text"] == phrase
    app.expect("uninstall")
    app.client.wait_absent(app.id)
    assert json.loads(saved.read_text())["phrases"] == [row]
    app.expect("install")
    assert app.open_twice()["phrases"] == "1"
    app.disable()


def notes_fixture(source):
    source.mkdir()
    attachment, media = str(uuid.uuid4()), str(uuid.uuid4())
    assets = source / "Accounts" / "Local" / "Media" / media
    assets.mkdir(parents=True)
    # A one-page blank document. Verify that the exporter preserves its bytes.
    (assets / "Sample.pdf").write_bytes(
        b"%PDF-1.4\n1 0 obj\n<</Type/Catalog/Pages 2 0 R>>\nendobj\n"
        b"2 0 obj\n<</Type/Pages/Count 1/Kids[3 0 R]>>\nendobj\n"
        b"3 0 obj\n<</Type/Page/Parent 2 0 R/MediaBox[0 0 40 40]/Resources<<>>>>\nendobj\n"
        b"xref\n0 4\n0000000000 65535 f \n0000000009 00000 n \n0000000054 00000 n \n0000000105 00000 n \n"
        b"trailer\n<</Size 4/Root 1 0 R>>\nstartxref\n182\n%%EOF\n")

    def field(number, value):
        # Only short length-delimited protobuf fields are needed for these two records.
        assert number < 16 and len(value) < 128
        return bytes([number << 3 | 2, len(value)]) + value

    # Checked list item, line break, then an attachment. Run lengths use UTF-16 units.
    checklist = b"\x08\x06" + field(2, b"\x08\x67" + field(5, b"\x10\x01"))
    file_run = b"\x08\x01" + field(12, field(1, attachment.encode()) + field(2, b"com.adobe.pdf"))
    note = field(2, "Hi 🐱\n\ufffc".encode()) + field(5, checklist) + field(5, file_run)
    content = gzip.compress(field(2, field(3, note)))
    outside = gzip.compress(field(2, field(3, field(2, b"Outside the selected folder"))))
    with closing(sqlite3.connect(source / "NoteStore.sqlite")) as db:
        db.executescript("""
            CREATE TABLE Z_METADATA (Z_UUID TEXT);
            CREATE TABLE Z_PRIMARYKEY (Z_ENT INTEGER, Z_NAME TEXT);
            INSERT INTO Z_PRIMARYKEY VALUES (42,'ICNote'),(51,'ICFolder'),(76,'ICAccount');
            CREATE TABLE ZICCLOUDSYNCINGOBJECT (
              Z_PK INTEGER, Z_ENT INTEGER, ZIDENTIFIER TEXT, ZNAME TEXT, ZTITLE1 TEXT, ZTITLE2 TEXT,
              ZOWNER INTEGER, ZPARENT INTEGER, ZFOLDER INTEGER, ZISPASSWORDPROTECTED INTEGER,
              ZMARKEDFORDELETION INTEGER, ZSMARTFOLDERQUERYJSON TEXT, ZMEDIA INTEGER, ZNOTE INTEGER, ZFILENAME TEXT);
            CREATE TABLE ZICNOTEDATA (Z_PK INTEGER, ZNOTE INTEGER, ZDATA BLOB);
            INSERT INTO ZICCLOUDSYNCINGOBJECT
              (Z_PK,Z_ENT,ZIDENTIFIER,ZNAME,ZTITLE1,ZTITLE2,ZOWNER,ZFOLDER,ZMARKEDFORDELETION) VALUES
              (1,76,'account','Local',NULL,NULL,NULL,NULL,0),
              (2,51,'work',NULL,NULL,'Work',1,NULL,0), (3,51,'other',NULL,NULL,'Other',1,NULL,0),
              (4,42,'note',NULL,'Checklist',NULL,NULL,2,0), (5,42,'outside',NULL,'Excluded',NULL,NULL,3,0);
        """)
        db.execute("INSERT INTO Z_METADATA VALUES (?)", (str(uuid.uuid4()),))
        db.execute("INSERT INTO ZICCLOUDSYNCINGOBJECT (Z_PK,Z_ENT,ZIDENTIFIER,ZNOTE,ZMEDIA) VALUES (6,1,?,4,7)", (attachment,))
        db.execute("INSERT INTO ZICCLOUDSYNCINGOBJECT (Z_PK,Z_ENT,ZIDENTIFIER,ZFILENAME) VALUES (7,1,?,'Sample.pdf')", (media,))
        db.executemany("INSERT INTO ZICNOTEDATA VALUES (?,?,?)", [(1, 4, content), (2, 5, outside)])
        db.commit()


def notes(app, root):
    source, destination = root / "notes", root / "exports"
    destination.mkdir()
    app.open_twice()

    def step(**values):
        state = app.invoke("notes-export.test", **values)
        deadline = time.monotonic() + 15
        while state["busy"] == "true":
            assert time.monotonic() < deadline, state
            time.sleep(0.05)
            state = app.invoke("notes-export.test")
        return state

    loaded = step(source=str(source))
    assert loaded["folders"] == "2" and loaded["hasSource"] == "true", loaded
    assert loaded["destination"] == loaded["destinationDisplay"] == str(root / "data" / "ZBox" / "file"), loaded
    assert loaded["ready"] == "true", loaded
    default_export = step(start="true")
    assert Path(default_export["output"]).parent == Path(loaded["destination"]), default_export
    assert len(list(Path(default_export["output"]).rglob("*.md"))) == 2, default_export
    selected = step(destination=str(destination), selectFolder="work")
    assert selected["selected"] == "work" and selected["ready"] == "true", selected
    assert Path(selected["destination"]).samefile(destination)
    result = step(start="true")
    assert result["output"], result
    output = Path(result["output"])
    assert output.parent.samefile(destination)
    markdown, = output.rglob("*.md")
    report, = output.glob("*.txt")
    exported_pdf, = output.rglob("*.pdf")
    original_pdf, = source.rglob("*.pdf")
    assert exported_pdf.read_bytes() == original_pdf.read_bytes()
    body = markdown.read_text()
    assert "- [x] Hi 🐱" in body and exported_pdf.name in body, body
    text = report.read_text()
    assert "Checklist" in text and "Excluded" not in text, text
    app.disable()
    app.expect("enable")
    app.invoke("open", "opened")
    reopened = step()
    assert reopened["selected"] == "work" and Path(reopened["destination"]).samefile(destination), reopened
    assert step(scopeAll="true")["selected"] == "all"
    app.disable()


def clipboard(app, root):
    state = app.open_twice()
    assert state["records"] == "0", state

    def utility(operation, expected="ok", **values):
        return app.invoke("utility.test", expected, operation=operation, **values)

    # The capture probe itself rejects the general pasteboard. Never use the host clipboard.* helpers.
    for value, count in [("First sample", 1), ("第二条", 2), ("第二条", 2)]:
        utility("clipboard.capture", text=value)
        assert int(utility("poll", "polled")["records"]) == count
    utility("clipboard.search", query="第二")
    assert app.inspect()["resultCount"] == "1"
    utility("clipboard.search", query="absent")
    assert app.inspect()["resultCount"] == "0"
    utility("clipboard.search", query="")
    utility("clipboard.select", index="1")
    assert app.inspect()["selection"] == "1"
    utility("copy.first", "copied", paste="false")
    assert utility("poll", "polled")["records"] == "2"
    app.disable()
    app.expect("enable")
    assert app.open_twice()["records"] == "2"
    app.disable()


CASES = {"recorder": recorder, "daily-reminder": habits, "input-source": input_source,
         "reply": replies, "notes-export": notes, "clipboard": clipboard, "recording": recording}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--only", choices=CASES, help="Run one tool in a fresh profile")
    mode.add_argument("--notes-fixture", type=Path, help="Create a new synthetic Notes container for Swift tests, then exit")
    args = parser.parse_args()
    if not __debug__:
        parser.error("Assertions must be enabled")
    if args.notes_fixture:
        notes_fixture(args.notes_fixture)
        return
    names = [args.only] if args.only else list(CASES)
    with tempfile.TemporaryDirectory(prefix="zbox-native-tools-") as temporary:
        root = Path(temporary).resolve()
        data = root / "data"
        notes_fixture(root / "notes")
        board = "zbox.native-tests." + uuid.uuid4().hex
        with patch.dict(os.environ, TOOLBOX_TEST_CLIPBOARD=board, TOOLBOX_NOTES_TEST_SOURCE=str(root / "notes")):
            with closing(Client(data, root / "install.log")) as client:
                for name in names:
                    app = App(client, data, name)
                    app.expect("install")
                    app.expect("plugin.inspect", "absent")
            if "clipboard" in names:
                # Model prior consent only in this disposable profile while the host is stopped.
                registry = data / "registry.json"
                states = json.loads(registry.read_text())
                assert states["official.clipboard"]["clipboardCollectionApproved"] is False
                assert os.environ["TOOLBOX_TEST_CLIPBOARD"] == board
                states["official.clipboard"]["clipboardCollectionApproved"] = True
                registry.write_text(json.dumps(states))
            with closing(Client(data, root / "host.log")) as client:
                for name in names:
                    app = App(client, data, name)
                    CASES[name](app, root)
                    print("PASS", app.id, flush=True)


if __name__ == "__main__":
    main()
