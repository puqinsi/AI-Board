// 在合成会话上测量图标和文字的可见像素，避免只检查按钮外框而漏掉图标变形。
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[1])
guard Set(NSScreen.screens.map { $0.backingScaleFactor }).isSuperset(of: [1, 2]) else {
    print("SKIP 同时连接 1× 和 2× 显示器后才能验收跨屏像素")
    exit(0)
}

for scene in ["preview", "review", "long", "memo", "memo-wrap"] {
    for suffix in ["-light", ""] {
        for scale in [1, 2] {
            func shot(_ pass: Int) throws -> Data {
                let name = "move-\(scale - 1 + pass * 2)-\(scale)x\(suffix).png"
                return try Data(contentsOf: root.appendingPathComponent(scene + "/" + name))
            }
            let data = try shot(0)
            let returned = try shot(1)
            precondition(data == returned, "往返后画面改变")
            let bitmap = NSBitmapImageRep(data: data)!
            precondition(bitmap.pixelsWide == 420 * scale)
            if scene == "long" { continue }

            // 范围单位为 pt，沿用 420 pt 面板。深浅色分别排除背景与控件底色。
            func bounds(_ xs: Range<Int>, _ y: Int) -> (w: Int, h: Int, center: Double) {
                var marks = [(Int, Int)]()
                for x in (xs.lowerBound * scale)..<(xs.upperBound * scale) {
                    for j in ((y - 9) * scale)..<((y + 9) * scale) {
                        let v = bitmap.colorAt(x: x, y: j)!.usingColorSpace(.sRGB)!.greenComponent
                        if suffix.isEmpty ? v > 0.42 : v < 0.80 { marks.append((x, j)) }
                    }
                }
                precondition(!marks.isEmpty, "缺少按钮图标或文字")
                let x = marks.map { $0.0 }, rows = marks.map { $0.1 }
                let top = rows.min()!, bottom = rows.max()!
                return (x.max()! - x.min()! + 1, bottom - top + 1, Double(top + bottom + 1) / Double(scale * 2))
            }
            func check(_ name: String, _ y: Int, _ icon: Range<Int>, _ title: Range<Int>? = nil) {
                let glyph = bounds(icon, y)
                // 第二张紧凑卡片前有半点分隔线，1× 将行起点取整。
                let midY = y == 432 && scale == 2 ? 431.5 : Double(y)
                let reference = title.map { bounds($0, y).center } ?? midY
                let delta = abs(glyph.center - reference)
                print(scene, suffix.isEmpty ? "深" : "浅", scale, y, name, glyph.w, glyph.h, "偏差", delta)
                precondition(delta <= 0.5 / Double(scale), "垂直中心偏差超过半个物理像素")
                if ["打开会话", "备忘", "忽略本轮"].contains(name) {
                    precondition(glyph.w == glyph.h && glyph.w >= 8 * scale, "图标变形或过小")
                } else if name == "切到 AGY" {
                    precondition(glyph.w == (scale == 1 ? 14 : 27) && glyph.h == (scale == 1 ? 12 : 22))
                }
            }
            if scene == "memo" || scene == "memo-wrap" {
                check("备忘首行", 140, 39..<55, 56..<99)
                continue
            }
            if scene == "review" {
                check("本轮已处理", 187, 324..<340, 340..<399)
                continue
            }
            for y in [187, 311] {
                check("备忘", y, 274..<290, 290..<317)
                check("忽略本轮", y, 336..<350, 350..<399)
            }
            check("打开会话", 187, 25..<42, 42..<92)
            check("切到 AGY", 311, 23..<41, 41..<93)
            check("打开会话", 391, 265..<282, 282..<331)
            check("切到 AGY", 432, 263..<281, 281..<333)
            for y in [391, 432] {
                check("备忘", y, 349..<367)
                check("忽略本轮", y, 381..<399)
            }
        }
    }
}
print("PASS 跨屏往返画面一致、两种外观的图标比例和图文中心")
