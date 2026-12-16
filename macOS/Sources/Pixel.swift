import AppKit

enum Ink {
    static func rgb(_ n:Int) -> NSColor {
        NSColor(srgbRed:CGFloat(n >> 16)/255,green:CGFloat((n >> 8) & 255)/255,blue:CGFloat(n & 255)/255,alpha:1)
    }
    static let paper = rgb(0x20232c), text = rgb(0xeeeef0), border = rgb(0xc9cad1)
    static let muted = rgb(0xafb4c3), rail = rgb(0x484c59), rule = rgb(0x3e424e)
    static let hover = rgb(0x2d313e), pressed = rgb(0x393e4b), inset = rgb(0x191c24)
    static let glow = rgb(0xc3ebdb)
}

// Original 5-column glyphs. Each hex pair encodes one row, top to bottom.
enum Pixel {
    static func rect(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ color:NSColor) {
        guard w > 0 && h > 0 else { return }
        color.setFill()
        NSGraphicsContext.current?.cgContext.fill(CGRect(x:x,y:y,width:w,height:h))
    }
    static func box(_ r:NSRect,_ c:NSColor,_ step:CGFloat = 2) {
        rect(r.minX,r.minY+3*step,r.width,r.height-6*step,c)
        for i in 0..<3 {
            let inset = CGFloat([4,2,1][i])*step
            let y = CGFloat(i)*step
            rect(r.minX+inset,r.minY+y,r.width-2*inset,step,c)
            rect(r.minX+inset,r.maxY-y-step,r.width-2*inset,step,c)
        }
    }
    static func frame(_ r:NSRect, _ c:NSColor, _ fill:NSColor, step:CGFloat=2, stroke:CGFloat=2) {
        box(r,c,step)
        box(r.insetBy(dx:stroke,dy:stroke),fill,step)
    }

