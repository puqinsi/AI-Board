// 在隔离窗口中复用实际布局。测量可见边界，避免控件外框居中而图文错位。
// 下列取样范围使用 420 pt 面板及 preview.py 的固定样本，单位为 pt。
extension BoardAppController {
    func auditAlignment(output: URL) throws {
        precondition(snapshotMode)
        let fixture = BoardSections(try bridge.load())
        var attention = fixture[.attention][0]
        attention.unread = true
        let reply = fixture[.replies][0], running = fixture[.running]
        let all = [attention, reply] + running
        var review = attention
        review.status = "ready_review"
        hasSnapshot = true
        setupPanel()
        var failures = [String]()
        var checks = 0

        for scale in [1, 2] {
            guard let screen = NSScreen.screens.first(where: { $0.backingScaleFactor == CGFloat(scale) }) else {
                print("SKIP 当前没有 \(scale)× 屏幕")
                continue
            }
            for (appearance, tone) in [(NSAppearance.Name.aqua, "浅"), (.darkAqua, "深")] {
                panel.appearance = NSAppearance(named: appearance)
                let tag = "\(scale)x-\(tone)"
                var bitmap: NSBitmapImageRep!
                func show(_ name: String, _ tasks: [TaskItem], expanded: Bool = true,
                          warning: Bool = false, saving: Bool = false) throws {
                    state.tasks = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
                    state.syncErrors = warning ? ["agy": "暂时无法同步"] : nil
                    actionFailure = warning && expanded ? "未能保存操作，请重试。" : nil
                    pendingActionIds = saving ? Set(state.tasks.keys) : []
                    sections = BoardSections(state)
                    isExpanded = expanded
                    render()
                    let area = screen.visibleFrame
                    panel.setFrameOrigin(NSPoint(x: floor(area.midX - panel.frame.width / 2),
                                                 y: floor(area.midY - panel.frame.height / 2)))
                    precondition(panel.screen == screen && panel.backingScaleFactor == CGFloat(scale))
                    let url = output.appendingPathComponent("\(name)-\(tag).png")
                    try writeSnapshot(to: url)
                    bitmap = NSBitmapImageRep(data: try Data(contentsOf: url))!
                }

                func rgb(_ x: Int, _ y: Int) -> SIMD3<Double> {
                    let c = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                    return SIMD3(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
                }
                // 按区域峰值的 30% 过滤抗锯齿，兼容多种状态色和禁用态。返回物理像素坐标。
                func center(_ xs: Range<Int>, _ y: Int, _ margin: Int) -> Double {
                    let top = (y - margin) * scale
                    let bg = rgb((xs.lowerBound + xs.upperBound) * scale / 2, top)
                    let contrast = (top..<(y + margin) * scale).map { row -> Double in
                        var peak = 0.0
                        for x in (xs.lowerBound * scale)..<(xs.upperBound * scale) {
                            let d = rgb(x, row) - bg
                            peak = max(peak, abs(d.x), abs(d.y), abs(d.z))
                        }
                        return peak
                    }
                    let peak = contrast.max()!
                    guard peak > 0.04 else { return .nan }
                    let rows = contrast.indices.filter { contrast[$0] > peak * 0.30 }
                    return Double(top) + Double(rows.first! + rows.last! + 1) / 2
                }
                func check(_ name: String, _ y: Int, _ icon: Range<Int>, _ text: Range<Int>? = nil,
                           midY: Double? = nil, margin: Int = 9) {
                    let reference = text.map { center($0, y, margin) } ?? (midY ?? Double(y)) * Double(scale)
                    let delta = center(icon, y, margin) - reference
                    checks += 1
                    print("ALIGN", tag, name, delta)
                    if !delta.isFinite || abs(delta) > 0.5 {
                        failures.append("\(tag) \(name) 偏差 \(delta) px")
                    }
                }
                func statistics(_ name: String) {
                    check(name + "铃铛", 67, 38..<55, 55..<104)
                    check(name + "气泡", 67, 166..<184, 184..<234)
                    check(name + "闪电", 67, 304..<319, 319..<358)
                    check(name + "待处理数", 67, 108..<120, 55..<104)
                    check(name + "回复数", 67, 237..<250, 184..<234)
                    check(name + "执行数", 67, 361..<375, 319..<358)
                }

                try show("empty", [])
                statistics("空闲")
                try show("expanded", all)
                statistics("统计")
                check("标题", 25, 16..<36, 40..<95, margin: 11)
                check("刷新", 25, 348..<367, midY: 24.5)
                check("收起", 25, 381..<400, midY: 24.5)
                check("Codex来源", 114, 17..<35, 37..<77)
                check("AGY来源", 237, 17..<35, 37..<66)
                check("分隔点", 114, 79..<86, 37..<77)
                check("未读点", 114, 349..<364, midY: 113.5)
                check("执行分组", 360, 18..<32, 33..<72)
                check("Codex标题", 391, 17..<35, 38..<182)
                check("AGY标题", 432, 17..<35, 38..<182)
                check("打开会话", 187, 25..<42, 42..<92)
                check("切到AGY", 311, 23..<41, 41..<93)
                check("紧凑打开", 391, 265..<282, 282..<331)
                check("紧凑切到", 432, 263..<281, 281..<333)
                for y in [187, 311] {
                    check("备忘\(y)", y, 274..<290, 290..<317)
                    check("忽略\(y)", y, 336..<350, 350..<399)
                }
                for y in [391, 432] {
                    let midY = y == 432 && scale == 2 ? 431.5 : Double(y)
                    check("铅笔\(y)", y, 349..<367, midY: midY)
                    check("叉号\(y)", y, 381..<399, midY: midY)
                }
                var note = running[0]
                for (name, text) in [("单行备忘", "摘星星"), ("换行备忘", "摘星星，用三颗星星织一条围巾，给月兔系上蝴蝶结，再请云朵裁缝缝两只装月光的口袋。")] {
                    note.pinNote = text
                    try show(name, [note])
                    check(name, 140, 39..<55, 56..<99)
                }
                try show("review", [review])
                check("验收备忘", 187, 264..<279, 279..<304)
                check("本轮已处理", 187, 324..<340, 340..<399)
                try show("saving", all, saving: true)
                check("沙漏", 187, 276..<290, 290..<317)
                check("禁用忽略", 187, 336..<350, 350..<399)
                check("紧凑沙漏", 391, 349..<367)
                try show("errors", [attention], warning: true)
                check("同步异常", 113, 25..<41, 44..<121)
                check("操作失败", 156, 25..<41, 44..<169)
                try show("collapsed", all, expanded: false)
                check("星标", 20, 13..<34, margin: 11)
                check("收起铃铛", 20, 42..<58, 60..<74)
                check("收起气泡", 20, 92..<108, 109..<122)
                check("收起闪电", 20, 144..<158, 159..<174)
                check("展开箭头", 20, 181..<196)
                for item in [attention, reply, running[0]] {
                    try show(item.status, [item], expanded: false)
                    check(item.status + "文字", 20, 42..<58, 74..<112)
                    check(item.status + "数字", 20, 42..<58, 60..<74)
                }
                try show("warning", [attention], expanded: false, warning: true)
                check("收起警告", 20, 130..<146)
                // 横穿圆圈中心应依次经过左边缘、留白、感叹号、留白、右边缘。
                let bg = rgb(131 * scale, 20 * scale)
                let marks = (131 * scale..<146 * scale).map { x in
                    let d = rgb(x, 20 * scale) - bg
                    return max(abs(d.x), abs(d.y), abs(d.z)) > 0.20
                }
                let strokes = marks.split(separator: false).count
                if strokes != 3 { failures.append("\(tag) 警告符号缺失或被填实") }
                for (i, message) in Self.idleMessages.enumerated() {
                    idleMessage = message
                    try show("idle-\(i)", [], expanded: false)
                    check(message, 20, 13..<34, 43..<(bitmap.pixelsWide / scale - 32), margin: 11)
                }
                try show("waiting", [], expanded: false, warning: true)
                check("等待同步", 20, 13..<34, 43..<97, margin: 11)
            }
        }
        if checks == 0 || !failures.isEmpty {
            throw NSError(domain: "AIBoardAlignment", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "对齐检查失败 \(failures.joined(separator: "，"))"])
        }
        print("PASS", checks, "项垂直对齐检查及收起警告符号可见性")
    }
}
