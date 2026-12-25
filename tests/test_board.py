"""用临时数据库、事件日志和真实入口复现跨端会话的关键路径。"""
from __future__ import annotations

import json
import os
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest.mock import patch

SRC = Path(__file__).resolve().parents[1]/"src"
sys.path.insert(0,str(SRC))
import board
import sources
from rules import Conflict, result
from store import load

CHOICE = "[L2｜待拍板] 纸月星球\n- 待你决定：请选一朵云"
REVIEW = "[L2｜待验收] 星光邮局\n- 已完成：萤火虫已出发\n- 待你决定：无\n- 默认下一步：数一数信笺"


class BoardTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.root = self.home/".ai-board"
        self.root.mkdir()
        self.path = self.root/"state.json"
        self.agy = self.home/".gemini/antigravity"
        self.agy.mkdir(parents=True)
        (self.agy/"annotations").mkdir()
        (self.home/".codex").mkdir()
        self.c = sqlite3.connect(self.home/".codex/state_5.sqlite")
        self.a = sqlite3.connect(self.agy/"conversation_summaries.db")
        self.addCleanup(self.c.close)
        self.addCleanup(self.a.close)
        self.c.executescript("""CREATE TABLE threads(id PRIMARY KEY,name,title,cwd,git_branch,rollout_path,updated_at,
          archived,attached_thread_parent_id,source);
          CREATE TABLE thread_read_receipts(thread_id PRIMARY KEY,first_unread_turn,last_published_turn);""")
        self.a.executescript("""CREATE TABLE conversation_summaries(conversation_id PRIMARY KEY,title,status,
          last_modified_time,workspace_uris,last_user_input_time,last_user_input_step_index,step_count,killed,
          source,nesting_depth,parent_conversation_id);""")
        self.now = int(time.time())
        self.sync()

    def sync(self):
        self.c.commit()
        self.a.commit()
        board.execute(self.root,self.home,"sync")
        self.state = load(self.path)
        self.tasks = self.state["tasks"]
        return {k:v for k,v in self.tasks.items() if not v["archived"]}

    def hook(self, event, **args):
        self.a.commit()
        board.execute(self.root,self.home,"hook",dict(conversationId="a",**args),"agy",event)

    def act(self, card, kind="dismiss", text=""):
        data = {k:card[k] for k in ("id","turnKey","revision")}
        board.execute(self.root,self.home,"action",dict(data,action=kind,text=text))

    def codex(self, cid="c", turn="t1", age=0):
        p = self.home/(cid+".jsonl")
        self.c.execute("INSERT OR REPLACE INTO threads VALUES(?, '标题','','','',?,?,0,NULL,'vscode')",(cid,str(p),self.now-age))
        self.event("task_started",cid,turn_id=turn,timestamp=self.now-age)

    def event(self, typ, cid="c", kind="event_msg", timestamp=None, **kwargs):
        with (self.home/(cid+".jsonl")).open("a") as f:
            print(json.dumps(dict(timestamp=timestamp or self.now+1,type=kind,payload=dict(type=typ,**kwargs))),file=f)

    def complete(self, content, cid="c", turn="t1", read=False):
        self.event("task_complete",cid,turn_id=turn,last_agent_message=content)
        self.c.execute("INSERT OR REPLACE INTO thread_read_receipts VALUES(?,?,?)",(cid,None if read else turn,turn))

    def ag(self, start=100, text=None, idx=0):
        status = "CASCADE_RUN_STATUS_"+("IDLE" if text else "RUNNING")
        self.a.execute("INSERT OR REPLACE INTO conversation_summaries VALUES('a','AGY',?,?,'[]',?,?,?,0,'',0,NULL)",
                       (status,start+50,start,idx,idx+2))
        p = self.agy/"brain/a/.system_generated/logs/transcript.jsonl"
        p.parent.mkdir(parents=True,exist_ok=True)
        with p.open("a") as f:
            print(json.dumps(dict(type="USER_INPUT",created_at=start,step_index=idx)),file=f)
            if text:
                print(json.dumps(dict(type="PLANNER_RESPONSE",status="DONE",content=text,created_at=start+5,step_index=idx+1)),file=f)

    def viewed(self, t):
        (self.agy/"annotations/a.pbtxt").write_text("last_user_view_time: { seconds: "+str(t)+" }")

    def test_real_questions_with_negative_prefix(self):
        for choice in ("无法确认颜色，请选择蓝色或紫色", "无需画星星，是否继续？"):
            value = result("[L2｜待验收] 画云\n- 待你决定："+choice)
            self.assertEqual((value["status"],value["decision"]),("waiting_decision",choice))
        self.assertEqual(result("[L2｜已完成] 画云\n- 待你决定：无。")["status"],"reply")

    def test_capacity_and_expiry(self):
        for i in range(45):
            self.codex(str(i),age=90000)
            self.complete(CHOICE,str(i),read=True)
        self.ag(text=REVIEW)
        self.viewed(999)
        self.assertEqual(len(self.sync()),46)
        with patch("board.time.time",return_value=self.now+900000):
            self.assertEqual(len(self.sync()),46)
        self.assertTrue(all(not t["unread"] for t in self.tasks.values()))

    def test_large_output_and_missing_log(self):
        self.codex()
        self.event("custom_tool_call_output",kind="response_item",output="x"*1000000)
        card = self.sync()["codex:c"]
        self.assertEqual((card["status"],card["unread"]),("running",False))
        (self.home/"c.jsonl").unlink()
        self.assertEqual(self.sync()["codex:c"],card)
        self.assertIn("codex",self.state["syncErrors"])

    def pack(self, cid="c", raw=None):
        path = self.home/(cid+".jsonl")
        data = path.read_bytes() if raw is None else raw
        packed = path.with_suffix(".jsonl.zst")
        packed.write_bytes(subprocess.check_output([sources.ZSTD, "-qc"], input=data))
        path.unlink(missing_ok=True)
        return packed

    def test_packed_cache_and_receipts(self):
        self.codex()
        self.complete("仅在未读时可见", read=True)
        self.sync()
        prior = self.state["cursors"]["codex:c"]["fact"]
        self.pack()
        with patch("sources._read_packed", wraps=sources._read_packed) as decoder:
            self.assertFalse(self.sync())
            self.assertEqual(self.state["cursors"]["codex:c"]["fact"], prior)
            self.assertFalse(self.state["syncErrors"])
            self.assertFalse(self.sync())
            self.c.execute("UPDATE thread_read_receipts SET first_unread_turn='t0',last_published_turn='t0'")
            self.assertFalse(self.sync())
            self.assertEqual(decoder.call_count, 1)
            self.c.execute("UPDATE thread_read_receipts SET first_unread_turn='t1',last_published_turn='t1'")
            card = self.sync()["codex:c"]
            self.assertEqual(card["summary"], "仅在未读时可见")
            self.assertEqual(self.sync()["codex:c"], card)
            self.c.execute("UPDATE thread_read_receipts SET first_unread_turn=NULL")
            self.assertFalse(self.sync())
            self.assertNotIn("summary", self.state["cursors"]["codex:c"]["fact"])
            self.assertEqual(decoder.call_count, 2)

    def test_packed_resume_and_ignore(self):
        self.codex()
        self.complete(REVIEW, read=True)
        path = self.home/"c.jsonl"
        old = path.read_bytes()
        packed = self.pack()
        self.c.execute("UPDATE threads SET rollout_path=?", (str(packed),))
        card = self.sync()["codex:c"]
        self.assertEqual(card["status"], "ready_review")
        self.act(card, "memo", "保留备忘")
        self.act(self.sync()["codex:c"])
        path.write_bytes(old)
        self.assertFalse(self.sync())
        self.codex(turn="t2")
        self.c.execute("UPDATE threads SET rollout_path=?", (str(packed),))
        current = self.sync()["codex:c"]
        self.assertEqual((current["status"], current["turnKey"], current["pinNote"]), ("running", "t2", "保留备忘"))
        self.assertNotIn("packed", self.state["cursors"]["codex:c"])
        packed.unlink()
        self.complete("新的回复", turn="t2")
        self.assertTrue(self.sync()["codex:c"]["unread"])
        self.assertFalse(self.state["syncErrors"])

    def test_packed_corruption_does_not_commit_partial_output(self):
        self.codex()
        self.complete("未读")
        p = self.pack()
        card = self.sync()["codex:c"]
        old = self.state["cursors"]["codex:c"]
        self.codex(turn="t2")
        good = self.pack().read_bytes()
        self.codex("other")
        for corrupt in [good + b"bad tail", good + good[:-3], b"not zstd"]:
            p.write_bytes(corrupt)
            self.assertEqual(self.sync()["codex:c"], card)
            self.assertEqual(self.state["cursors"]["codex:c"], old)
            self.assertIn("codex:other", self.tasks)
            self.assertIn("codex", self.state["syncErrors"])
        p.write_bytes(good)
        self.assertEqual(self.sync()["codex:c"]["turnKey"], "t2")
        self.assertFalse(self.state["syncErrors"])

    def test_packed_missing_row_and_archive(self):
        self.codex()
        self.complete("待查看")
        card = self.sync()["codex:c"]
        self.pack()
        self.c.execute("DELETE FROM threads")
        self.sync()
        with patch("board.time.time", return_value=self.now+30):
            self.assertEqual(self.sync()["codex:c"], card)
        self.codex()
        self.c.execute("UPDATE threads SET archived=1")
        self.assertFalse(self.sync())
        self.assertNotIn("codex:c", self.state["cursors"])

    def test_packed_metadata_only_and_missing_unread(self):
        self.codex()
        self.pack(raw=b'{"type":"session_meta","payload":{}}\n')
        self.assertFalse(self.sync())
        self.assertFalse(self.state["syncErrors"])
        self.codex("lost")
        self.complete("未读", "lost")
        (self.home/"lost.jsonl").unlink()
        self.assertFalse(self.sync())
        self.assertIn("codex", self.state["syncErrors"])

    def test_packed_hook_and_read_failure(self):
        self.codex()
        self.complete(CHOICE)
        self.pack()
        self.c.commit()
        board.execute(self.root, self.home, "hook", {"session_id":"c"}, "codex", "Stop")
        card = load(self.path)["tasks"]["codex:c"]
        self.assertEqual(card["status"], "waiting_decision")
        self.codex(turn="t2")
        self.pack()
        with patch("sources.ZSTD", str(self.home/"missing-zstd")):
            self.assertEqual(self.sync()["codex:c"], card)
            self.assertIn("codex", self.state["syncErrors"])
        self.assertEqual(self.sync()["codex:c"]["turnKey"], "t2")
        self.assertFalse(self.state["syncErrors"])

    def test_restore_during_decode_uses_new_turn_immediately(self):
        self.codex()
        self.complete("旧回复", read=True)
        p = self.home/"c.jsonl"
        raw = p.read_bytes()
        self.pack()
        event = sources._event
        def resume(cur, line):
            if not p.exists():
                p.write_bytes(raw)
                self.event("task_started", turn_id="t2")
            event(cur, line)
        with patch("sources._event", side_effect=resume):
            self.assertEqual(self.sync()["codex:c"]["turnKey"], "t2")
        self.assertNotIn("packed", self.state["cursors"]["codex:c"])
        self.assertFalse(self.state["syncErrors"])

    def test_packed_replaced_during_read(self):
        self.codex()
        self.complete("待查看")
        card = self.sync()["codex:c"]
        self.codex(turn="t2")
        packed = self.pack()
        original = sources._event
        def replace(cur, line):
            if packed.exists():
                packed.rename(self.home/"moved.zst")
            original(cur, line)
        with patch("sources._event", side_effect=replace):
            self.assertEqual(self.sync()["codex:c"], card)
            self.assertIn("codex", self.state["syncErrors"])
        (self.home/"moved.zst").rename(packed)
        self.assertEqual(self.sync()["codex:c"]["turnKey"], "t2")
        self.assertFalse(self.state["syncErrors"])

    def test_session_start_is_noop(self):
        for tool in ("codex","agy"):
            board.execute(self.root,self.home,"hook",dict(session_id="c",conversationId="a"),tool,"SessionStart")
        self.assertEqual(self.sync(),{})

    def test_stale_receipt(self):
        self.codex()
        self.event("task_complete",last_agent_message="普通回复",turn_id="t1")
        self.c.execute("INSERT INTO thread_read_receipts VALUES('c',NULL,'t0')")
        self.assertTrue(self.sync()["codex:c"]["unread"])
        self.c.execute("UPDATE thread_read_receipts SET last_published_turn='t1'")
        self.assertFalse(self.sync())
        self.c.execute("UPDATE thread_read_receipts SET first_unread_turn='t1'")
        self.assertEqual(self.sync()["codex:c"]["status"],"reply")

    def test_archive_and_read_review(self):
        self.codex()
        self.complete(REVIEW,read=True)
        t = self.sync()["codex:c"]
        self.assertEqual(t["status"],"ready_review")
        self.assertFalse(t["unread"])
        self.c.execute("UPDATE threads SET archived=1")
        self.assertFalse(self.sync())

    def test_ignore_late_stop_and_new_turn(self):
        self.codex()
        t = self.sync()["codex:c"]
        self.act(t)
        self.complete(CHOICE)
        self.c.execute("UPDATE threads SET name='改名',updated_at=updated_at+6000")
        self.assertFalse(self.sync())
        self.codex(turn="t2")
        self.event("task_complete",turn_id="t1",last_agent_message=CHOICE)
        self.assertEqual(self.sync()["codex:c"]["status"],"running")
        self.assertRaises(Conflict,self.act,t)

    def test_async_question(self):
        self.codex()
        self.event("function_call",kind="response_item",name="request_user_input_async",call_id="id",
                   arguments=json.dumps({"questions":[{"title":"选择哪朵云？"}]}))
        self.event("function_call_output",kind="response_item",call_id="id",output='{"accepted":true}')
        self.assertEqual(self.sync()["codex:c"]["decision"],"选择哪朵云？")
        self.event("message",kind="response_item",role="user")
        self.assertEqual(self.sync()["codex:c"]["status"],"running")

    def test_ordinary_answer_and_cancel(self):
        self.codex()
        self.complete("回答问题")
        self.assertEqual(self.sync()["codex:c"]["status"],"reply")
        self.codex(turn="t2")
        self.event("turn_aborted",turn_id="t2")
        self.assertFalse(self.sync())
        self.assertEqual(result("示例\n"+CHOICE)["status"],"reply")

    def test_no_24h_cutoff_and_no_agents(self):
        self.codex(age=172800)
        self.complete("旧未读")
        for i in range(40):
            self.codex(str(i))
            self.complete("已处理",str(i),read=True)
        self.codex("child")
        self.c.execute("UPDATE threads SET attached_thread_parent_id='c' WHERE id='child'")
        self.assertEqual(set(self.sync()),{"codex:c"})

    def test_agy_retry_same_index(self):
        self.ag()
        self.act(self.sync()["agy:a"])
        self.assertFalse(self.sync())
        self.ag(start=100,text=CHOICE)
        self.assertFalse(self.sync())
        self.ag(start=219,idx=0)
        self.assertEqual(self.sync()["agy:a"]["status"],"running")
        self.ag(start=219,text=REVIEW)
        self.assertEqual(self.sync()["agy:a"]["status"],"ready_review")

    def test_agy_view_during_generation(self):
        self.viewed(110)
        self.ag(text="普通答复")
        self.assertTrue(self.sync()["agy:a"]["unread"])
        self.viewed(151)
        self.assertFalse(self.sync())
        self.a.execute("UPDATE conversation_summaries SET title='改名',last_modified_time=900")
        self.assertFalse(self.sync())

    def test_agy_poll_replaces_summary(self):
        self.ag(text=CHOICE)
        self.assertTrue(self.sync()["agy:a"]["decision"])
        self.ag(start=200)
        self.assertFalse(self.sync()["agy:a"]["decision"])
        self.ag(start=200,text="最终结果")
        self.viewed(201)
        self.assertEqual(self.sync()["agy:a"]["summary"],"最终结果")
        (self.agy/"annotations/a.pbtxt").write_text("archived: true")
        self.assertFalse(self.sync())

    def test_agy_question_and_error(self):
        self.ag()
        self.hook("PreInvocation",invocationNum=0)
        call = dict(name="ask_question",args={"questions":[{"question":"去哪里？"}]})
        self.hook("PreToolUse",toolCall=call)
        self.assertEqual(self.sync()["agy:a"]["decision"],"去哪里？")
        self.hook("PostToolUse",toolCall=call)
        self.assertFalse(self.sync()["agy:a"]["decision"])
        self.hook("Stop",terminationReason="ERROR",error="超时")
        self.assertEqual(self.sync()["agy:a"]["status"],"blocked")

    def test_conflict_and_memo(self):
        self.codex()
        t = self.sync()["codex:c"]
        self.act(t,"memo","蓝色云朵")
        self.assertRaises(Conflict,self.act,t)
        self.complete(REVIEW,read=True)
        current = self.sync()["codex:c"]
        self.assertEqual(current["pinNote"],"蓝色云朵")
        self.assertRaises(Conflict,self.act,current,"read")
        self.assertIn("codex:c",self.sync())

    def test_v1_migration(self):
        self.codex()
        self.complete(CHOICE,read=True)
        t = self.sync()["codex:c"]
        for k in ("turnKey","revision","eventKey","phase"):
            t.pop(k)
        t.update(archived=True,pinNote="保留")
        self.path.write_text(json.dumps(dict(version=1,tasks={"codex:c":t},updatedAt=1,deleted={"agy:a":160})))
        self.ag(text=CHOICE)
        self.assertEqual(set(self.sync()),{"codex:c"})
        self.assertEqual(self.tasks["codex:c"]["pinNote"],"保留")
        self.ag(start=200)
        self.assertIn("agy:a",self.sync())

    def test_cancel_after_final_keeps_unread(self):
        self.codex()
        self.event("message",kind="response_item",role="assistant",phase="final_answer",content=[dict(text="已交付")])
        self.event("turn_aborted",turn_id="t1")
        self.assertEqual(self.sync()["codex:c"]["summary"],"已交付")

    def test_read_reply_does_not_ignore_later_question(self):
        self.codex()
        self.complete("先看结果")
        self.assertRaises(Conflict,self.act,self.sync()["codex:c"],"read")
        self.c.execute("UPDATE thread_read_receipts SET first_unread_turn=NULL")
        self.assertFalse(self.sync())
        self.complete(CHOICE)
        self.assertEqual(self.sync()["codex:c"]["status"],"waiting_decision")

    def test_background_failure_retention_and_recovery(self):
        self.codex()
        self.complete("未读")
        card = self.sync()["codex:c"]
        self.act(card, "memo", "不能丢失")
        before = self.sync()
        def hook():
            board.execute(self.root, self.home, "hook", {"session_id":"c"}, "codex", "Stop")
        with patch.object(sources, "rows", side_effect=sqlite3.OperationalError("database is locked")):
            hook()
            self.assertFalse(load(self.path)["syncErrors"])
            self.assertEqual(self.sync(), before)
            self.assertFalse(self.state["syncErrors"])
            self.assertTrue(self.state["syncPending"]["codex"])
        self.assertEqual(self.sync(), before)
        self.assertFalse(self.state["syncPending"])
        with patch.object(sources, "rows", side_effect=sources.SnapshotChanged()):
            for i in range(3):
                self.assertEqual(self.sync(), before)
                self.assertEqual(bool(self.state["syncErrors"]), i > 0)
        self.assertIn("数据库正在切换", self.state["syncErrors"]["codex"])
        hook()
        self.assertIn("codex", load(self.path)["syncErrors"])
        self.c.execute("UPDATE thread_read_receipts SET first_unread_turn=NULL")
        self.assertFalse(self.sync())
        self.assertFalse(self.state["syncErrors"])
        self.assertFalse(self.state["syncPending"])
        self.assertEqual(self.tasks["codex:c"]["pinNote"], "不能丢失")

    def test_error_detail_is_safe(self):
        self.codex()
        before = self.sync()
        with patch.object(sources, "rows", side_effect=sqlite3.OperationalError("no such column: secret")):
            self.assertEqual(self.sync(), before)
            self.assertEqual(self.state["syncErrors"]["codex"], "Codex 数据库结构不匹配，已保留上次状态")
            self.assertNotIn("secret", self.path.read_text())
        self.assertEqual(self.sync(), before)
        self.assertFalse(self.state["syncErrors"])

    def test_remove_legacy_warning_for_unused_provider(self):
        self.c.close()
        (self.home/".codex/state_5.sqlite").unlink()
        legacy = dict(self.state, syncErrors={"codex":"旧提示"}, syncPending={"codex":True})
        legacy.pop("connected")
        self.path.write_text(json.dumps(legacy))
        board.execute(self.root, self.home, "sync")
        current = load(self.path)
        self.assertNotIn("codex", current["syncErrors"])
        self.assertNotIn("codex", current["syncPending"])

    def test_optional_source_and_disconnection(self):
        path = self.home/".codex/state_5.sqlite"
        self.c.close()
        saved = path.with_suffix(".bak")
        path.rename(saved)
        root = self.home/"fresh"
        for _ in range(2):
            board.execute(root,self.home,"sync")
        self.assertFalse(load(root/"state.json")["syncErrors"])
        self.assertEqual(load(root/"state.json")["connected"], ["agy"])
        saved.rename(path)
        board.execute(root,self.home,"sync")
        self.assertIn("codex", load(root/"state.json")["connected"])
        path.rename(saved)
        for _ in range(2):
            board.execute(root,self.home,"sync")
        self.assertIn("codex", load(root/"state.json")["syncErrors"])

    def test_missing_vs_failure(self):
        self.codex()
        before = self.sync()
        self.c.execute("ALTER TABLE threads RENAME TO missing")
        self.assertEqual(before,self.sync())
        self.assertIn("codex",self.state["syncErrors"])
        self.c.execute("ALTER TABLE missing RENAME TO threads")
        self.c.execute("DELETE FROM threads")
        self.assertEqual(before,self.sync())
        with patch("board.time.time",return_value=self.now+20):
            self.assertEqual(before,self.sync())
        (self.home/"c.jsonl").unlink()
        self.assertEqual(before,self.sync())
        with patch("board.time.time",return_value=self.now+20):
            self.assertFalse(self.sync())

    def test_malformed_file_no_write(self):
        for raw in ("{", '{"version":3,"tasks":{}}','{"version":2,"tasks":{"x":{}}}'):
            self.path.write_text(raw)
            self.assertRaises((ValueError,KeyError),self.sync)
            self.assertEqual(self.path.read_text(),raw)

    def test_legacy_first_input_index(self):
        self.ag(text=CHOICE)
        self.a.execute("UPDATE conversation_summaries SET last_user_input_step_index=-1")
        self.assertEqual(self.sync()["agy:a"]["status"],"waiting_decision")

    def test_late_termination_ignored(self):
        self.ag(text=CHOICE)
        self.hook("Stop",terminationReason="ERROR")
        self.assertEqual(self.sync()["agy:a"]["status"],"waiting_decision")
        self.hook("Stop",terminationReason="USER_CANCELED")
        self.assertIn("agy:a",self.sync())

    def test_receipt_disappears(self):
        self.codex()
        self.complete("只需阅读",read=True)
        self.ag(text="普通回答")
        self.viewed(199)
        self.assertFalse(self.sync())
        (self.agy/"annotations/a.pbtxt").unlink()
        self.c.execute("DELETE FROM thread_read_receipts")
        self.assertFalse(self.sync())

    def test_read_choice_keeps_it_pending(self):
        self.codex()
        self.complete(CHOICE)
        t = self.sync()["codex:c"]
        self.assertTrue(t["unread"])
        self.c.execute("UPDATE thread_read_receipts SET first_unread_turn=NULL")
        self.assertFalse(self.sync()["codex:c"]["unread"])
        self.codex(turn="t2")
        self.complete(CHOICE,turn="t2")
        self.assertTrue(self.sync()["codex:c"]["unread"])

    def test_agy_view_keeps_decision_then_retires_answer(self):
        self.viewed(110)
        self.ag(text=CHOICE)
        self.assertTrue(self.sync()["agy:a"]["unread"])
        self.viewed(160)
        card = self.sync()["agy:a"]
        self.assertEqual((card["unread"],card["status"]),(False,"waiting_decision"))
        self.ag(start=200,text="新一轮普通答复")
        self.assertTrue(self.sync()["agy:a"]["unread"])
        self.viewed(260)
        self.assertFalse(self.sync())

    def test_no_manual_receipt_override(self):
        self.codex()
        self.complete(CHOICE)
        self.viewed(100)
        self.ag(text="普通回复")
        original = self.sync()
        self.assertEqual(len(original),2)
        for t in original.values():
            self.assertRaises(Conflict,self.act,t,"read")
        self.assertEqual(original,self.sync())

    def test_parallel_cli(self):
        self.codex()
        self.ag()
        self.c.commit()
        self.a.commit()
        env = dict(os.environ,HOME=str(self.home),AI_BOARD_DIR=str(self.root),PYTHONDONTWRITEBYTECODE="1")
        shutil.copytree(SRC,self.root/"src")
        paths = [self.home/n for n in ("ai_board_codex_hook.py","ai_board_hook.py")]
        for p in paths:
            shutil.copy(SRC/"hook.py",p)
        def run(i):
            args = [str(paths[0]),"--event","UserPromptSubmit"] if i%2 else [str(paths[1])]
            proc = subprocess.run([sys.executable]+args,env=env,input=json.dumps(dict(
                 session_id="c",conversationId="a",hookEventName="PreInvocation")),capture_output=True,text=True,timeout=8)
            self.assertEqual(proc.stderr,"")
            if not i%2:
                self.assertEqual(json.loads(proc.stdout),{})
        with ThreadPoolExecutor(4) as pool:
            list(pool.map(run,range(8)))
        self.assertEqual(set(load(self.path)["tasks"]),{"codex:c","agy:a"})


if __name__ == "__main__":
    unittest.main()
