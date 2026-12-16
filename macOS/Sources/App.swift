import AppKit
import ServiceManagement
import UserNotifications

private final class TrayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var hide: ()->Void = {}
    override func cancelOperation(_ sender: Any?) { hide() }
}

@main final class App: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    private var item: NSStatusItem!
    private let surface = Surface(frame:.zero)
    private let panel = TrayPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],
                                  backing:.buffered,defer:false)
    private var state = PanelState()
    #if TRAY_TEST
    private let defaults = UserDefaults(suiteName:"local.zaryad.uitest")!
    #else
    private let defaults = UserDefaults.standard
    #endif
    private var warnings = WarningGate()
    private var scanTimer:Timer?
    private var thresholdTimer: Timer?
    private let sensor = DispatchQueue(label:"local.zaryad.reader",qos:.utility)
    private let ble = BLEReader()
    private var gate = ScanGate()
    private var busy:Bool { gate.busy }
    private var policyChanged = false
    private var classicScan = false
    private var ending = false
    private var outside: Any?
    private var keyEvents: Any?
    private var center: UNUserNotificationCenter { .current() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults:["threshold":20])
        state.threshold = max(1,min(99,defaults.integer(forKey:"threshold")))
        state.notifications = defaults.bool(forKey:"alerts")
        state.started = defaults.bool(forKey:"started")
        state.passive = defaults.bool(forKey:"passive")
        state.classic = defaults.bool(forKey:"classic")
        warnings.warned = Set(defaults.stringArray(forKey:"warned") ?? [])
        center.delegate = self
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = item.button {
            btn.target = self
            btn.action = #selector(click)
            btn.sendAction(on:[.leftMouseUp,.rightMouseUp])
            btn.setAccessibilityLabel("Заряд беспроводных устройств")
        }
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.transient,.moveToActiveSpace,.fullScreenAuxiliary]
        panel.animationBehavior = .none
        panel.contentView = surface
        panel.hide = { [weak self] in self?.hide() }
        surface.send = { [weak self] action in self?.act(action) }
        keyEvents = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            if event.keyCode == 53 { self.hide(); return nil }
            if event.modifierFlags.contains(.command) {
                switch event.charactersIgnoringModifiers {
                case "q","й": self.act(.quit); return nil
                case "r","к": self.act(.scan); return nil
                case ",","б": self.act(.settings); return nil
                case "w","ц": self.hide(); return nil
                default: break
                }
            }
            return event
        }
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(wake),
                                      name:NSWorkspace.didWakeNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(hide),
                                      name:NSWorkspace.activeSpaceDidChangeNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(hide),
                                      name:NSApplication.didChangeScreenParametersNotification,object:nil)
        scanTimer = Timer.scheduledTimer(withTimeInterval:60,repeats:true) { [weak self] _ in
            if self?.state.started == true { self?.scan(manual:false) }
        }
        scanTimer?.tolerance = 6
        updateItem()
        #if TRAY_TEST
        runUITest()
        #endif
        if state.started { refreshPermission(); scan(manual:false) }
        else { DispatchQueue.main.asyncAfter(deadline:.now()+0.22) { [weak self] in self?.show() } }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        show()
        return true
    }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        if busy && classicScan { ending = true; hide(); return .terminateLater }
        return .terminateNow
    }
    @objc private func wake() {
        if state.started { DispatchQueue.main.asyncAfter(deadline:.now()+3) { [weak self] in self?.scan(manual:false) } }
    }
    @objc private func click() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            hide()
            let menu = NSMenu()
            let entries:[(String,Selector)] = [("Мои устройства",#selector(openList)),("Обнаружить",#selector(find)),
                ("Настройки…",#selector(preferences)),("Настройки Bluetooth…",#selector(bluetooth)),
                ("Завершить «Заряд»",#selector(quit))]
            for (i,pair) in entries.enumerated() {
                if i == 4 { menu.addItem(.separator()) }
                let line = menu.addItem(withTitle:pair.0,action:pair.1,keyEquivalent:"")
                line.target = self
            }
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
        } else if panel.isVisible { hide() } else { show() }
    }
    @objc private func openList() { state.settings = false; show() }
    @objc private func find() { openList(); act(.scan) }
    @objc private func preferences() { state.settings = true; show() }
    @objc private func bluetooth() {
        let destination = state.snapshot.denied ? "com.apple.preference.security?Privacy_Bluetooth" : "com.apple.BluetoothSettings"
        openSettings(destination)
    }
    @objc private func quit() { NSApp.terminate(nil) }

    private func openSettings(_ destination:String) {
        hide()
        if let url = URL(string:"x-apple.systempreferences:"+destination) { NSWorkspace.shared.open(url) }
    }
    private func updateItem() {
        let lowest = state.snapshot.devices.filter { !$0.stale }.compactMap { $0.primary?.value }.min()
        let icon = NSImage(size:NSSize(width:23,height:18),flipped:true) { _ in
            Pixel.battery(11.5,11,1.5,lowest,.black)
            Pixel.stamp("..#####../.#.....#./#..###..#",11.5,2,1,.black)
            return true
        }
        icon.isTemplate = true
        item.button?.image = icon
        let summary = state.snapshot.devices.map { $0.name+"  "+$0.summary+($0.stale ? " (последний замер)" : "") }.joined(separator:"\n")
        item.button?.toolTip = summary.isEmpty ? "Заряд · Мои устройства" : summary
    }
    private func show() {
        refreshLogin()
        if state.settings || state.notifications { refreshPermission() }
        layout()
        panel.makeKeyAndOrderFront(nil)
        if outside == nil {
            outside = NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.otherMouseDown]) { [weak self] _ in self?.hide() }
        }
        if state.started, let t = state.updated, Date().timeIntervalSince(t)>15 { scan(manual:false) }
    }
    @objc private func hide() {
        panel.orderOut(nil)
        if let outside { NSEvent.removeMonitor(outside); self.outside = nil }
        state.notice = nil
        state.settings = false
    }
    private func layout(reveal:String?=nil) {
        let btn = item.button
        let area = (btn?.window?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x:0,y:0,width:1100,height:720)
        let anchor = btn.flatMap { $0.window?.convertToScreen($0.convert($0.bounds,to:nil)) }
        let top = min(area.maxY,anchor?.minY ?? area.maxY)-5
        surface.render(state,maxHeight:min(680,top-area.minY-10),reveal:reveal)
        let size = surface.frame.size
        let x = min(area.maxX-size.width-6,max(area.minX+6,(anchor?.midX ?? area.maxX)-size.width/2))
        panel.setFrame(NSRect(x:x.rounded(),y:top-size.height,width:size.width,height:size.height),display:true)
        panel.invalidateShadow()
    }
    private func redraw() { if panel.isVisible { layout() } }
    private func scan(manual:Bool) {
        guard gate.begin(manual:manual,now:ProcessInfo.processInfo.systemUptime) else {
            if manual && busy { state.searching = true; redraw() }
            return
        }
        if manual {
            state.started = true
            defaults.set(true,forKey:"started")
            state.searching = true
            redraw()
        }
        let classic = state.classic, passive = state.passive
        classicScan = classic && !passive
        let begin = Date()
        sensor.async {
            let snapshot = autoreleasepool { MacReports.collect(manual:manual,classic:classic,passive:passive) }
            DispatchQueue.main.async {
                if passive || self.policyChanged || self.ending { self.finish(snapshot); return }
                self.ble.supplement(snapshot,manual:manual) { value in
                    let delay = manual ? max(0,0.35+begin.timeIntervalSinceNow) : 0
                    DispatchQueue.main.asyncAfter(deadline:.now()+delay) { self.finish(value) }
                }
            }
        }
    }
    private func finish(_ snapshot:Snapshot) {
        gate.end()
        if ending { NSApp.reply(toApplicationShouldTerminate:true); return }
        if policyChanged { policyChanged = false; gate = ScanGate(); scan(manual:false); return }
        let changed = state.snapshot != snapshot
        let wasSearching = state.searching
        state.snapshot = snapshot
        state.expanded.formIntersection(snapshot.devices.map(\.id))
        state.updated = Date()
        state.searching = false
        if changed { updateItem() }
        if wasSearching || (changed && !state.settings) || (state.settings && surface.needsClassicUpdate(state.hasClassic)) {
            redraw()
        } else if panel.isVisible { surface.refreshTime(state.updated) }
        evaluate()
    }
    private func act(_ action: Action) {
        state.notice = nil
        switch action {
        case .close: hide()
        case .quit: quit()
        case .settings:
            state.settings.toggle()
            if state.settings { refreshLogin(); refreshPermission() }
            redraw()
        case .scan: scan(manual:true)
        case .toggle(let id):
            if !state.expanded.insert(id).inserted { state.expanded.remove(id) }
            layout(reveal:id)
        case .login:
            let service = SMAppService.mainApp
            do {
                switch service.status {
                case .enabled: try service.unregister()
                case .requiresApproval: break
                default: try service.register()
                }
                refreshLogin()
                if state.requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            } catch { state.notice = "Добавьте «Заряд» вручную в «Объекты входа»." }
            redraw()
        case .alerts: toggleNotifications()
        case .threshold(let n):
            state.threshold = min(99,max(1,n))
            defaults.set(state.threshold,forKey:"threshold")
            surface.changeThreshold(state.threshold)
            thresholdTimer?.invalidate()
            thresholdTimer = Timer.scheduledTimer(withTimeInterval:0.75,repeats:false) { [weak self] _ in
                self?.thresholdTimer = nil
                self?.evaluate()
            }
        case .passive,.classic:
            if case .passive = action {
                state.passive.toggle()
                defaults.set(state.passive,forKey:"passive")
            } else {
                state.classic.toggle()
                defaults.set(state.classic,forKey:"classic")
            }
            redraw()
            if busy { policyChanged = true; if state.passive { ble.cancel() } }
            else if state.started { gate = ScanGate(); scan(manual:false) }
        case .permission: openSettings("com.apple.Notifications-Settings.extension")
        case .bluetooth: bluetooth()
        }
    }
    private func refreshLogin() {
        let status = SMAppService.mainApp.status
        state.login = status == .enabled
        state.requiresApproval = status == .requiresApproval
    }
    private func refreshPermission() {
        center.getNotificationSettings { settings in
            DispatchQueue.main.async {
                let blocked = settings.authorizationStatus == .denied
                if blocked {
                    self.state.notifications = false
                    self.defaults.set(false,forKey:"alerts")
                }
                if self.state.blocked != blocked { self.state.blocked = blocked; self.redraw() }
            }
        }
    }
    private func toggleNotifications() {
        if state.notifications {
            state.notifications = false
            defaults.set(false,forKey:"alerts")
            center.removeAllPendingNotificationRequests()
            redraw()
            return
        }
        if state.blocked { act(.permission); return }
        center.requestAuthorization(options:[.alert,.sound]) { granted,error in
            DispatchQueue.main.async {
                self.state.notifications = granted
                self.defaults.set(granted,forKey:"alerts")
                self.state.blocked = !granted
                if error != nil { self.state.notice = "Не удалось запросить разрешение macOS." }
                self.redraw()
                if granted { self.evaluate() }
            }
        }
    }
    private func saveWarnings() { defaults.set(Array(warnings.warned),forKey:"warned") }
    private func evaluate() {
        guard state.notifications, !state.blocked, thresholdTimer?.isValid != true else { return }
        let original = warnings.warned
        for d in state.snapshot.devices {
            let alerts = warnings.check(d,threshold:state.threshold)
            if alerts.isEmpty { continue }
            let content = UNMutableNotificationContent()
            content.title = "Низкий заряд · " + d.name
            content.body = alerts.map { $0.1 }.joined(separator:"\n")
            content.sound = .default
            let id = WarningGate.key(d.id)
            center.add(UNNotificationRequest(identifier:id,content:content,trigger:nil)) { error in
                if error != nil {
                    DispatchQueue.main.async {
                        self.warnings.warned.subtract(alerts.map { $0.0 })
                        self.saveWarnings()
                        self.refreshPermission()
                    }
                }
            }
        }
        if warnings.warned != original { saveWarnings() }
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification,
                         withCompletionHandler completionHandler:@escaping(UNNotificationPresentationOptions)->Void) {
        completionHandler([.banner,.sound,.list])
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter,didReceive response:UNNotificationResponse,
                         withCompletionHandler completionHandler:@escaping()->Void) {
        DispatchQueue.main.async { self.openList(); completionHandler() }
    }
}
