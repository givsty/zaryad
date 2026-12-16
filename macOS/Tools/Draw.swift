import AppKit

func bitmap(_ width:Int, _ height:Int,_ factor:CGFloat=1, _ filename:String, draw:()->Void) {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(CGFloat(width)*factor),pixelsHigh:Int(CGFloat(height)*factor),
      bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    bitmap.size = NSSize(width:width,height:height)
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep:bitmap)!
    NSGraphicsContext.current = context
    context.cgContext.translateBy(x:0,y:CGFloat(height))
    context.cgContext.scaleBy(x:1,y:-1)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:filename))
}
@main struct Draw {
    static func main() {
        if CommandLine.arguments.contains("icons") {
            for size in [16,32,128,256,512] {
                for resolution in [1,2] {
                    let path = ".build/Zaryad.iconset/icon_\(size)x\(size)\(resolution == 2 ? "@2x" : "").png"
                    bitmap(128,128,CGFloat(size*resolution)/128,path) {
                        Pixel.frame(NSRect(x:10,y:10,width:108,height:108),Ink.border,Ink.paper,step:6,stroke:3)
                        Pixel.battery(64,68,5,64,Ink.text)
                        Pixel.stamp("...#####.../.##.....##./#..#####..#/.##.....##./....###....",64,34,2,Ink.glow)
                    }
                }
            }
            return
        }
        let _ = NSApplication.shared
        let surface = Surface(frame:.zero)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:458,height:500),styleMask:.borderless,backing:.buffered,defer:false)
        window.contentView = surface
        var state = PanelState()
        func save(_ tag:String) {
            surface.render(state)
            let size = surface.frame.size
            window.setContentSize(size)
            surface.layoutSubtreeIfNeeded()
            guard let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(size.width)*2,pixelsHigh:Int(size.height)*2,
                bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0) else { return }
            rep.size = size
            surface.cacheDisplay(in:surface.bounds,to:rep)
            try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".build/"+tag+".png"))
        }
        save("first")
        state.started = true
        state.snapshot.state = .on
        state.updated = Calendar.current.date(bySettingHour:14,minute:37,second:0,of:Date())
        state.snapshot.devices = [
            Device(id:"k",name:"Клавиатура",kind:.keyboard,levels:[.main:Level(value:92)]),
            Device(id:"m",name:"Мышь",kind:.mouse,link:.usb,levels:[.main:Level(value:28)]),
            Device(id:"g",name:"Наушники",kind:.headphones,link:.usb,levels:[.main:Level(value:12)])]
        save("sample")
        state.snapshot.devices[0] = Device(id:"pods",name:"AirPods Pro",kind:.headphones,
            levels:[.left:Level(value:97,charging:true),.right:Level(value:80),.box:Level(value:31)])
        state.expanded = ["pods"]
        save("pods")
        state.snapshot.devices[0].levels[.box] = nil
        save("partial")
        state.snapshot.devices[0] = Device(id:"mouse",name:"ARDOR GAMING Edge Air Ultra",kind:.mouse,link:.usb,levels:[.main:Level(value:92)])
        state.snapshot.devices[0].kind = .mouse
        state.snapshot.devices[0].link = .usb
        state.snapshot.devices[1] = Device(id:"a",name:"AirPods Pro",kind:.headphones,levels:[.left:Level(value:100,charging:true),.right:Level(value:59),.box:Level(value:37)])
        state.snapshot.devices[2].name = "Logitech G435"
        state.snapshot.devices[2].approximate = true
        state.expanded = ["a"]
        save("open")
        state.settings = true
        state.notifications = true
        save("settings")
        state.snapshot.devices[2].isClassic = true
        state.blocked = true
        state.notifications = false
        save("blocked")
        state.settings = false
        state.snapshot.devices[0].levels = [:]
        state.snapshot.devices += (0..<10).map { Device(id:String($0),name:"Устройство \($0)",kind:.other) }
        save("list")
    }
}
