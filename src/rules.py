"""两端共用的卡片语义和状态转换。"""
from __future__ import annotations

import hashlib
import json
import re
from pathlib import Path

HEADER = re.compile(r"^[\s*_`>#-]*\[\s*(L[123])\s*[｜|]\s*([^\]\n]+?)\s*\]\s*([^\n]*)")
FIELDS = {"已完成": "completed", "验证": "verification", "待你决定": "decision", "默认下一步": "nextStep"}
TEXT_FIELDS = ("completed", "verification", "decision", "nextStep", "summary")
STATES = {"待拍板": "waiting_decision", "待确认": "waiting_decision", "待验收": "ready_review",
          "阻塞": "blocked", "异常": "blocked", "失败": "blocked", "挂起": "paused", "暂停": "paused"}


def token(*parts):
    return hashlib.sha256(json.dumps(parts, ensure_ascii=False, sort_keys=True).encode()).hexdigest()[:24]


def clean(text, limit=120):
    line = " ".join(str(text or "").replace("**", "").replace("`", "").split())
    return line if len(line) <= limit else line[:limit-1] + "…"


def result(content):
    """仅识别开头的交接卡，引用的示例与普通回答不得生成验收任务。"""
    head = (content or "").strip()[:2400]
    match = HEADER.match(head)
    if not match:
        return dict(status="reply", summary=clean(next((s for s in head.splitlines() if s.strip() and not s.startswith("```")), "")))
    level, label, title = match.groups()
    fields = {}
    for line in head[match.end():].splitlines()[:7]:
        f = re.match(r"^[\s*•-]*(已完成|验证|待你决定|默认下一步)[*\s]*[：:][*\s]*(.*)", line)
        if f:
            fields[FIELDS[f[1]]] = clean(f[2])
        elif line.strip() and fields:
            break
    choice = fields.get("decision", "")
    if choice.lower().rstrip("。.") in {"无", "暂无", "无，确认即继续/收尾", "none", "n/a", "-", "—"}:
        fields["decision"] = ""
    status = STATES.get(label.strip(), "reply")
    if fields.get("decision") and status in ("reply", "ready_review"):
        status = "waiting_decision"
    summary = fields.get("completed") or clean(title) or fields.get("nextStep", "")
    return dict(status=status, riskLevel=level, summary=summary, **fields)


def meaningful_revision(card):
    return token(card["turnKey"], card["status"], card.get("eventKey"), *(card.get(k) for k in TEXT_FIELDS), card.get("pinNote"))


def merge(state, source, fact):
    """只有实际轮次事件才能建立卡片。阅读、归档和本地忽略彼此独立。"""
    cid = source["id"]
    tid = source["tool"] + ":" + cid
    tasks = state["tasks"]
    old = tasks.get(tid, {})
    if source.get("archived"):
        if old:
            old.update(archived=True, unread=False, sourceArchived=True)
        return
    if not fact or not fact.get("turnKey"):
        if old and source.get("title"):
            old["title"] = source["title"]
        return
    key = fact["turnKey"]
    started = fact.get("startedAt", 0)
    # 旧版删除标记只能由可证实的下一轮输入解除。
    if tid in state["deleted"]:
        if started <= state["deleted"][tid]:
            return
        del state["deleted"][tid]
    same = old.get("turnKey") == key
    if old.get("turnKey") and not same and started < old.get("startedAt", 0):
        return
    if same and old.get("dismissed"):
        return
    if same and old.get("phase") == "terminal" and fact.get("phase") == "running":
        return
    status = fact["status"]
    event = fact.get("eventKey", key)
    is_same_result = same and old.get("eventKey") == event
    read = fact.get("read")
    if status == "running":
        unread = False
    elif read is not None:
        unread = not read
    elif is_same_result:
        unread = old["unread"]
    else:
        unread = True
    archived = status == "paused" or (status == "reply" and not unread)
    # 未读历史之外的普通完成回复只保留轻量游标，不复制聊天内容。
    if archived and not old.get("pinNote"):
        tasks.pop(tid, None)
        return
    ws = source.get("workspace", "")
    label = "独立对话" if not ws or "/Documents/Codex/" in ws else Path(ws).name
    card = dict(id=tid, conversationId=cid, tool=source["tool"], title=source.get("title") or old.get("title") or cid[:8],
                workspace=ws, workspaceLabel=label, branch=source.get("branch", ""), riskLevel=fact.get("riskLevel","L1"),
                pinNote=old.get("pinNote", ""), status=status, unread=unread, archived=archived,
                turnKey=key, eventKey=event, phase=fact.get("phase", "terminal"),
                updatedAt=fact.get("updatedAt") or started, startedAt=started)
    card.update({field: fact.get(field, "") for field in TEXT_FIELDS})
    card["revision"] = meaningful_revision(card)
    tasks[tid] = card


class Conflict(Exception):
    pass


def action(state, request):
    card = state["tasks"].get(request.get("id"))
    if not card or card["archived"] or not card.get("turnKey") or any(
            request.get(k) != card.get(k) for k in ("turnKey", "revision")):
        raise Conflict()
    kind = request.get("action")
    if kind == "memo":
        card["pinNote"] = request["text"].strip()
        card["revision"] = meaningful_revision(card)
    elif kind == "dismiss":
        card.update(archived=True, unread=False, dismissed=True)
    else:
        raise Conflict()
