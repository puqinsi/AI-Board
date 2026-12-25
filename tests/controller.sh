#!/bin/bash
# 使用真实 action 命令，替换同步入口以隔离现场会话。
set -euo pipefail
cd "$(dirname "$0")/.."
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
cp "$1/overflow/state.json" "$dir/"
cp -R src "$dir/src"
mv "$dir/src/board.py" "$dir/src/engine.py"
cat > "$dir/src/board.py" <<'PY'
from pathlib import Path
import os
import sys
import subprocess
import time
root = Path(os.environ["AI_BOARD_DIR"])
assert root.resolve() == Path(__file__).resolve().parents[1]
with (root/"invocations.jsonl").open("a") as log:
    if sys.argv[1] == "sync":
        log.write("sync\n")
        time.sleep(0.1)
        sys.exit(0)
    data = sys.stdin.read()
    import json
    log.write(json.dumps(json.loads(data),ensure_ascii=False)+"\n")
sys.exit(subprocess.run([sys.executable,str(root/"src/engine.py"),"action"],input=data,text=True).returncode)
PY
sed '/^\/\/ MARK: - 入口/,$d' src/main.swift > "$dir/main.swift"
cat tests/alignment.swift tests/controller.swift >> "$dir/main.swift"
swiftc -D BOARD_TEST -swift-version 6 "$dir/main.swift" -o "$dir/test-ui"
mkdir -p "$1/alignment"
"$dir/test-ui" "$dir" "$1"
