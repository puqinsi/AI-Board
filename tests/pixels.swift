import AppKit
let root=URL(fileURLWithPath:CommandLine.arguments[1])
var count=0
for scene in ["preview","single","empty","overflow","long"] {
    for mode in ["expanded","collapsed","expanded-light","collapsed-light"] {
        let url=root.appendingPathComponent(scene+"/"+mode+".png")
        let image=NSBitmapImageRep(data:try! Data(contentsOf:url))!
        let w=image.pixelsWide,h=image.pixelsHigh
        func a(_ x:Int, _ y:Int)->CGFloat {image.colorAt(x:x,y:y)!.alphaComponent}
        let inset=mode.hasPrefix("expanded") ? 19 : 20
        for x in [0,w-1] {
            for y in [0,h-1] {
                precondition(a(x,y)==0)
                precondition(a(x==0 ? 3 : w-4, y==0 ? 3 : h-4) == 0)
                precondition(a(x==0 ? inset : w-1-inset,y==0 ? inset : h-1-inset)>0.8)
            }
        }
        precondition(a(w/2,h/2)>0.8 && a(3,h/2)>0.8 && a(w/2,3)>0.8)
        count+=1
    }
}
print("PASS",count,"张窗口快照的四角透明度、内侧、中心与边缘")
