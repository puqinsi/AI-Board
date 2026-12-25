#!/usr/bin/env python3
"""看板唯一写入口。Swift 交互、周期同步与两种 Hook 共用同一事务。"""
from __future__ import annotations

import argparse
import copy
import json
import os
import sys
import time
from pathlib import Path

import sources
from rules import Conflict, action, clean, merge, result, token
from store import transaction


def signal(tool, event, payload, row, cursor, observed):
    """按真实轮次接收即时事件。数据库或日志尚未创建时交由下次对账补齐。"""
    if tool == "codex":
        if not observed or observed["phase"] == "terminal":
            return
        key = observed["turnKey"]
        # Stop 可能迟到。缺少 turn_id 时以持久日志为准。
        if event == "Stop" and payload.get("turn_id") == key and payload.get("last_assistant_message"):
            text = payload["last_assistant_message"]
            f = sources.running(key,observed["startedAt"])
            f.update(result(text),phase="terminal",updatedAt=time.time(),eventKey=token(key,"result",text))
            cursor["signal"] = f
        return
    key = sources.agy_key(row)
    if not key or (observed and observed["phase"] == "terminal"):
        return
    f = sources.running(key,sources.stamp(row["last_user_input_time"]))
    now = time.time()
    if event in ("PreToolUse","PostToolUse"):
        tool_call = payload.get("toolCall") or {}
        if tool_call.get("name") != "ask_question" or row["status"] != "CASCADE_RUN_STATUS_RUNNING":
            return
        if event == "PreToolUse":
            text = sources.decode_question(tool_call.get("args"))
            sources.question(f, text, token(key,tool_call.get("id"),text),now)
        else:
            cursor.pop("signal",None)
            return
    elif event == "Stop":
        reason = payload.get("terminationReason")
        if reason == "USER_CANCELED":
            f.update(status="paused",phase="terminal",updatedAt=now)
        elif reason in ("ERROR","MAX_TOKEN_BUDGET_EXCEEDED","MAX_INVOCATIONS","MAX_FORCED_INVOCATIONS"):
            f.update(status="blocked",phase="terminal",updatedAt=now,summary=clean(payload.get("error") or "执行中断"))
        else:
            cursor.pop("signal",None)
            return
        # AGY 未携带独立轮次标识时，仅在来源已停止或能核实本次输入时接受终态。
        if row["status"] == "CASCADE_RUN_STATUS_RUNNING" and cursor.get("invocation") != key:
            return
    else:
        return
    cursor["signal"] = f


def reconcile_one(home, state, tool, row, event="", payload=None):
    cid = row["id"]
    tid = tool+":"+cid
    old = state["tasks"].get(tid, {})
    meta = sources.metadata(home,tool,row)
    if meta["archived"]:
        merge(state,meta,None)
        state["cursors"].pop(tid,None)
        return
    cur = copy.deepcopy(state["cursors"].get(tid,{}))
    if tool == "codex":
        fact = sources.codex(row,cur)
        if fact is None and old and not old.get("archived"):
            raise FileNotFoundError()
    else:
        fact = sources.agy(home,row,meta,cur)
        if event == "PreInvocation" and not (payload or {}).get("invocationNum"):
            cur["invocation"] = sources.agy_key(row)
        if cur.get("invocation") != sources.agy_key(row):
            cur.pop("invocation",None)
    if event:
        signal(tool,event,payload or {},row,cur,fact)
    sig = cur.get("signal")
    if sig:
        current = sources.agy_key(row) if tool=="agy" else (fact or {}).get("turnKey")
        if current != sig["turnKey"] or (fact and fact["phase"]=="terminal"):
            cur.pop("signal",None)
        else:
            fact = sig
    # 无回执属于未知，不能推翻同一条结果已有的可靠阅读证据。
    if fact and fact.get("eventKey"):
        if fact.get("read") is not None:
            cur["receipt"] = [fact["eventKey"], fact["read"]]
        elif cur.get("receipt", [None])[0] == fact["eventKey"]:
            fact = dict(fact,read=cur["receipt"][1])
    # 首次接入只补有依据的历史事项，避免把无查看信号的历史 CLI 回复全部报成新消息。
    if (not old and not state["cursors"].get(tid) and fact and fact["status"]=="reply"
            and fact.get("read") is None and fact["updatedAt"] < state["installedAt"]):
        cur["historical"] = fact["eventKey"]
    if fact and cur.get("historical") and cur["historical"] == fact.get("eventKey") and fact.get("read") is None:
        fact = None
    if fact is None and old and not old.get("archived") and tool=="agy":
        raise ValueError("新结果尚未同步")
    merge(state,meta,fact)
    # 已读普通结果不长期保留消息内容。原端标回未读时重新解析该条日志。
    if (cur.get("fact",{}).get("status") == "reply" and
            (not fact or fact.get("read") is True) and cur["fact"].get("summary")):
        cur["fact"] = {k:v for k,v in cur["fact"].items() if k in (
            "turnKey","eventKey","phase","status","startedAt","updatedAt")}
        cur["redacted"] = True
    if cur:
        state["cursors"][tid] = cur