    private static let glyphs: [Character:[Int]] = {
        var table = [Character:[Int]]()
        func add(_ chars:String,_ rows:String) {
            var a = [Int]()
            var s = rows[...]
            while s.count >= 2 { a.append(Int(s.prefix(2),radix:16)!); s = s.dropFirst(2) }
            for c in chars { table[c] = a }
        }
        add("0","0e11131519110e"); add("1","040c040404040e"); add("2","0e11010204081f")
        add("3","1e01010e01011e"); add("4","02060a121f0202"); add("5","1f10101e01011e")
        add("6","0618101e11110e"); add("7","1f010204080808"); add("8","0e11110e11110e")
        add("9","0e11110f01020c"); add("%","19190204081313"); add("≈","00000d12000d12")
        add("AА","0e11111f111111"); add("BВ","1e11111e11111e"); add("CС","0f10101010100f")
        add("D","1e11111111111e"); add("EЕ","1f10101e10101f"); add("F","1f10101e101010")
        add("G","0f10101711110e"); add("HН","1111111f111111"); add("I","0e04040404040e")
        add("J","0702020212120c"); add("KК","11121418141211"); add("L","1010101010101f")
        add("MМ","111b1515111111"); add("N","11191915131311"); add("OО","0e11111111110e")
        add("PР","1e11111e101010"); add("Q","0e11111115120d"); add("R","1e11111e141211")
        add("S","0f10100e01011e"); add("TТ","1f040404040404"); add("U","1111111111110e")
        add("V","11111111110a04"); add("W","1111111515150a"); add("XХ","11110a040a1111")
        add("Y","11110a04040404"); add("Z","1f01020408101f")
        add("Б","1f10101e11111e"); add("Г","1f101010101010"); add("Д","0e0a0a0a0a111f11")
        add("Ё","0a001f101e101f"); add("Ж","1515150e151515"); add("З","0e11010601110e")
        add("И","11111315191111"); add("Й","0a041113151911"); add("Л","07190909111111")
        add("П","1f111111111111"); add("У","1111110f01020c"); add("Ф","040e1515150e04")
        add("Ц","1212121212121f01"); add("Ч","1111110f010101"); add("Ш","1515151515151f")
        add("Щ","1515151515151f01"); add("Ъ","1818181e19191e"); add("Ы","1111111d15151d")
        add("Ь","1010101e11111e"); add("Э","1e01010f01011e"); add("Ю","1215151d151512")
        add("Я","0f11110f050911")
        add("aа","00000e010f110f"); add("b","10101e1111111e"); add("cс","00000f1010100f")
        add("d","01010f1111110f"); add("eе","00000e111f100e"); add("f","0609081c080808")
        add("g","00000f11110f010e"); add("h","10101e11111111"); add("i","04000c0404040e")
        add("j","020006020202120c"); add("k","101011121c1211"); add("l","0c04040404040e")
        add("m","00001a15151515"); add("n","00001e11111111"); add("oо","00000e1111110e")
        add("pр","00001e1111111e10"); add("q","00000f1111110f01"); add("r","00001619101010")
        add("s","00000f100e011e"); add("t","08081e08080906"); add("u","0000111111110f")
        add("v","00001111110a04"); add("w","0000111115150a"); add("xх","0000110a040a11")
        add("yу","00001111110f010e"); add("z","00001f0204081f")
        add("б","030c101e11110e"); add("в","00001e111e111e"); add("г","00001f10101010")
        add("д","00000e0a0a121f11"); add("ё","0a000e111f100e"); add("ж","000015150e1515")
        add("з","00001e010e011e"); add("и","00001113151911"); add("й","0a041113151911")
        add("к","000011121c1211"); add("л","00000709091111"); add("м","0000111b151111")
        add("н","000011111f1111"); add("п","00001f11111111"); add("т","00001f04040404")
        add("ф","04040e1515150e04"); add("ц","0000121212121f01"); add("ч","000011110f0101")
        add("ш","0000151515151f"); add("щ","0000151515151f01"); add("ъ","000018081e111e")
        add("ы","000011111d151d"); add("ь","000010101e111e"); add("э","00001e010f011e")
        add("ю","000012151d1512"); add("я","00000f110f0911")
        add(" ","00"); add("-−–—","0000001f000000"); add(".","00000000000004")
        add(",","0000000000040408"); add(":","00000400000400"); add("+","0004041f040400")
        add("·","00000004000000"); add("#","0a0a1f0a1f0a0a"); add("/","01010204081010")
        add("(","02040808080402"); add(")","08040202020408"); add("'’","04040000000000")
        add("!","04040404040004"); add("?","0e110102040004"); add("…","00000000000015")
        add("_","0000000000001f"); add("&","0c12140815120d")
        return table
    }()
    static func width(_ s:String,_ scale:CGFloat) -> CGFloat {
        CGFloat(max(0,s.reduce(0) { $0 + ($1 == " " ? 4 : 6) } - 1))*scale
    }
    static func type(_ text:String,_ x:CGFloat,_ center:CGFloat,_ scale:CGFloat,
                     _ color:NSColor = Ink.text, maxWidth:CGFloat = 1000, centered:Bool=false) {
        if !text.allSatisfy({ glyphs[$0] != nil }) {
            label(text,NSRect(x:centered ? x-maxWidth/2 : x,y:center-13,width:maxWidth,height:26),
                  size:scale*8,color:color,align:centered ? .center : .left,weight:.medium)
            return
        }
        var s = String(text.prefix(160))
        if width(s,scale) > maxWidth {
            while !s.isEmpty && width(s+"…",scale) > maxWidth { s.removeLast() }
            s += "…"
        }
        var pen = (centered ? x-width(s,scale)/2 : x).rounded()
        let top = (center-3.5*scale).rounded()
        var pixels = [CGRect]()
        pixels.reserveCapacity(s.count * 18)
        for c in s {
            if let rows = glyphs[c] {
                for (y,mask) in rows.enumerated() {
                    for col in 0..<5 where mask & (16 >> col) != 0 {
                        pixels.append(CGRect(x:pen+CGFloat(col)*scale,y:top+CGFloat(y)*scale,width:scale,height:scale))
                    }
                }
            }
            pen += (c == " " ? 4:6)*scale
        }
        color.setFill()
        NSGraphicsContext.current?.cgContext.fill(pixels)
    }
    static func label(_ text:String,_ r:NSRect,size:CGFloat=13,color:NSColor=Ink.muted,
                      align:NSTextAlignment = .left,weight:NSFont.Weight = .regular) {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        p.alignment = align
        let f = NSFont.systemFont(ofSize:size,weight:weight)
        let attr: [NSAttributedString.Key:Any] = [.font:f,.foregroundColor:color,.paragraphStyle:p]
        let h = (text as NSString).size(withAttributes:attr).height.rounded(.up)
        (text as NSString).draw(in:NSRect(x:r.minX,y:(r.midY-h/2).rounded(),width:r.width,height:h+1),withAttributes:attr)
    }
    static func stamp(_ bitmap:String,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat,_ color:NSColor) {
        let grid = bitmap.split(separator:"/")
        let ox = (x-CGFloat(grid.map(\.count).max() ?? 0)*size/2).rounded()
        let oy = (y-CGFloat(grid.count)*size/2).rounded()
        var pixels = [CGRect]()
        for (i,row) in grid.enumerated() {
            for (j,p) in row.enumerated() where p == "#" {
                pixels.append(CGRect(x:ox+CGFloat(j)*size,y:oy+CGFloat(i)*size,width:size,height:size))
            }
        }
        color.setFill()
        NSGraphicsContext.current?.cgContext.fill(pixels)
    }
    static let gear = "....###..../.##.###.##./.#########./..##...##../###.....###/###.....###/###.....###/..##...##../.#########./.##.###.##./....###...."
    static let refresh = "...#####..#/.##.....#.#/.#.......##/#......####/#........../.........../..........#/####......#/##.......#./#.#.....##./#..#####..."
    static let close = "#.....#/.#...#./..#.#../...#.../..#.#../.#...#./#.....#"
    static let back = "....#..../...#...../..#....../.#......./#########/.#......./..#....../...#...../....#...."
    static let arrow = "#..../.#.../..#../.#.../#...."
    static let down = "#...#/.#.#./..#.."
    static let check = "......#/.....#./#...#../.#.#.../..#...."
    static func battery(_ x:CGFloat,_ y:CGFloat,_ p:CGFloat,_ value:Int?,_ c:NSColor) {
        let l = x-7*p, t = y-4*p
        rect(l+p,t,11*p,p,c); rect(l+p,t+7*p,11*p,p,c)
        rect(l,t+p,p,6*p,c); rect(l+12*p,t+p,p,6*p,c)
        rect(l+13*p,t+2*p,p,4*p,c)
        if let n = value, n > 0 {
            rect(l+2*p,t+2*p,max(1,(9*p*CGFloat(n)/100).rounded()),4*p,c)
        }
    }
    static func icon(_ k:Kind,_ x:CGFloat,_ y:CGFloat,_ p:CGFloat,_ c:NSColor) {
        let b: String
        switch k {
        case .mouse:
            b = "...#####.../..#.....#../.#...#...#./#....#....#/#....#....#/#....#....#/#.........#/#.........#/#.........#/#.........#/#.........#/#.........#/.#.......#./..#.....#../...#####..."
        case .keyboard:
            b = ".###################./#...................#/#.#.#.#.#.#.#.#.#.#.#/#...................#/#.#.#.#.#.#.#.#.#.#.#/#...................#/#.#.#.#########.#.#.#/#...................#/.###################."
        case .headphones:
            b = "....#######..../...##.....##.../..##.......##../.#...........#./.#...........#./#.............#/#.............#/#.##.......##.#/####.......####/####.......####/####.......####/####.......####/.###.......###./..##.......##.."
        case .trackpad:
            b = ".###############./#...............#/#...............#/#...............#/#...............#/#...............#/#...............#/#...............#/#...............#/#...............#/.###############."
        case .controller:
            b = "...#############.../..#.............#../.#...............#./.#...#........#..#./#...###.....#....#/#....#............#/#......#####......#/#.....#.....#.....#/#....#.......#....#/.####.........####."
        case .speaker:
            b = ".#########./#.........#/#....#....#/#.........#/#..#####..#/#.#.....#.#/#.#..#..#.#/#.#.....#.#/#..#####..#/#.........#/.#########."
        case .phone:
            b = ".#######./#..###..#/#.......#/#.......#/#.......#/#.......#/#.......#/#.......#/#.......#/#.......#/#.......#/#.......#/#..###..#/.#######."
        case .receiver:
            b = "..#######../..#.....#../..#.#.#.#../..#.....#../###########/#.........#/#...###...#/#..#...#..#/#....#....#/#.........#/.#########."
        case .other:
            b = ".....#...../.....##..../.....#.#.../..#..#..#../...#.#.#.../....###..../.....#...../....###..../...#.#.#.../..#..#..#../.....#.#.../.....##..../.....#....."
        }
        stamp(b,x,y,p,c)
    }
}
