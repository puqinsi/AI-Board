"""跨进程原子更新。锁内重新读文件，拒绝覆盖损坏或未来版本。"""
from __future__ import annotations

import fcntl
import json
import os
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path


def load(path):
    try:
        raw = path.read_text(encoding="utf-8")
    except FileNotFoundError:
        return {"version": 2, "tasks": {}, "updatedAt": 0, "deleted": {}, "syncErrors": {}, "cursors": {}}
    s = json.loads(raw)
    if s["version"] not in (1, 2) or not isinstance(s["tasks"], dict):
        raise ValueError("看板状态版本或格式异常")
    for key in ("deleted", "syncErrors", "cursors"):
        if not isinstance(s.setdefault(key, {}), dict):
            raise ValueError("看板状态字段异常")
    if not isinstance(s.get("syncPending", {}), dict):
        raise ValueError("重试状态格式异常")
    for tid, t in s["tasks"].items():
        if tid != t["id"] or tid != t["tool"] + ":" + t["conversationId"]:
            raise ValueError("卡片标识异常")
        for k in ("title", "status", "riskLevel", "summary", "completed", "verification", "decision",
                  "nextStep", "pinNote", "workspace", "workspaceLabel", "branch"):
            if not isinstance(t[k], str):
                raise ValueError("卡片字段异常")
        if not all(isinstance(t[k], bool) for k in ("archived","unread")) or not all(
                isinstance(t[k], (int,float)) for k in ("startedAt","updatedAt")):
            raise ValueError("卡片状态异常")
    return s


@contextmanager
def transaction(root):
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    path = root / "state.json"
    with (root / "state.lock").open("a+") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        s = load(path)
        before = json.dumps(s, ensure_ascii=False)
        yield s
        s["version"] = 2
        if before == json.dumps(s, ensure_ascii=False) and path.exists():
            return
        s["updatedAt"] = time.time()
        with tempfile.NamedTemporaryFile(dir=root, delete=False, mode="w", encoding="utf-8") as fp:
            tmp = Path(fp.name)
            try:
                json.dump(s, fp, ensure_ascii=False, allow_nan=False, separators=(",", ":"))
                fp.flush()
                os.fsync(fp.fileno())
                os.replace(tmp, path)
            finally:
                tmp.unlink(missing_ok=True)
