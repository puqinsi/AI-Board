# AI Board

[简体中文](README.md) · [Download for Mac](https://github.com/puqinsi/AI-Board/releases/download/v1.0.0/AIBoard-1.0.0-macOS-arm64.zip) · [Releases](https://github.com/puqinsi/AI-Board/releases) · [Checksums](https://github.com/puqinsi/AI-Board/releases/download/v1.0.0/SHA256SUMS.txt)

Keep track of Codex and Antigravity sessions in a small floating macOS panel. See which tasks need your attention, which replies are unread and which sessions are running. Expand the panel to read summaries, save notes and switch back to the client.

<p align="center"><img src="preview/story-collapsed.png" width="209" alt="Collapsed counts"></p>
<p align="center">
  <img src="preview/story-expanded-light.png" width="46%" alt="Light appearance">
  <img src="preview/story-expanded.png" width="46%" alt="Dark appearance">
</p>

The screenshots show fictional storybook conversations. The interface is in Simplified Chinese and follows the system appearance.

## Install

[**v1.0.0 · First stable release**](https://github.com/puqinsi/AI-Board/releases/tag/v1.0.0) uses the same local data folder as the preview builds. Existing notes and settings carry over.

Use an **Apple Silicon Mac with macOS 13 or later** and either or both supported clients. The prebuilt app targets Apple Silicon only.

1. Run `/usr/bin/python3 --version` in Terminal. You need Python 3.9 or later. If prompted for developer tools, run `xcode-select --install` and finish installing them.
2. For Codex, run `brew install zstd` using [Homebrew](https://brew.sh/). Compressed session logs require `/opt/homebrew/bin/zstd`.
3. Download [AIBoard-1.0.0-macOS-arm64.zip](https://github.com/puqinsi/AI-Board/releases/download/v1.0.0/AIBoard-1.0.0-macOS-arm64.zip), unzip it, drag **AIBoard.app** into Applications and open it. The GitHub Source code archives are for building locally.
4. Start a session in a supported client. The panel checks for updates about every five seconds. The first sync may take longer while it reads history. Use the refresh icon for an immediate check. No API key or hook installation is required.

> This build is ad hoc signed and has not been notarized by Apple. If macOS blocks the downloaded app, follow the local build instructions below. Keep system security protections enabled.

To check file integrity, download the ZIP and the matching `SHA256SUMS.txt` into one folder and run this command there.

```bash
shasum -a 256 -c SHA256SUMS.txt
```

## Controls

| Control | Action |
| --- | --- |
| Collapsed bar and header | Click to expand, drag to reposition and use the up arrow to collapse |
| 待我处理 / 未读回复 / 执行中 | Jump to a nonempty group for pending decisions, unread replies or running sessions |
| 打开会话 / 切到 AGY | Open a specific Codex thread or bring Antigravity to the foreground |
| Pencil | Press Return to save a local note, Esc to cancel or Return on an empty field to clear it. Clicking away discards unsaved edits |
| 忽略本轮 / 本轮已处理 | Hide the current turn immediately. This cannot be undone. The task keeps running and a new turn can reappear |
| Menu bar star | Show, hide, reposition, sync, toggle launch at login or quit |

Pending decisions, reviews and blockers remain visible after reading. Ordinary replies leave the unread group when the client marks them read. Antigravity read status is estimated from the last view time. AI Board does not write read receipts.

For explicit task labels, ask the assistant to start a reply with this format. Supported levels are L1, L2 and L3. Common status labels include 待拍板 (decision), 待验收 (review) and 阻塞 (blocked).

```text
[L2｜待拍板] Paper Moon Planet | Choose a cloud color
- 已完成：Drew the little whale
- 待你决定：Blue or purple clouds for the little whale?
- 默认下一步：Color the clouds
```

## Privacy and storage

The app reads client databases, logs and viewing markers locally. It does not upload conversation content. Compatibility depends on the clients' local file formats and may change after client updates.

| Location | Purpose |
| --- | --- |
| `~/.codex/state_5.sqlite` | Codex session index, log paths and read receipts |
| `~/.gemini/antigravity/` | Antigravity summaries, logs and view times |
| `~/.ai-board/state.json` | Local snapshot that may include titles, summaries, workspace paths, notes and sync cursors |

The snapshot is plain text. Keep it out of issues and shared folders. Notes can be removed when the source record and its files remain absent. Back up important notes separately. Hide the panel before screen sharing.

## Troubleshooting

- **Missing panel** — Choose 显示悬浮窗 (show) or 悬浮窗归位 (reset position) from the menu bar.
- **Empty panel** — Start a session under the same macOS account and check the paths above. Read ordinary replies, paused sessions and archived sessions are normally hidden.
- **Sync warning** — Check Python and zstd, then refresh. For schema errors, report client versions and a redacted message. Leave the original databases intact.
- **Upgrade** — Save any edits, disable launch at login in the old version, quit it and back up `~/.ai-board`. Replace the app and re-enable launch at login if needed. Run only one copy at a time.
- **Uninstall** — Disable launch at login, quit and move the app to Trash. Remove `~/.ai-board` separately only if you no longer need its notes and state.

## Build from source

Use an Apple Silicon Mac with a Swift 6 toolchain, Xcode Command Line Tools and zstd at the path above. Run in a logged-in graphical desktop session.

```bash
git clone --branch v1.0.0 https://github.com/puqinsi/AI-Board.git
cd AI-Board
./build.sh
```

The build runs Python regression tests, controller and pixel checks, and a first-launch test against the extracted ZIP. Unavailable display scales are reported as skipped. Cross-display tests require both 1× and 2× screens. Install the ZIP from `dist/` as described above. Its checksum is in the same folder.

Snapshot export keeps only PNG image data. The build checks repository previews, generated snapshots and the app archive. Run `/usr/bin/python3 -B tests/privacy.py` to check repository previews separately. Before sharing, check the visible text for private conversations and notes.

This is an independent project with no affiliation to OpenAI or Google.
