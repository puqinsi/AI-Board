"""检查发布截图的 PNG 块和安装包内容，不在错误中输出敏感值。"""
import argparse
from pathlib import Path
import struct
import zipfile
import zlib

ROOT = Path(__file__).resolve().parents[1]
SIGNATURE = b"\x89PNG\r\n\x1a\n"


def check_png(data):
    """只接受本项目导出的真彩色 PNG，拒绝附加块和尾部数据。"""
    if not data.startswith(SIGNATURE):
        raise ValueError("PNG 文件头异常")
    offset = len(SIGNATURE)
    pixels = zlib.decompressobj()
    while offset + 12 <= len(data):
        size, kind = struct.unpack_from(">I4s", data, offset)
        end = offset + size + 12
        if end > len(data) or zlib.crc32(data[offset+4:end-4]) != int.from_bytes(data[end-4:end], "big"):
            raise ValueError("PNG 块不完整或 CRC 错误")
        payload = data[offset+8:end-4]
        if offset == len(SIGNATURE):
            if kind != b"IHDR" or size != 13 or payload[9] not in (2, 6):
                raise ValueError("仅支持真彩色快照")
        elif kind == b"cICP" and offset == 33 and payload == bytes((12, 13, 0, 1)):
            # 固定的 Display P3 色彩标记只能紧跟 IHDR。
            pass
        elif kind == b"IDAT":
            pixels.decompress(payload)
        elif kind == b"IEND":
            if size or end != len(data) or not pixels.eof or pixels.unused_data:
                raise ValueError("图像流异常或存在尾部数据")
            return
        else:
            raise ValueError("截图包含非必要块或元数据")
        offset = end
    raise ValueError("PNG 缺少结束块")


def check_previews(folder):
    paths = [p for p in folder.rglob("*") if p.is_file()]
    if not paths:
        raise ValueError("缺少预览图")
    for path in paths:
        if path.is_symlink() or path.suffix.lower() != ".png":
            raise ValueError("预览目录仅允许 PNG 文件")
        check_png(path.read_bytes())
    return len(paths)


def check_package(path):
    """解压前核对目录、文件和打包资源，防止混入快照、数据库或私有配置。"""
    prefix = "AIBoard.app/Contents/"
    files = {
        "MacOS/AIBoard": None,
        "_CodeSignature/CodeResources": None,
        "Info.plist": ROOT / "resources/Info.plist",
        "Resources/AppIcon.icns": ROOT / "resources/AppIcon.icns",
    }
    for name in ("board", "rules", "sources", "store"):
        files[f"Resources/src/{name}.py"] = ROOT / f"src/{name}.py"
    allowed = {prefix + name: source for name, source in files.items()}
    dirs = {str(parent) + "/" for name in allowed for parent in Path(name).parents}
    with zipfile.ZipFile(path) as archive:
        if archive.comment:
            raise ValueError("安装包包含附加注释")
        for entry in archive.infolist():
            if entry.comment or (entry.external_attr >> 16) & 0o170000 == 0o120000:
                raise ValueError("安装包包含注释或符号链接")
            if entry.is_dir() and entry.filename in dirs:
                continue
            if entry.filename not in allowed:
                raise ValueError("安装包包含重复项或未声明文件")
            source = allowed.pop(entry.filename)
            data = archive.read(entry)
            if source and data != source.read_bytes():
                raise ValueError("安装包资源与仓库不符")
            if any(marker in data for marker in (b"/Users/", b"/var/folders/", b"-----BEGIN PRIVATE KEY-----")):
                raise ValueError("安装包疑似含个人路径或私钥")
    if allowed:
        raise ValueError("安装包缺少必要文件")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--snapshots", type=Path)
    parser.add_argument("--package", type=Path)
    args = parser.parse_args()
    print("PASS 仓库预览图隐私检查", check_previews(ROOT / "preview"))
    if args.snapshots:
        shots = list(args.snapshots.rglob("*.png"))
        if not shots:
            raise ValueError("缺少生成快照")
        for shot in shots:
            check_png(shot.read_bytes())
        print("PASS 生成快照隐私检查", len(shots))
    if args.package:
        check_package(args.package)
        print("PASS 安装包文件清单、资源一致性与个人路径检查")
