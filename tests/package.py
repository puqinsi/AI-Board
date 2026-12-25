"""从最终 ZIP 启动，验证独立用户目录下不依赖旧脚本也能完成同步。"""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

with tempfile.TemporaryDirectory() as folder:
    home = Path(folder)
    app = home / "AIBoard.app"
    root = home / ".ai-board"
    subprocess.run(["/usr/bin/ditto", "-x", "-k", sys.argv[1], folder], check=True)
    def verify():
        subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    verify()
    env = dict(os.environ, HOME=folder, AI_BOARD_DIR=str(root), CFFIXED_USER_HOME=folder)
    process = subprocess.Popen([str(app / "Contents/MacOS/AIBoard")], env=env)
    try:
        for _ in range(100):
            if process.poll() is not None:
                raise RuntimeError("应用提前退出")
            if (root / "state.json").exists():
                break
            time.sleep(0.1)
        state = json.loads((root / "state.json").read_text())
        assert state["version"] == 2 and not state["tasks"] and not state["syncErrors"]
        assert not (root / "src").exists()
    finally:
        process.terminate()
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
    verify()
    print("PASS 安装包解压、空目录首次启动、独立同步、签名完整性")