def sync(home, state, tool, target=None, event="", payload=None):
    name = "Codex" if tool == "codex" else "AGY"
    errors = state["syncErrors"]
    try:
        records = sources.rows(home, tool, target)
    except Exception as exc:
        # 定向 Hook 只处理单条会话，全局健康状态只由完整对账更新。
        if target:
            return
        if sources.transient(exc):
            pending = state.setdefault("syncPending", {})
            if tool not in pending and tool not in errors:
                pending[tool] = True
                return
        errors[tool] = name+" "+sources.database_reason(exc)+"，已保留上次状态"
        return
    if not target:
        state.get("syncPending", {}).pop(tool, None)
    failed = 0
    missing = state.setdefault("missing",{})
    seen = set()
    for row in records:
        tid = tool+":"+row["id"]
        seen.add(tid)
        missing.pop(tid,None)
        try:
            reconcile_one(home,state,tool,row,event,payload)
        except (OSError,ValueError,KeyError,TypeError,AttributeError,IndexError):
            failed += 1
    if target:
        return
    # 仅在完整查询成功、连续缺失且底层记录也已消失时确认删除。
    now = time.time()
    for tid in (set(state["tasks"]) | set(state["cursors"])) - seen:
        if not tid.startswith(tool+":"):
            continue
        cid = tid.split(":",1)[1]
        if tool == "codex":
            rollout = state["cursors"].get(tid,{}).get("path")
            if sources.rollout_file(rollout) is not None:
                missing.pop(tid,None)
                continue
        if tool == "agy" and any((home/".gemini/antigravity/conversations"/(cid+suffix)).exists() for suffix in (".db",".pb")):
            continue
        started = missing.setdefault(tid, now)
        if now-started >= 10:
            state["tasks"].pop(tid,None)
            state["cursors"].pop(tid,None)
            missing.pop(tid,None)
    if failed:
        errors[tool] = f"{name} 有 {failed} 个会话暂未同步，已保留上次状态"
    else:
        errors.pop(tool,None)


def execute(root, home, command, data=None, tool=None, event=""):
    if command == "hook":
        if event == "SessionStart":
            return
        target = (data.get("session_id") or data.get("thread_id")) if tool=="codex" else data.get("conversationId")
        if not target:
            return
    with transaction(root) as state:
        state.setdefault("installedAt",time.time())
        if command == "action":
            action(state,data)
        elif command == "hook":
            sync(home,state,tool,target,event,data)
        else:
            for provider in ("agy","codex"):
                # 允许只安装一端。曾接入的来源丢失时仍走原有重试和提示，保留卡片。
                if provider not in state.get("connected", []):
                    try:
                        sources.database_path(home, provider).stat()
                    except FileNotFoundError:
                        if not any(key.startswith(provider + ":") for key in (*state["tasks"], *state["cursors"])):
                            # 旧版会给从未启用的来源留下告警和重试标志。
                            state["syncErrors"].pop(provider, None)
                            state.get("syncPending", {}).pop(provider, None)
                            continue
                    except OSError:
                        pass  # 无权限等情况交给原有错误分类。
                    state.setdefault("connected", []).append(provider)
                sync(home,state,provider)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command",choices=("sync","action","hook"))
    parser.add_argument("--tool",choices=("agy","codex"))
    parser.add_argument("--event",default="")
    args = parser.parse_args()
    root = Path(os.environ.get("AI_BOARD_DIR") or Path.home()/".ai-board")
    data = {} if args.command=="sync" else json.load(sys.stdin)
    execute(root, Path.home(), args.command, data, args.tool, args.event or data.get("hookEventName",""))


if __name__=="__main__":
    try:
        main()
    except Conflict:
        sys.exit(3)
    except Exception as exc:
        print("看板更新失败",type(exc).__name__,file=sys.stderr)
        sys.exit(2)
