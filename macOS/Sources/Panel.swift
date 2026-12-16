import AppKit

struct PanelState {
    var snapshot = Snapshot()
    var expanded = Set<String>()
    var settings = false
    var started = false
    var searching = false
    var updated: Date?
    var notice: String?
    var notifications = false
    var blocked = false
    var threshold = 20
    var login = false
    var requiresApproval = false
    var passive = false
    var classic = false
    var hasClassic: Bool { snapshot.devices.contains(where:\.isClassic) }
}
enum Action {
    case close, quit, settings, scan, toggle(String), login, alerts, passive, classic, threshold(Int), permission, bluetooth
}
private class Flipped: NSView { override var isFlipped: Bool { true } }

private final class Tile: NSButton {
    var paint: (NSRect,Bool,Bool)->Void = {_,_,_ in }
    var perform: ()->Void = {}
    private var hot = false
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for old in trackingAreas { removeTrackingArea(old) }
        addTrackingArea(NSTrackingArea(rect:bounds,options:[.activeAlways,.mouseEnteredAndExited,.inVisibleRect],
                                       owner:self,userInfo:nil))
    }
    override func resetCursorRects() { if isEnabled { addCursorRect(bounds,cursor:.pointingHand) } }
    override func mouseEntered(with event:NSEvent) { hot = true; needsDisplay = true }
    override func mouseExited(with event:NSEvent) { hot = false; needsDisplay = true }
    override func draw(_ dirtyRect:NSRect) {
        paint(bounds,hot && isEnabled,isHighlighted && isEnabled)
        if let w = window, w.firstResponder === self && w.isKeyWindow {
            Ink.muted.setStroke()
            NSBezierPath.stroke(bounds.insetBy(dx:2,dy:2))
        }
    }
    @objc func pressed() { perform() }
}

private final class ChargeSlider: NSSlider {
    var change: ((Int)->Void)?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect:NSRect) {
        let w = bounds.width-16, x = 8+((doubleValue-1)*Double(w)/98).rounded()
        Pixel.rect(8,13,w,6,Ink.rail)
        Pixel.rect(8,13,x-8,6,Ink.text)
        Pixel.rect(x-7,6,14,20,Ink.text)
        Pixel.rect(x-3,10,6,12,Ink.paper)
        if window?.firstResponder === self { Ink.muted.setStroke(); NSBezierPath.stroke(bounds.insetBy(dx:1,dy:1)) }
    }
    override func mouseDown(with event:NSEvent) { track(event) }
    override func mouseDragged(with event:NSEvent) { track(event) }
    private func track(_ e:NSEvent) {
        let x = convert(e.locationInWindow,from:nil).x
        set(Int((1+98*(x-8)/(bounds.width-16)).rounded()))
    }
    override func keyDown(with event:NSEvent) {
        switch event.keyCode {
        case 123,125: set(integerValue-1)
        case 124,126: set(integerValue+1)
        default: super.keyDown(with:event)
        }
    }
    func set(_ v:Int) {
        integerValue = min(99,max(1,v))
        change?(integerValue)
        needsDisplay = true
    }
    @objc func changed() { set(integerValue) }
}

final class Surface: NSView {
    static let width:CGFloat = 458
    private let header:CGFloat = 58, bottom:CGFloat = 88
    private var state = PanelState()
    private var contentHeight:CGFloat = 0
    private var scroll: NSScrollView?
    private var scrollY:CGFloat = 0
    private var slider:ChargeSlider?
    var send:(Action)->Void = {_ in}
    override var isFlipped: Bool { true }
    private var w:CGFloat { Self.width }

