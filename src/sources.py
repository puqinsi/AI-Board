"""原应用只读适配。日志负责轮次和内容，数据库与查看标记负责可见性。"""
from __future__ import annotations

import json
import re
import sqlite3
import subprocess
import time
from contextlib import closing
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import unquote

from rules import clean, result, token


def stamp(value):
    if not value:
        return 0.0
    if isinstance(value, (float, int)):
        return float(value)
    text = value.replace("Z", "+00:00")
    # macOS 自带 Python 3.9 要求小数部分恰好 3 或 6 位。
    text = re.sub(r"\.(\d+)", lambda m: "." + m[1][:6].ljust(6,"0"), text, count=1)
    dt = datetime.fromisoformat(text)
    return (dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)).timestamp()


def database_path(home, tool):
    return home / (".codex/state_5.sqlite" if tool == "codex" else ".gemini/antigravity/conversation_summaries.db")


def rows(home, tool, target=None):
    codex = tool == "codex"
    path = database_path(home, tool)
    if codex:
        sql = """SELECT t.id, t.name, t.title, t.cwd, t.git_branch, t.rollout_path, t.updated_at, t.archived,
                        r.first_unread_turn, r.last_published_turn, t.source
                 FROM threads t LEFT JOIN thread_read_receipts r ON r.thread_id=t.id
                 WHERE t.attached_thread_parent_id IS NULL AND t.source NOT LIKE '%"subagent"%'
                 AND t.source != 'exec'"""
    else:
        sql = """SELECT conversation_id AS id, title, status, last_modified_time, workspace_uris,
                        last_user_input_time, last_user_input_step_index, step_count, killed, source
                 FROM conversation_summaries WHERE nesting_depth=0 AND coalesce(parent_conversation_id,'')=''"""
    if target:
        sql += " AND " + ("t.id" if codex else "conversation_id") + "=?"
    args = (target,) if target else ()
    path = path.resolve()
    try:
        return _read_rows(path, sql, args)
    except (OSError, sqlite3.OperationalError) as exc:
        if not transient(exc):
            raise
    # 同步和 Hook 共用状态锁。只重试一次，两次忙等加退避不超过原 0.6 秒预算。
    time.sleep(0.08)
    return _read_rows(path, sql, args)


class SnapshotChanged(sqlite3.OperationalError):
    pass


def transient(exc):
    return isinstance(exc, (FileNotFoundError, SnapshotChanged)) or (
        isinstance(exc, sqlite3.OperationalError) and str(exc) in (
            "unable to open database file", "database is locked", "database table is locked", "database is busy"
        )
    )


def database_reason(exc):
    # 只输出固定短语，不把数据库路径、SQL 或会话信息写入提示。
    if isinstance(exc, SnapshotChanged):
        return "数据库正在切换"
    if isinstance(exc, FileNotFoundError):
        return "数据库文件暂不可用"
    if isinstance(exc, PermissionError):
        return "无权读取数据库"
    if str(exc) == "unable to open database file":
        return "无法打开数据库"
    if str(exc).startswith(("no such table:", "no such column:")):
        return "数据库结构不匹配"
    if transient(exc):
        return "数据库繁忙"
    if isinstance(exc, sqlite3.DatabaseError) and not isinstance(exc, sqlite3.OperationalError):
        return "数据库格式异常"
    return "数据库读取失败"


def _read_rows(path, sql, args):
    uri = path.as_uri()+"?mode=ro"
    try:
        return _query(uri, sql, args)
    except sqlite3.OperationalError as exc:
        # macOS 自带 SQLite 在最后一个写连接关闭、辅助文件回收后可能报 CANTOPEN。
        if str(exc) != "unable to open database file":
            raise
        before = _checkpoint(path)
        if before is None:
            raise
        records = _query(uri+"&immutable=1", sql, args)
        # 只接受同一份稳定的主库。若原应用恢复写入，丢弃整批并重新走普通只读查询。
        if _checkpoint(path) != before:
            raise SnapshotChanged() from exc
        return records


