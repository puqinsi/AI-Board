extension HoverActionButton {
    fileprivate var usesNativeActionSymbol: Bool {
        precondition(image != nil && actionIcon != nil)
        return image === actionIcon?.symbol
    }
}

extension BoardAppController {
    @MainActor
    func audit(directory: URL) async throws {
        precondition(StatusInfo.isMeaningfulDecision("无，是否继续？"))
        precondition(StatusInfo.isMeaningfulDecision("无需重启，是否继续？"))
        precondition(!StatusInfo.isMeaningfulDecision("无。"))
        let button = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = button.button {
            updateStatusBarIcon(b)
            let image = b.image
            precondition(image != nil)
            for _ in 0..<50 { updateStatusBarIcon(b) }
            precondition(b.image === image)
        }
        NSStatusBar.system.removeStatusItem(button)
        setupPanel()
        func pillText() -> String {
            let pill = contentContainer.subviews.first as! DraggablePillView
            let label = pill.subviews.compactMap { $0 as? NSTextField }.first!
            precondition(pill.accessibilityLabel()?.contains(label.stringValue) == true)
            return label.stringValue
        }
        render()
        precondition(pillText() == "等待同步")
        isExpanded = true
        reloadState(force: true)
        precondition(!panel.isVisible && statusItem == nil)
        // 原生模糊遮罩与内容图层应始终使用同一个轮廓。
        for expanded in [false, true, false, true] {
            isExpanded = expanded
            render()
            if expanded {
                precondition(panel.frame.width == 420)
            } else {
                precondition(panel.frame.height == 40)
                let pill = contentContainer.subviews.first as! DraggablePillView
                let numbers = pill.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
                precondition(numbers == ["9", "1", "2"])
                precondition(pill.accessibilityLabel() == "展开 AI 看板，9 待我处理，1 未读回复，2 执行中")
            }
            let mask = visualEffect.maskImage!
            let radius: CGFloat = expanded ? 19 : 20
            precondition(mask.size == panel.frame.size && mask.size == tint.bounds.size)
            precondition(visualEffect.layer?.cornerRadius == radius && tint.layer?.cornerRadius == radius)
            let bitmap = NSBitmapImageRep(data: mask.tiffRepresentation!)!
            let w = bitmap.pixelsWide, h = bitmap.pixelsHigh
            for x in [0, w-1] {
                for y in [0, h-1] { precondition(bitmap.colorAt(x:x, y:y)!.alphaComponent == 0) }
            }
            precondition(bitmap.colorAt(x:w/2, y:h/2)!.alphaComponent == 1)
            render()
            precondition(visualEffect.maskImage === mask)
        }
        precondition(sections[.attention].count == 9 && sections[.replies].count == 1 && sections[.running].count == 2)
        precondition(syncIssue == "AGY 同步异常")
        let scroll = currentScrollView!
        precondition(scroll.documentView!.subviews.filter { $0 is TaskCardView }.count == 12)
        precondition(scroll.documentView!.frame.height > scroll.frame.height)
        // 点击图标、标签或计数必须触发同一分组，不被浮窗拖动手势截获。
        let header = contentContainer.subviews.last as! DraggablePillView
        let tiles = header.subviews.flatMap { $0.subviews }.compactMap { $0 as? HoverActionButton }
        precondition(tiles.count == 3)
        for tile in tiles {
            let section = BoardSection(rawValue: tile.tag)!
            precondition(tile.action == #selector(jumpToSection(_:)))
            precondition(tile.accessibilityLabel() == "\(section.title) \(sections[section].count)")
            precondition(tile.subviews.count == 3)
            for child in tile.subviews {
                let center = NSPoint(x: child.frame.midX, y: child.frame.midY)
                precondition(header.hitTest(tile.convert(center, to: contentContainer)) === tile)
            }
            tile.performClick(nil)
            let limit = scroll.documentView!.frame.height - scroll.contentView.bounds.height
            precondition(abs(scroll.contentView.bounds.minY - min(sectionOffsets[section]!, limit)) < 1)
        }
        precondition(scroll.contentView.bounds.minY > 600)

        let task = sections[.attention].first(where: { $0.status == "ready_review" })!
        let review = sections[.attention].first(where: { $0.status == "waiting_decision" })!
        let unreadReply = sections[.replies][0]
        func buttons(_ entry: TaskItem) -> [HoverActionButton] {
            currentScrollView!.documentView!.subviews.flatMap { $0.subviews }
                .compactMap { $0 as? HoverActionButton }.filter { $0.task?.id == entry.id }
        }
        func trigger(_ entry: TaskItem, _ selector: Selector) {
            let b = buttons(entry).first(where: { $0.action == selector })!
            precondition(b.isEnabled)
            b.performClick(nil)
        }
        var runningFrames: [NSRect]?
        for entry in [task, review, unreadReply] + sections[.running] {
            let actions = buttons(entry).sorted { $0.frame.minX < $1.frame.minX }
            precondition(actions.map { $0.action } == [#selector(openTask(_:)), #selector(editMemo(_:)), #selector(dismissTurn(_:))])
            precondition(actions.allSatisfy { $0.menu == nil && $0.isEnabled })
            let card = actions[0].superview!
            precondition(actions[0].frame.width == 80)
            for action in actions {
                precondition(card.bounds.contains(action.frame) && action.frame.height >= 24)
                precondition(!action.attributedTitle.string.hasPrefix(" "))
                for x in [action.frame.minX + 1, action.frame.midX, action.frame.maxX - 1] {
                    let point = NSPoint(x: x, y: action.frame.midY)
                    precondition(card.hitTest(card.convert(point, to: card.superview)) === action)
                }
            }
            precondition(actions[1].toolTip == "添加备忘")
            precondition(actions[2].toolTip == (entry.status == "ready_review" ? "本轮已处理" : "忽略本轮"))
            precondition(actions[0].frame.maxX < actions[1].frame.minX && actions[1].frame.maxX < actions[2].frame.minX)
            if entry.status == "running" {
                let frames = actions.map { $0.frame }
                if let runningFrames { precondition(runningFrames == frames) }
                runningFrames = frames
                precondition(actions.dropFirst().allSatisfy {
                    $0.attributedTitle.string.isEmpty && $0.image != nil && $0.imagePosition == .imageOnly
                        && $0.frame.size == NSSize(width: 24, height: 24)
                })
                precondition(actions[2].accessibilityLabel() == "忽略本轮")
                precondition(actions.allSatisfy { $0.frame.midY == actions[0].frame.midY })
                precondition(actions[1].frame.minX - actions[0].frame.maxX == 8)
                precondition(actions[2].frame.minX - actions[1].frame.maxX == 8)
            } else {
                precondition(actions[2].attributedTitle.string.contains(actions[2].toolTip!))
            }
            let labels = actions[0].superview!.subviews.compactMap { $0 as? NSTextField }
            precondition(!labels.contains { ["待你回答","回复摘要","下一步","新回复"].contains($0.stringValue) })
            precondition(labels.allSatisfy { !actions[0].frame.intersects($0.frame) })
        }
        print("PASS 统计栏图标、文案与数字点击定位/收起计数/操作区边缘命中/图文紧凑与按钮间距")
        precondition(focusContent(review) == review.decision && focusContent(unreadReply) == unreadReply.summary)
        var sample = unreadReply
        sample.summary = sample.title
        sample.nextStep = "已闭环"
        precondition(focusContent(sample) == nil)
        sample.nextStep = "  请核对\n记录  "
        precondition(focusContent(sample) == "请核对 记录")
        sample.revision = nil
        let stale = fullCard(sample, width: 388).subviews.compactMap { $0 as? HoverActionButton }
        precondition(stale.filter { $0.isEnabled }.map { $0.action } == [#selector(openTask(_:))])

        func waitUntil(_ done: () -> Bool) async throws {
            for _ in 0..<150 {
                if done() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            preconditionFailure("异步命令超时")
        }
        let invoking = directory.appendingPathComponent("invocations.jsonl")
        try Data().write(to: invoking)
        runSync()
        runSync()
        try await waitUntil { !syncInProgress }
        let log = try String(contentsOf: invoking, encoding: .utf8)
        precondition(log.split(separator: "\n").count == 1 && log.contains("sync"))

        // 通过与真实文本框相同的委托入口验证两次独立编辑。
        let editor = NSTextView()
        editor.string = "取消的内容"
        trigger(task, #selector(editMemo(_:)))
        let field = memoField!
        field.stringValue = "正在输入的备忘"
        let location = currentScrollView!.contentView.bounds.origin
        let current = currentScrollView!
        precondition(panel.appearance == nil)
        let original = NSApp.appearance
        let actionButton = buttons(task).first { $0.action == #selector(openTask(_:)) }!
        if let low = NSScreen.screens.first(where: { $0.backingScaleFactor == 1 }),
           let high = NSScreen.screens.first(where: { $0.backingScaleFactor == 2 }) {
            let origin = panel.frame.origin
            let actions = buttons(task) + buttons(unreadReply) + sections[.running].flatMap { buttons($0) }
            let frames = actions.map { $0.frame }
            for screen in [low, high, low, high] {
                panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.minX + 50, y: screen.visibleFrame.minY + 60))
                let scale = screen.backingScaleFactor
                precondition(panel.backingScaleFactor == scale)
                precondition(memoField === field && field.stringValue == "正在输入的备忘")
                precondition(currentScrollView === current && current.contentView.bounds.origin == location)
                for (button, frame) in zip(actions, frames) {
                    precondition(button.window === panel && button.frame == frame)
                    precondition(button.usesNativeActionSymbol == (scale == 2))
                    let y = button.superview!.frame.minY * scale
                    precondition(y.rounded() == y)
                }
            }
            panel.setFrameOrigin(origin)
            print("PASS 同窗口往返切屏/原按钮实例与尺寸/符号切换/卡片像素对齐/草稿与滚动位置")
        }
        var oldTint: CGColor?
        var oldButton: CGColor?
        for theme in [NSAppearance.Name.aqua, .darkAqua, .aqua] {
            NSApp.appearance = NSAppearance(named: theme)
            try await waitUntil { self.panel.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == theme }
            let color = tint.layer!.backgroundColor!
            let bg = actionButton.layer!.backgroundColor!
            if let oldTint, let oldButton { precondition(oldTint != color && oldButton != bg) }
            oldTint = color
            oldButton = bg
            precondition(currentScrollView === current && current.contentView.bounds.origin == location)
            precondition(memoField === field && field.stringValue == "正在输入的备忘")
        }
        NSApp.appearance = original
        for _ in 0..<50 { reloadState(force: true) }
        precondition(memoField === field)

        let cancels = control(memoField!, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        precondition(cancels && memoField == nil && editingTask == nil && pendingActionIds.isEmpty)
        trigger(task, #selector(editMemo(_:)))
        editor.string = "保存的备忘"
        let commits = control(memoField!, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        precondition(commits && pendingActionIds.contains(task.id))
        try await waitUntil { pendingActionIds.isEmpty }
        precondition(state.tasks[task.id]!.pinNote == "保存的备忘")

        requestAction(.dismiss, task: task)
        try await waitUntil { pendingActionIds.isEmpty }
        precondition(actionFailure?.contains("卡片已更新") == true)
        precondition(sections[.attention].count == 9)
        precondition(state.tasks[task.id]!.unread)
        precondition(!state.tasks[review.id]!.unread)
        trigger(task, #selector(editMemo(_:)))
        editor.string = " "
        precondition(control(memoField!, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        try await waitUntil { pendingActionIds.isEmpty }
        precondition(state.tasks[task.id]!.pinNote.isEmpty)
        trigger(unreadReply, #selector(dismissTurn(_:)))
        try await waitUntil { pendingActionIds.isEmpty }
        precondition(actionFailure == nil)
        precondition(sections[.replies].isEmpty)
        precondition(sections[.attention].count == 9 && sections[.running].count == 2)

        let stateURL = directory.appendingPathComponent("state.json")
        let bytes = try Data(contentsOf: stateURL)
        try Data("invalid json".utf8).write(to: stateURL, options: .atomic)
        reloadState(force: true)
        precondition(stateReadFailed && sections[.attention].count == 9 && sections[.running].count == 2)
        precondition(syncIssue?.contains("显示上次同步内容") == true)
        try bytes.write(to: stateURL, options: .atomic)
        reloadState(force: true)
        precondition(!stateReadFailed && syncIssue == "AGY 同步异常")

        // 仅替换临时目录中的快照，覆盖有卡、清空、反复重绘和同步异常。
        let empty = Data(#"{"version":2,"updatedAt":1,"tasks":{},"syncErrors":{}}"#.utf8)
        let messages = ["喝杯咖啡吧", "摸鱼时间到", "风平浪静", "清空啦！", "AI 偷懒中"]
        precondition(Self.idleMessages == messages)
        for _ in 0..<10 {
            let previous = idleMessage
            try empty.write(to: stateURL, options: .atomic)
            reloadState(force: true)
            collapseView()
            let selected = pillText()
            precondition(messages.contains(selected) && selected != previous)
            let size = panel.frame.size
            reloadState(force: true, redraw: true)
            isExpanded = true
            render()
            collapseView()
            precondition(pillText() == selected && panel.frame.size == size)
            try bytes.write(to: stateURL, options: .atomic)
            reloadState(force: true)
            precondition(!messages.contains(pillText()))
        }
        try empty.write(to: stateURL, options: .atomic)
        reloadState(force: true)
        let originalMessage = pillText()
        try Data("invalid".utf8).write(to: stateURL, options: .atomic)
        reloadState(force: true)
        precondition(pillText() == "等待同步")
        try empty.write(to: stateURL, options: .atomic)
        reloadState(force: true)
        precondition(pillText() == originalMessage)
        for text in messages {
            idleMessage = text
            render()
            precondition(pillText() == text && panel.frame.size == visualEffect.maskImage?.size)
        }
        try bytes.write(to: stateURL, options: .atomic)
        reloadState(force: true)
        print("PASS 五条空闲文案/连续清空不重复/重复刷新与折叠稳定/同步异常提示")

        // 用同一个控制器连续读取隔离快照，验证优先级、错误恢复和收起/展开的一致性。
        state.syncErrors = ["codex": "Codex 数据库繁忙，已保留上次状态",
                            "agy": "AGY 无法打开数据库，已保留上次状态"]
        precondition(syncIssue == "AGY 无法打开数据库 · Codex 数据库繁忙")
        state.syncErrors = ["codex": "Codex 有 3 个会话暂未同步，已保留上次状态"]
        precondition(syncIssue == "Codex 有 3 个会话暂未同步")
        state.syncErrors = ["codex": "unknown /private/path"]
        precondition(syncIssue == "Codex 同步异常")
        print("PASS 数据库分类提示/多来源告警/日志计数/异常原文不展示")
        let seed = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        let models = seed["tasks"] as! [String: [String: Any]]
        let sequence: [([String], Bool, NSColor)] = [
            ([], false, Theme.idle),
            (["running"], false, Theme.signalGreen),
            (["running", "reply"], false, Theme.signalBlue),
            (["running", "reply", "ready_review"], false, Theme.signalAmber),
            (["waiting_decision", "reply", "running"], false, Theme.signalAmber),
            (["waiting_decision", "blocked", "running"], false, Theme.signalRed),
            (["running"], false, Theme.signalGreen),
            (["running"], true, Theme.signalRed),
            (["running"], false, Theme.signalGreen),
            ([], false, Theme.idle)
        ]
        for expanded in [false, true] {
            isExpanded = expanded
            render()
            for (statuses, failed, color) in sequence {
                var tasks: [String: [String: Any]] = [:]
                for (index, status) in statuses.enumerated() {
                    var model = models[review.id]!
                    let key = "codex:test-\(index)"
                    model["id"] = key
                    model["conversationId"] = "test-\(index)"
                    model["status"] = status
                    model["unread"] = status == "reply"
                    tasks[key] = model
                }
                let changes: [String: Any] = ["version": 2, "updatedAt": 1, "tasks": tasks,
                                              "syncErrors": failed ? ["agy":"offline"] : [:]]
                try JSONSerialization.data(withJSONObject: changes).write(to: stateURL, options: .atomic)
                reloadState(force: true)
                let header = contentContainer.subviews.last as! DraggablePillView
                let mark = header.subviews.compactMap { $0 as? LogoView }.first!
                precondition(mark.accentColor == color && !stateReadFailed)
                if expanded {
                    let buttons = header.subviews.flatMap { $0.subviews }.compactMap { $0 as? HoverActionButton }
                    for button in buttons {
                        let group = BoardSection(rawValue: button.tag)!
                        let label = button.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == group.title }
                        let glyph = button.subviews.compactMap { $0 as? NSImageView }.first
                        precondition(label?.textColor == sections.color(for: group))
                        precondition(glyph?.contentTintColor == sections.color(for: group, signal: true))
                    }
                }
                if statuses.contains("running") {
                    precondition(sections.color(for: .running) == Theme.statusGreen)
                    precondition(sections.color(for: .running, signal: true) == Theme.signalGreen)
                }
            }
        }
        try bytes.write(to: stateURL, options: .atomic)
        reloadState(force: true)
        print("PASS 四芒星连续状态切换/分组优先级/执行绿/同步失败与恢复/展开收起一致")

        let result = try String(contentsOf: invoking, encoding: .utf8)
        precondition(!result.contains("取消的内容") && result.contains("保存的备忘"))
        print("PASS 窗口遮罩与四角透明度/跟随外观/草稿和滚动位置/直达按钮/摘要去重/清空备忘/分组/滚动/同步单飞/滚动入口/备忘取消与保存/冲突/无手动已读/忽略本轮/损坏状态保留")
    }
}

MainActor.assumeIsolated {
    NSApplication.shared.setActivationPolicy(.prohibited)
    let url = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let controller = BoardAppController(directory: url)
    Task {
        do {
            let root = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
            let snapshots = BoardAppController(directory: root.appendingPathComponent("preview"), snapshotMode: true)
            try snapshots.auditAlignment(output: root.appendingPathComponent("alignment"))
            try await controller.audit(directory: url)
            exit(0)
        } catch {
            fputs("\(error.localizedDescription)\n", stderr)
            exit(2)
        }
    }
    RunLoop.main.run()
}