    @discardableResult
    private func tile(_ parent:NSView,_ r:NSRect,_ title:String,_ action:Action,
                      _ paint:@escaping(NSRect,Bool,Bool)->Void) -> Tile {
        let t = Tile(frame:r)
        t.title = ""
        t.setButtonType(.momentaryChange)
        t.isBordered = false
        t.focusRingType = .none
        t.setAccessibilityLabel(title)
        t.target = t
        t.action = #selector(Tile.pressed)
        t.perform = { [weak self] in self?.send(action) }
        t.paint = paint
        parent.addSubview(t)
        return t
    }
    func needsClassicUpdate(_ value:Bool) -> Bool { state.hasClassic != value }
    func refreshTime(_ date:Date?) {
        state.updated = date
        if !state.settings { setNeedsDisplay(NSRect(x:10,y:bounds.height-34,width:w-20,height:26)) }
    }
    func changeThreshold(_ value:Int) {
        state.threshold = value
        slider?.integerValue = value
        slider?.needsDisplay = true
        needsDisplay = true
    }
    func render(_ input:PanelState,maxHeight:CGFloat=670,reveal:String?=nil) {
        if let scroll { scrollY = scroll.contentView.bounds.minY }
        if !state.settings && state.snapshot.devices.isEmpty { scrollY = 0 }
        let wasSettings = state.settings
        state = input
        scroll = nil
        slider = nil
        subviews.forEach { $0.removeFromSuperview() }
        var body: CGFloat = 0
        if input.settings {
            body = 307 + (input.hasClassic && !input.passive ? 86:0) + (input.blocked ? 36:0)
        } else if input.snapshot.devices.isEmpty {
            body = 163
        } else {
            body = 8 + input.snapshot.devices.reduce(CGFloat.zero) { $0 + rowHeight($1) }
        }
        let footer: CGFloat = input.settings ? (input.notice == nil ? 16:44) : bottom
        contentHeight = min(body,max(140,maxHeight-header-footer))
        setFrameSize(NSSize(width:w,height:header+contentHeight+footer))
        headerButtons()
        if input.settings { settingsButtons() }
        else {
            if !input.snapshot.devices.isEmpty { deviceList(body,reveal) }
            let area = NSRect(x:27,y:header+contentHeight+3,width:w-54,height:47)
            let busy = input.searching
            let button = tile(self,area,busy ? "Поиск устройств" : "Обнаружить",.scan) { b,hot,down in
                let color = busy ? Ink.muted : Ink.text
                Pixel.frame(b,hot ? Ink.text : Ink.border,down ? Ink.pressed : hot ? Ink.hover : Ink.paper,step:3)
                let title = busy ? "Идёт поиск…" : "Обнаружить"
                let left = b.midX - (Pixel.width(title,2.5)+40)/2
                Pixel.stamp(Pixel.refresh,left+11,b.midY,2,color)
                Pixel.type(title,left+40,b.midY,2.5,color)
            }
            button.isEnabled = !busy
            button.toolTip = "Проверить подключённые устройства Bluetooth и USB-приёмники"
            if input.started && !input.searching && (input.snapshot.message != nil || input.snapshot.devices.isEmpty) {
                let b = tile(self,NSRect(x:22,y:bounds.maxY-34,width:w-44,height:26),"Настройки Bluetooth",.bluetooth) { b,hot,_ in
                    Pixel.label((input.snapshot.message ?? "Нет устройств")+"  →",b,size:12,color:hot ? Ink.text : Ink.muted,align:.center)
                }
                b.toolTip = "Открыть настройки Bluetooth"
            }
        }
        if wasSettings != input.settings { window?.makeFirstResponder(nil) }
        needsDisplay = true
    }
    private func headerButtons() {
        func item(_ x:CGFloat,_ text:String,_ symbol:String,_ p:CGFloat,_ action:Action) {
            let b = tile(self,NSRect(x:x-18,y:11,width:36,height:36),text,action) { r,hot,down in
                if hot { Pixel.box(r.insetBy(dx:1,dy:1),down ? Ink.pressed : Ink.hover) }
                Pixel.stamp(symbol,r.midX,r.midY,p,hot ? Ink.text : Ink.border)
            }
            b.toolTip = text
        }
        if state.settings { item(39,"К устройствам",Pixel.back,2.5,.settings) }
        else { item(w-122,"Настройки",Pixel.gear,1.5,.settings) }
        item(w-78,"Скрыть панель","#########",2,.close)
        item(w-36,"Завершить «Заряд»",Pixel.close,2.5,.quit)
    }
    private func rowHeight(_ d:Device) -> CGFloat {
        var h:CGFloat = 78
        if state.expanded.contains(d.id) {
            h += 14 + CGFloat(d.details.count) * (d.showsEarbuds ? 36 : 23)
            if Pixel.width(d.name,2) > 213 { h += 23 }
        }
        return h
    }
    private func deviceList(_ height:CGFloat,_ reveal:String?) {
        let sc = NSScrollView(frame:NSRect(x:8,y:header,width:w-16,height:contentHeight))
        sc.drawsBackground = false
        sc.hasVerticalScroller = height > contentHeight
        sc.scrollerStyle = .overlay
        sc.autohidesScrollers = true
        sc.scrollerKnobStyle = .light
        sc.verticalScrollElasticity = .none
        let doc = Flipped(frame:NSRect(x:0,y:0,width:w-16,height:height))
        sc.documentView = doc
        scroll = sc
        addSubview(sc)
        var y:CGFloat = 4
        var selected:NSRect?
        for (i,d) in state.snapshot.devices.enumerated() {
            let open = state.expanded.contains(d.id), h = rowHeight(d)
            let r = NSRect(x:0,y:y,width:w-16,height:h)
            let last = i == state.snapshot.devices.count-1
            let extra = open ? d.details.map { $0.0 + " " + $0.1 }.joined(separator:", ") : ""
            let button = tile(doc,r,"\(d.name), \(d.summary). \(open ? "Свернуть" : "Подробнее") \(extra)",.toggle(d.id)) { b,hot,press in
                Self.row(d,b,open,hot,press,last)
            }
            button.toolTip = d.name + (d.showsEarbuds ? " · " + d.link.rawValue : "") + (open ? " — свернуть" : " — подробнее")
            if open && d.showsEarbuds {
                button.toolTip = d.name + " · " + d.link.rawValue + "\n"
                    + d.details.map { $0.0 + " · " + $0.1 }.joined(separator:"\n")
            }
            if reveal == d.id { selected = r }
            y += h
        }
        sc.contentView.scroll(to:NSPoint(x:0,y:max(0,min(scrollY,height-contentHeight))))
        if let r = selected { doc.scrollToVisible(r) }
        sc.reflectScrolledClipView(sc.contentView)
    }
    private static func row(_ d:Device,_ r:NSRect,_ open:Bool,_ hot:Bool,_ down:Bool,_ last:Bool) {
        let w = r.width
        if hot || down { Pixel.box(r.insetBy(dx:4,dy:2),down ? Ink.pressed : Ink.hover) }
        if !last { Pixel.rect(22,r.height-1,w-44,1,Ink.rule) }
        Pixel.icon(d.kind,49,39,2.5,Ink.text)
        let size:CGFloat = Pixel.width(d.name,2) <= 213 ? 2 : 1.5
        Pixel.type(d.name,96,28,size,Ink.text,maxWidth:213)
        if let l = d.primary {
            let track = NSRect(x:96,y:48,width:205,height:11)
            Pixel.box(track,Ink.rail,1)
            let amount = (track.width*CGFloat(l.value)/100).rounded()
            if amount >= 1 {
                NSGraphicsContext.saveGraphicsState()
                NSRect(x:track.minX,y:track.minY,width:amount,height:track.height).clip()
                Pixel.box(track,d.stale ? Ink.muted : Ink.text,1)
                NSGraphicsContext.restoreGraphicsState()
            }
            let right = w-38
            let textX = right-Pixel.width(d.summary,2)
            Pixel.battery(textX-26,39,2,l.value,d.stale ? Ink.muted : Ink.text)
            Pixel.type(d.summary,textX,39,2,d.stale ? Ink.muted : Ink.text)
        } else {
            Pixel.label(d.grade ?? "Нет данных о заряде",NSRect(x:96,y:41,width:216,height:23),size:13)
            Pixel.battery(w-92,39,2,nil,Ink.rail)
            Pixel.type("—",w-62,39,2,Ink.muted)
        }
        Pixel.stamp(open ? Pixel.down : Pixel.arrow,w-18,39,2,hot ? Ink.text : Ink.muted)
        if open {
            Pixel.box(NSRect(x:14,y:72,width:w-28,height:r.height-79),Ink.inset)
            var y:CGFloat = 79
            if d.showsEarbuds {
                if Pixel.width(d.name,2) > 213 {
                    Pixel.label(d.name,NSRect(x:30,y:y,width:w-60,height:23),size:13,color:Ink.text)
                    y += 23
                }
                for part in Device.earbudParts {
                    earbud(part,d.levels[part],y:y,width:w)
                    y += 36
                }
                return
            }
            var details = d.details
            if Pixel.width(d.name,2) > 213 { details.insert((d.name,""),at:0) }
            for (key,value) in details {
                Pixel.label(key,NSRect(x:30,y:y,width:value.isEmpty ? w-60:172,height:23),size:13,
                            color:value.isEmpty ? Ink.text : Ink.muted)
                if !value.isEmpty {
                    Pixel.label(value,NSRect(x:197,y:y,width:w-227,height:23),size:13,color:Ink.text,align:.right,weight:.medium)
                }
                y += 23
            }
        }
    }