def _query(uri, sql, args):
    with closing(sqlite3.connect(uri, uri=True, timeout=0.25)) as db:
        db.row_factory = sqlite3.Row
        return [dict(row) for row in db.execute(sql, args)]


def _checkpoint(path):
    st = path.stat()
    for suffix in ("-wal", "-shm", "-journal"):
        try:
            Path(str(path)+suffix).lstat()
        except FileNotFoundError:
            continue
        return None
    with path.open("rb") as fp:
        header = fp.read(20)
        if not header.startswith(b"SQLite format 3\x00") or header[18:20] != b"\x02\x02":
            return None
    return st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns


def uri_workspace(raw):
    try:
        uris = json.loads(raw or "[]")
        raw = uris[0] if isinstance(uris, list) and uris else ""
    except ValueError:
        pass
    return unquote((raw or "").removeprefix("file://"))


def metadata(home, tool, r):
    cid = r["id"]
    if not re.fullmatch(r"[a-zA-Z0-9_-]+", cid):
        raise ValueError("会话标识无效")
    base = dict(id=cid, tool=tool, title=clean(r.get("name") or r["title"], 72))
    if tool == "codex":
        return dict(base, archived=bool(r["archived"]), workspace=r["cwd"] or "", branch=r["git_branch"] or "")
    annotation = home / ".gemini/antigravity/annotations" / (cid+".pbtxt")
    try:
        text = annotation.read_text()
    except FileNotFoundError:
        text = ""
    v = re.search(r"last_user_view_time\s*:\s*\{\s*seconds:\s*(\d+)(?:\s*nanos:\s*(\d+))?", text)
    viewed = int(v[1]) + int(v[2] or 0)/1e9 if v else None
    return dict(base, archived=bool(re.search(r"\barchived:\s*true\b",text)),
                workspace=uri_workspace(r["workspace_uris"]), viewed=viewed)


def running(key, started):
    return dict(turnKey=key, startedAt=started, updatedAt=started, phase="running", status="running")


def question(f, text, marker, when):
    f.update(status="waiting_decision", decision=clean(text) or "等待你确认", phase="asking",
             eventKey=marker, updatedAt=when, read=False)


def decode_question(args):
    if isinstance(args,str):
        try:
            args = json.loads(args)
        except ValueError:
            return ""
    items = (args or {}).get("questions") or []
    return clean(" · ".join(q.get("question") or q.get("title") or "" for q in items if isinstance(q,dict)))


def consume(cur, entry):
    """按事件顺序处理，工具输出再大也不会把未知状态当作执行结束。"""
    p = entry.get("payload", {})
    if not isinstance(p,dict):
        return
    typ = p.get("type")
    when = stamp(entry.get("timestamp"))
    tid = p.get("turn_id")
    if entry.get("type") == "event_msg" and typ == "task_started":
        if tid and tid != cur.get("fact",{}).get("turnKey"):
            cur["fact"] = running(tid, when or stamp(p.get("started_at")))
            cur.pop("final",None)
        return
    f = cur.get("fact")
    if not f or (tid and tid != f["turnKey"]):
        return
    if entry.get("type") == "event_msg":
        if typ == "task_complete":
            text = p.get("last_agent_message") or cur.get("final", "")
            base = running(f["turnKey"],f["startedAt"])
            if text:
                base.update(result(text))
            elif f["status"] in ("waiting_decision","blocked"):
                base.update(f)
            else:
                base.update(status="paused")
            base.update(phase="terminal", updatedAt=when or f["startedAt"], eventKey=token(f["turnKey"],"result",text))
            cur["fact"] = base
            cur.pop("final",None)
        elif typ == "turn_aborted":
            # 用户中止前若已有明确的最终交付物，保留这份结果的提醒。
            final = cur.pop("final", "")
            if final:
                base = running(f["turnKey"], f["startedAt"])
                base.update(result(final),phase="terminal",updatedAt=when,eventKey=token(f["turnKey"],"result",final))
                cur["fact"] = base
            else:
                f.update(status="paused", phase="terminal", updatedAt=when)
        elif typ in ("error", "task_failed") and not p.get("will_retry"):
            f.update(status="blocked", phase="terminal", updatedAt=when, summary=clean(p.get("message") or "执行失败"))
        elif typ in ("request_user_input", "exec_approval_request", "apply_patch_approval_request"):
            question(f,decode_question(p) or p.get("reason"),p.get("call_id") or token(when),when)
        elif typ in ("user_input_response","approval_response") and f["phase"] == "asking":
            cur["fact"] = running(f["turnKey"],f["startedAt"])
    elif entry.get("type") == "response_item" and f["phase"] != "terminal":
        if typ == "function_call" and p.get("name") in ("request_user_input","request_user_input_async"):
            question(f,decode_question(p.get("arguments")),p.get("call_id") or token(when),when)
            f["async"] = p["name"].endswith("_async")
        elif typ == "function_call_output" and f["phase"] == "asking" and p.get("call_id") == f.get("eventKey") and not f.get("async"):
            cur["fact"] = running(f["turnKey"],f["startedAt"])
        elif typ == "message" and p.get("role") == "user" and f["phase"] == "asking":
            cur["fact"] = running(f["turnKey"],f["startedAt"])
        elif typ == "message" and p.get("role") == "assistant" and p.get("phase") == "final_answer":
            cur["final"] = "\n".join(q.get("text","") for q in p.get("content",[]) if isinstance(q,dict))[:2400]


