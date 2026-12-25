"""锁定人工逐字复核过的示例和截图。更换它们前需重新检查所有可见文字。"""
import hashlib
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
IMAGES = {
    "preview/story-collapsed.png": "c620a9a0505462de3886a136d964dc6e87c10eab78c9a7d33ca7ee8b363877c5",
    "preview/story-expanded-light.png": "6a80cae8db7af4280eecb2bc9713c0b27247cc6ecfae5df56496bdc41235853d",
    "preview/story-expanded.png": "c5a9a28a76cbcd26ad51563eff31a85d92ac6c17add5b0b286edb46730c842bb",
}


class StoryTests(unittest.TestCase):
    def test_reviewed_examples(self):
        # 不从构建输出自动更新摘要。元数据检查无法判断可见文字是否属于真实会话。
        fixture = (ROOT / "tests/preview.py").read_text(encoding="utf-8")
        self.assertEqual(hashlib.sha256(fixture.encode()).hexdigest(),
                         "89dd47e31b55339e7742cb762279d8901204882160e5cfa3eac4d3980fdaba6b",
                         "请人工复核所有演示会话和备忘")
        for name, expected in IMAGES.items():
            self.assertEqual(hashlib.sha256((ROOT / name).read_bytes()).hexdigest(), expected,
                             f"请重新逐字复核 {name}")

    def test_only_reviewed_images(self):
        files = {str(p.relative_to(ROOT)) for p in (ROOT / "preview").rglob("*") if p.is_file()}
        self.assertEqual(files, set(IMAGES))
        for name in ("README.md", "README.en.md"):
            text = (ROOT / name).read_text(encoding="utf-8")
            links = re.findall(r"""<img\b[^>]*?\bsrc\s*=\s*["']([^"']+)["']""", text, re.I)
            self.assertCountEqual(links, IMAGES.keys())
            self.assertNotIn("![", text, "请将新增图片加入人工复核清单")