    private static func earbud(_ part:Part,_ level:Level?,y:CGFloat,width w:CGFloat) {
        let cy = y + 18
        let image: String
        switch part {
        case .left:
            image = "..######.../.########../###...####./###...#####/###########/.######..##/..####...##/..###....../..###....../..###....../..###....../..###....../..###......"
        case .right:
            image = "...######../..########./.####...###/#####...###/###########/##..######./##...####../......###../......###../......###../......###../......###../......###.."
        case .box:
            image = "..###########../.#############./##...........##/###############/##...........##/##.....#.....##/##...........##/.##.........##./..###########.."
        case .main: return
        }
        let color = level == nil ? Ink.muted : Ink.text
        Pixel.stamp(image,46,cy,1.5,color)
        Pixel.label(part.rawValue,NSRect(x:68,y:y,width:145,height:36),size:14,color:color,weight:.medium)
        guard let level else {
            Pixel.label("Нет данных",NSRect(x:215,y:y,width:w-253,height:36),size:13,color:Ink.muted,align:.right)
            return
        }
        let fill = level.charging == true ? Ink.glow : Ink.border
        if level.charging == true {
            Pixel.stamp("....##./...##../..##.../.#####./...##../..##.../.##....",211,cy,2,fill)
        }
        let bar = NSRect(x:228,y:cy-3,width:w-338,height:6)
        Pixel.box(bar,Ink.rail,1)
        if level.value > 0 {
            NSGraphicsContext.saveGraphicsState()
            NSRect(x:bar.minX,y:bar.minY,width:max(1,(bar.width*CGFloat(level.value)/100).rounded()),height:bar.height).clip()
            Pixel.box(bar,fill,1)
            NSGraphicsContext.restoreGraphicsState()
        }
        let value = "\(level.value)%"
        Pixel.type(value,w-38-Pixel.width(value,1.5),cy,1.5,level.charging == true ? Ink.glow : Ink.text)
    }