# 由安装器核对本机可执行文件，应用与 Hook 不依赖交互式 shell 的 PATH。
ZSTD = "/opt/homebrew/bin/zstd"


def rollout_file(value):
    """压缩与恢复的短暂共存期优先读取可续写的原文件。"""
    if not value:
        return None
    raw = Path(value)
    if raw.name.endswith(".jsonl.zst"):
        raw = raw.with_suffix("")
    if raw.is_file():
        return raw
    packed = Path(str(raw) + ".zst")
    return packed if packed.is_file() else None


def _event(cur, line):
    # 跳过大段推理、工具回显、token 计量等与生命周期无关的内容。
    if any(tag in line[:180] for tag in (b'"event_msg"', b'"response_item"')):
        if not any(tag in line[:240] for tag in (b'"item_completed"', b'"token_count"', b'"reasoning"', b'"custom_tool_call_output"')):
            consume(cur, json.loads(line))


def _packed_key(st):
    return [st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns]


def _read_packed(path, key):
    # 在独立游标中重放。即使解码器已输出完整事件，坏尾帧也不得覆盖旧状态。
    parsed = {}
    with path.open("rb") as source, subprocess.Popen(
        [ZSTD, "-dcq", "-M128MB"], stdin=source, stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL, bufsize=131072
    ) as decoder:
        try:
            for line in decoder.stdout:
                if not line.endswith(b"\n") or not line.lstrip().startswith(b"{") or not line.rstrip().endswith(b"}"):
                    raise ValueError("压缩日志记录不完整")
                _event(parsed, line)
        except BaseException:
            decoder.kill()
            raise
        if decoder.wait() != 0:
            raise ValueError("压缩日志解码失败")
    if _packed_key(path.stat()) != key or rollout_file(path) != path:
        raise FileNotFoundError("读取期间会话日志发生切换")
    return parsed


def codex(r, cur):
    path = rollout_file(r["rollout_path"])
    try:
        return _read_codex(r, cur, path)
    except FileNotFoundError:
        # 压缩发布或续写恢复恰好发生在读取中时，当轮重新定位一次。
        replacement = rollout_file(r["rollout_path"])
        if replacement is None or replacement == path:
            raise
        return _read_codex(r, cur, replacement)


