"""使用合成负例确认检查会阻断设备配置、自由文本和私有文件。"""
import io
import struct
import unittest
import zipfile
import zlib

from privacy import ROOT, check_package, check_png, check_previews, SIGNATURE


def chunk(kind, payload):
    return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", zlib.crc32(kind + payload))


class PrivacyTests(unittest.TestCase):
    def setUp(self):
        self.header = SIGNATURE + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 6, 0, 0, 0))
        self.stream = zlib.compress(bytes(5))
        self.end = chunk(b"IEND", b"")
        self.body = chunk(b"IDAT", self.stream) + self.end

    def test_repository_and_clean_image(self):
        check_previews(ROOT / "preview")
        check_png(self.header + self.body)

    def test_only_fixed_color_marker(self):
        p3 = chunk(b"cICP", bytes((12, 13, 0, 1)))
        check_png(self.header + p3 + self.body)
        with self.assertRaises(ValueError):
            check_png(self.header + p3 + p3 + self.body)

    def test_metadata(self):
        for kind in (b"iCCP", b"eXIf", b"tEXt", b"iTXt", b"zTXt", b"pHYs", b"cICP", b"prIv"):
            with self.subTest(kind=kind), self.assertRaises(ValueError):
                check_png(self.header + chunk(kind, b"mock") + self.body)

    def test_trailing_or_corrupt_data(self):
        for body in (self.body + b"mock", self.body[:-1], self.end,
                     chunk(b"IDAT", self.stream + b"mock") + self.end,
                     self.body[:-1] + b"\x00"):
            with self.assertRaises(ValueError):
                check_png(self.header + body)

    def test_private_files(self):
        for filename in ("state.json", ".env", "logs.jsonl", "snapshot.png", "state.sqlite"):
            buf = io.BytesIO()
            with zipfile.ZipFile(buf, "w") as archive:
                archive.writestr("AIBoard.app/Contents/Resources/" + filename, b"mock")
            with self.assertRaisesRegex(ValueError, "未声明文件"):
                check_package(buf)