    private func settingsButtons() {
        func toggle(_ y:CGFloat,_ label:String,_ checked:Bool,_ action:Action) {
            let b = tile(self,NSRect(x:20,y:y,width:w-40,height:42),label + (checked ? ", включено" : ", выключено"),action) { r,hot,down in
                if hot { Pixel.box(r,down ? Ink.pressed : Ink.hover) }
                Pixel.type(label,12,21,2,Ink.text,maxWidth:r.width-80)
                let x = r.maxX-55
                Pixel.frame(NSRect(x:x,y:10,width:42,height:22), checked ? Ink.glow : Ink.muted,Ink.paper,step:1)
                Pixel.rect(x+(checked ? 23:5),15,14,12,checked ? Ink.glow : Ink.muted)
            }
            b.setAccessibilityValue(checked ? "Включено" : "Выключено")
        }
        toggle(68,"Уведомления",state.notifications,.alerts)
        let adjust: CGFloat = state.blocked ? 36:0
        if state.blocked {
            _ = tile(self,NSRect(x:22,y:110,width:w-44,height:32),"Открыть системные настройки уведомлений",.permission) { r,hot,_ in
                Pixel.label("Разрешить уведомления в macOS  →",r,size:14,color:hot ? Ink.text : Ink.glow,align:.center)
            }
        }
        let control = ChargeSlider(frame:NSRect(x:65,y:144+adjust,width:w-130,height:32))
        control.minValue = 1
        control.maxValue = 99
        control.integerValue = state.threshold
        control.isContinuous = true
        control.setAccessibilityLabel("Порог уведомлений в процентах")
        control.change = { [weak self] in self?.send(.threshold($0)) }
        control.target = control
        control.action = #selector(ChargeSlider.changed)
        addSubview(control)
        slider = control
        for sign in [-1,1] {
            let b = tile(self,NSRect(x:sign == -1 ? 25:w-61,y:142+adjust,width:36,height:36),
                         sign == -1 ? "Уменьшить порог" : "Увеличить порог",.threshold(0)) { r,hot,_ in
                if hot { Pixel.box(r,Ink.hover) }
                Pixel.type(sign == -1 ? "−" : "+",18,18,2,Ink.text,centered:true)
            }
            b.perform = { [weak control] in if let c = control { c.set(c.integerValue + sign) } }
        }
        toggle(215+adjust,"Автозапуск",state.login,.login)
        toggle(288+adjust,"Только данные macOS",state.passive,.passive)
        if state.hasClassic && !state.passive { toggle(361+adjust,"Опрос G435",state.classic,.classic) }
    }
    override func draw(_ dirtyRect:NSRect) {
        NSGraphicsContext.current?.cgContext.setShouldAntialias(false)
        Pixel.frame(bounds,Ink.border,Ink.paper,step:4,stroke:2)
        Pixel.rect(2,header-2,w-4,2,Ink.border)
        if !state.settings { Pixel.battery(40,29,2.5,75,Ink.text) }
        Pixel.type(state.settings ? "Настройки" : "Мои устройства",77,29,2.5)
        NSGraphicsContext.current?.cgContext.setShouldAntialias(true)
        if state.settings {
            let dy:CGFloat = state.blocked ? 36 : 0
            Pixel.label("Предупреждать при заряде",NSRect(x:32,y:111+dy,width:295,height:24),size:14)
            Pixel.type("\(state.threshold)%",w-32-Pixel.width("\(state.threshold)%",2),123+dy,2)
            Pixel.label("Без повторов, пока заряд остаётся низким.",NSRect(x:32,y:177+dy,width:w-64,height:23),size:13)
            Pixel.rect(32,207+dy,w-64,1,Ink.rule)
            let loginText = state.requiresApproval ? "Нужно подтверждение в настройках macOS." : "Открывать «Заряд» при входе в систему."
            Pixel.label(loginText,NSRect(x:32,y:252+dy,width:w-64,height:23),size:13)
            Pixel.rect(32,281+dy,w-64,1,Ink.rule)
            Pixel.label("Без прямых запросов к Bluetooth LE и приёмникам.",NSRect(x:32,y:325+dy,width:w-64,height:22))
            if state.hasClassic && !state.passive {
                Pixel.rect(32,354+dy,w-64,1,Ink.rule)
                Pixel.label("Опрос возможен только в паузах. Если звук",NSRect(x:32,y:399+dy,width:w-64,height:20))
                Pixel.label("начнётся во время опроса, он может прерваться.",NSRect(x:32,y:418+dy,width:w-64,height:20))
            }
            if let message = state.notice {
                Pixel.label(message,NSRect(x:14,y:bounds.height-37,width:w-28,height:24),size:13,color:Ink.glow,align:.center)
            }
            return
        }
        if state.snapshot.devices.isEmpty {
            let y = header + contentHeight/2
            Pixel.icon(.keyboard,w/2-77,y-29,2.5,Ink.muted)
            Pixel.icon(.mouse,w/2,y-29,2.5,Ink.text)
            Pixel.icon(.headphones,w/2+74,y-29,2.5,Ink.muted)
            let head = state.searching ? "Ищем устройства…" : state.started ? "Устройства не найдены" : "Первый поиск"
            Pixel.type(head,w/2,y+17,2,Ink.text,centered:true)
            let info = state.searching ? "Проверяем Bluetooth и USB-приёмники" :
                state.started ? "Проверьте подключение и повторите поиск." : "Подключите устройство по Bluetooth или через USB-приёмник."
            Pixel.label(info,NSRect(x:12,y:y+32,width:w-24,height:25),size:13,align:.center)
        }
        if !state.started || state.searching || (!state.snapshot.devices.isEmpty && state.snapshot.message == nil) {
            let hint = state.searching ? "Проверяем подключения…" :
                state.updated.map { "Обновлено в " + timeLabel($0) + "   ·   Нажмите на устройство для подробностей" } ??
                "После поиска заряд обновляется автоматически"
            Pixel.label(hint,NSRect(x:12,y:bounds.height-34,width:w-24,height:26),size:12,align:.center)
        }
    }
}
