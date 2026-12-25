# AI 看板 · AI Board

[English](README.en.md) · [下载 Mac 版](https://github.com/puqinsi/AI-Board/releases/download/v1.0.0/AIBoard-1.0.0-macOS-arm64.zip) · [所有版本](https://github.com/puqinsi/AI-Board/releases) · [校验文件](https://github.com/puqinsi/AI-Board/releases/download/v1.0.0/SHA256SUMS.txt)

同时开着多个 Codex 和 Antigravity 会话时，AI 看板把需要你确认的问题、还没读的回复和正在执行的任务放在一个 macOS 悬浮窗里。收起后只占一小条，点开就能看摘要、记备忘、回到原应用。

<p align="center">
  <img src="preview/story-collapsed.png" width="209" alt="收起后按组显示数量">
</p>
<p align="center">
  <img src="preview/story-expanded-light.png" width="46%" alt="浅色看板">
  <img src="preview/story-expanded.png" width="46%" alt="深色看板">
</p>

截图中的故事和对话均为虚构示例。界面为简体中文，跟随系统深浅色。

## 下载与安装

[**v1.0.0 · 首个正式版**](https://github.com/puqinsi/AI-Board/releases/tag/v1.0.0) 沿用测试版的本地数据目录。已使用测试版的用户可以保留现有备忘和设置。

适用于 **Apple Silicon（M 系列）Mac，macOS 13 或更高版本**。支持单独使用 Codex 或 Antigravity，也可以同时使用。预编译包不支持 Intel Mac。

1. 在终端运行 `/usr/bin/python3 --version`。需要 Python 3.9 或更高版本。如果系统提示安装开发者工具，请先运行 `xcode-select --install` 并完成安装。
2. 使用 Codex 时建议通过 [Homebrew](https://brew.sh/) 运行 `brew install zstd`。读取压缩的会话日志需要 `/opt/homebrew/bin/zstd`。
3. 下载 [AIBoard-1.0.0-macOS-arm64.zip](https://github.com/puqinsi/AI-Board/releases/download/v1.0.0/AIBoard-1.0.0-macOS-arm64.zip)，解压后把 **AIBoard.app** 拖进「应用程序」，再双击打开。GitHub 标为 Source code 的文件供自行编译使用。
4. 打开受支持的客户端，发起一个会话。看板约每 5 秒同步一次，也可以点右上角刷新。首次同步需要解析历史记录，可能稍慢。无需配置 API Key 或安装 Hook。

> 应用使用本地临时签名，未经过 Apple 公证。macOS 可能阻止直接打开下载的应用。如果无法启动，可按下方步骤从源码构建。请保留系统安全设置。

下载 ZIP 和同一版本的 `SHA256SUMS.txt` 后，可在两者所在目录核对文件完整性。

```bash
shasum -a 256 -c SHA256SUMS.txt
```

## 怎么用

| 操作 | 效果 |
| --- | --- |
| 点击收起条，拖动标题区域 | 展开看板，移动窗口。点右上角箭头收起 |
| 点击顶部非空分组 | 跳到待我处理、未读回复或执行中 |
| 打开会话 / 切到 AGY | Codex 尝试直达对应会话。Antigravity 仅切到应用 |
| 点击铅笔 | 回车保存本地备忘，Esc 取消，清空后回车删除。点击别处会放弃未保存的编辑 |
| 忽略本轮 / 本轮已处理 | 从看板隐藏本轮，无法撤销。不会中断任务，下一轮仍可出现 |
| 点击菜单栏星形图标 | 显示、隐藏、归位、同步、设置登录启动或退出 |

**待我处理** 会保留需要确认、验收或受阻的事项。普通回复在客户端已读后会从未读组移出。Antigravity 的已读状态根据最后查看时间估算。打开会话本身不会由看板写入已读回执。

如果想让助手主动标记待办，可以请它在回复开头使用下面的格式。支持 L1、L2、L3，常用状态包括「待拍板」「待验收」「阻塞」。

```text
[L2｜待拍板] 纸月星球｜挑选云朵颜色
- 已完成：画好了小鲸鱼
- 待你决定：给小鲸鱼画蓝色还是紫色的云？
- 默认下一步：给云朵上色
```

## 隐私与数据

看板以只读方式查询本机客户端的数据库、会话日志和查看标记，不向远端发送会话内容。它依赖客户端的本地文件格式，客户端升级后可能需要适配。

| 位置 | 用途 |
| --- | --- |
| `~/.codex/state_5.sqlite` | Codex 索引、日志路径和已读回执 |
| `~/.gemini/antigravity/` | Antigravity 摘要库、会话日志和查看时间 |
| `~/.ai-board/state.json` | 看板自己的本地快照，可能包含标题、摘要、工作目录、备忘和同步游标 |

快照是明文文件，请勿上传到 Issue。备忘跟随会话，源记录和对应文件持续消失后会被清理。重要内容请另行保存。共享屏幕前可从菜单栏隐藏浮窗。

## 常见问题

- **找不到浮窗**　从菜单栏选择「显示悬浮窗」或「悬浮窗归位」。
- **空看板**　确认客户端已在当前 Mac 用户下产生会话，检查上表中的路径。已读普通回复、暂停和归档的会话通常不显示。
- **同步异常**　先检查 Python 和 zstd，再刷新。出现数据库结构不匹配时，请反馈客户端版本和脱敏后的错误信息。无需删除原始数据库。
- **升级**　先保存备忘，关闭旧版的登录启动并退出。备份 `~/.ai-board`，替换应用后再按需开启登录启动。请避免同时运行两份看板。
- **卸载**　关闭登录启动并退出，把应用移到废纸篓。若不再需要备忘和本地状态，可另行移除 `~/.ai-board`。

## 从源码构建

使用 Apple Silicon Mac、Swift 6 工具链、Xcode 命令行工具和上述 zstd。请在已登录的图形桌面会话中运行。

```bash
git clone --branch v1.0.0 https://github.com/puqinsi/AI-Board.git
cd AI-Board
./build.sh
```

构建脚本会运行 Python 回归、原生控制器和像素对齐检查，并解压测试首次启动。未连接的屏幕倍率会明确跳过，跨屏测试需要同时连接 1× 和 2× 屏幕。通过后从 `dist/` 取出 ZIP 和校验文件，按安装步骤使用。

截图导出只保留 PNG 图像数据。构建时会检查仓库预览图、新生成的快照和安装包。单独运行 `/usr/bin/python3 -B tests/privacy.py` 可检查仓库预览图。分享前仍需人工确认画面中没有真实会话或备忘。

本项目由社区独立维护，与 OpenAI 和 Google 无隶属关系。