def _read_codex(r, cur, path):
    if path is None:
        if cur.get("fact") or r["last_published_turn"] or r["first_unread_turn"]:
            raise FileNotFoundError()
        return None
    st = path.stat()
    restore = (cur.get("redacted") and r["first_unread_turn"]
               and r["last_published_turn"] == cur.get("fact", {}).get("turnKey"))
    if path.suffix == ".zst":
        key = _packed_key(st)
        if cur.get("packed") != key or restore:
            parsed = _read_packed(path, key)
            if "fact" not in parsed and (cur.get("fact") or r["last_published_turn"]):
                raise ValueError("压缩日志缺少已发布轮次")
            for field in ("fact", "final", "redacted", "offset", "file", "mtime"):
                cur.pop(field, None)
            cur.update(parsed, packed=key, path=str(path))
    else:
        file_key = [st.st_dev, st.st_ino]
        offset = cur.get("offset", 0)
        if (cur.get("packed") or cur.get("file") != file_key or offset > st.st_size
                or (offset == st.st_size and cur.get("mtime") != st.st_mtime_ns) or restore):
            for field in ("fact", "final", "redacted", "offset", "file", "mtime", "packed"):
                cur.pop(field, None)
            offset = 0
        if st.st_size > offset:
            with path.open("rb") as fp:
                fp.seek(offset)
                while fp.tell() < st.st_size:
                    line = fp.readline()
                    if not line.endswith(b"\n"):
                        break
                    _event(cur, line)
                    offset = fp.tell()
            cur.update(file=file_key, offset=offset, mtime=st.st_mtime_ns, path=str(path))
    # 日志未变化时，来源端仍可能有新的已读回执。
    f = dict(cur.get("fact") or {})
    if not f:
        return None
    if f["phase"] == "terminal" and r["last_published_turn"] == f["turnKey"]:
        f["read"] = not bool(r["first_unread_turn"])
    return f


def input_index(r):
    # 部分 AGY 版本把第一条用户输入在摘要库中记为 -1，在日志中记为 0。
    idx = r["last_user_input_step_index"]
    return 0 if idx == -1 else idx


def agy_key(r):
    started = stamp(r["last_user_input_time"])
    idx = input_index(r)
    if not started or idx is None:
        return None
    return "agy:"+str(idx)+":"+str(round(started*1000000))


def transcript(home, cid):
    folder = home / ".gemini/antigravity/brain" / cid / ".system_generated/logs"
    p = folder / "transcript.jsonl"
    return p if p.is_file() else folder / "transcript_full.jsonl"


def agy(home, r, meta, cur):
    key = agy_key(r)
    if not key:
        return None
    start = stamp(r["last_user_input_time"])
    f = running(key,start)
    if r["killed"]:
        return dict(f,status="paused",phase="terminal")
    if r["status"] == "CASCADE_RUN_STATUS_RUNNING":
        return f
    if r["status"] != "CASCADE_RUN_STATUS_IDLE":
        return None
    p = transcript(home, r["id"])
    if not p.is_file():
        return None
    stat = p.stat()
    signature = [key,stat.st_ino,stat.st_size,stat.st_mtime_ns,r["step_count"]]
    if (cur.get("signature") != signature or
            (cur.get("redacted") and meta["viewed"] is not None and meta["viewed"] < cur["fact"]["updatedAt"])):
        cur.pop("redacted", None)
        matched = False
        last = None
        with p.open("rb") as fp:
            for line in fp:
                if not line.strip():
                    continue
                e = json.loads(line)
                if e.get("type") == "USER_INPUT":
                    matched = (e.get("step_index") == input_index(r) and
                               abs(stamp(e.get("created_at")) - start) < 1.1)
                    last = None
                elif matched:
                    last = e
        if not last or last.get("step_index") != r["step_count"]-1:
            return None
        if last.get("type") != "PLANNER_RESPONSE" or last.get("status") != "DONE" or not last.get("content"):
            return None
        text = last["content"]
        event = token(key,last.get("step_index"),text)
        finished = stamp(r["last_modified_time"])
        if cur.get("fact",{}).get("eventKey") == event:
            finished = cur["fact"]["updatedAt"]
        f.update(result(text),phase="terminal",eventKey=event,updatedAt=finished)
        cur.update(signature=signature,fact=f)
    f = dict(cur["fact"])
    if meta["viewed"] is not None:
        f["read"] = meta["viewed"] >= f["updatedAt"]
    return f
