#!/usr/bin/env python3
"""保留原入口与 AGY 返回协议。采集失败不得影响原应用会话。"""
import json
import os
import sys
from pathlib import Path

tool = "codex" if "codex" in Path(__file__).name else "agy"
event = ""
try:
    root = Path(os.environ.get("AI_BOARD_DIR") or Path.home()/".ai-board")
    sys.path.insert(0, str(root/"src"))
    from board import execute
    if "--reconcile" in sys.argv or "--seed" in sys.argv:
        execute(root, Path.home(),"sync")
    else:
        payload = json.load(sys.stdin)
        event = sys.argv[sys.argv.index("--event")+1] if "--event" in sys.argv else payload.get("hookEventName","")
        execute(root, Path.home(),"hook",payload,tool,event)
except Exception as exc:
    print("看板采集失败",type(exc).__name__, file=sys.stderr)
finally:
    if tool == "agy" and len(sys.argv)==1:
        print(json.dumps({"decision":"allow"} if event=="Stop" else {}))
