import Foundation
import IOKit
import IOKit.hid
import CoreAudio
import CoreGraphics

private enum AudioActivity {
    // Defer any G435 query when the headset is in use, or if unknown.
    static func g435Idle() -> Bool {
        var property = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDevices,
                 mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system,&property,0,nil,&size) == 0, size > 0 else { return false }
        var ids = [AudioObjectID](repeating:0,count:Int(size)/MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system,&property,0,nil,&size,&ids) == 0 else { return false }
        var found = false
        for id in ids {
            property.mSelector = kAudioObjectPropertyName
            var name: Unmanaged<CFString>?
            size = UInt32(MemoryLayout.size(ofValue:name))
            guard AudioObjectGetPropertyData(id,&property,0,nil,&size,&name) == 0,
                  let label = name?.takeRetainedValue() as String? else { return false }
            guard folded(label).contains("g435") else { continue }
            found = true
            property.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
            var active: UInt32 = 0
            size = 4
            guard AudioObjectGetPropertyData(id,&property,0,nil,&size,&active) == 0, active == 0 else { return false }
        }
        return found
    }
}

enum Hardware {
    struct Receiver {
        let id: String
        let code: Int
        let name: String
        var level: Level?
        var handles = [(page:Int, device:IOHIDDevice)]()
        var label: String { String(format:"%04X:%04X", code >> 16, code & 65535) }
    }
    private static var recent = [String:(Date, [Device])]() // accessed only on the scan queue

    static func looksWireless(_ code:Int, _ name:String, flag:Bool) -> Bool {
        if [0x25a7fa7b,0x3554f53d].contains(code) { return false } // wired
        if flag || code == G435.modern || code == G435.classic || Ardor.models[code] != nil ||
           HIDPlus.multi.contains(code) || HIDPlus.single.contains(code) { return true }
        let text = folded(name)
        return ["wireless","receiver","2.4g","2,4g","lightspeed","радиоприёмник","беспровод"].contains { text.contains($0) }
    }
    private static func enumerate(_ cls:String, visit:(io_service_t, Fields)->Void) {
        var iter:io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching(cls),&iter) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iter) }
        while true {
            let item = IOIteratorNext(iter)
            if item == 0 { break }
            defer { IOObjectRelease(item) }
            func read(_ key:String)->Any? {
                IORegistryEntryCreateCFProperty(item,key as CFString,kCFAllocatorDefault,0)?.takeRetainedValue()
            }
            if read("Built-In") as? Bool == true { continue }
            let t = (read("Transport") as? String ?? "").lowercased()
            guard cls=="IOUSBHostDevice" || t.contains("bluetooth") || ["usb","ble","rf","wireless"].contains(t) else { continue }
            var fields: Fields = ["Transport":t]
            for key in ["Product","USB Product Name","BatteryPercent","IsCharging","DeviceAddress","SerialNumber","VendorID","idVendor","ProductID","idProduct","IsWireless","LocationID","locationID","DeviceUsagePairs","PrimaryUsagePage"] {
                fields[key]=read(key)
            }
            visit(item,fields)
        }
    }
    static func collect(manual:Bool,classic:Bool,passive:Bool = false) -> [Device] {
        var receivers = [String:Receiver]()
        var devices = [String:Device]()
        for cls in ["IOUSBHostDevice","IOHIDDevice","AppleDeviceManagementHIDEventService","IOHIDEventService"] {
            enumerate(cls) { service, f in
                let transport = (f["Transport"] as? String ?? "").lowercased()
                let name = clean((f["Product"] ?? f["USB Product Name"]) as? String ?? "")
                let level = percent(f["BatteryPercent"]).map { Level(value:$0,charging:f["IsCharging"] as? Bool) }
                guard f["Built-In"] as? Bool != true else { return }
                if transport.contains("bluetooth") || ["ble","bluetooth low energy","wireless","rf"].contains(transport) {
                    guard !name.isEmpty else { return }
                    let link: Link = ["rf","wireless"].contains(transport) ? .radio : .bluetooth
                    let id = address(f["DeviceAddress"] as? String) ?? address(f["SerialNumber"] as? String)
                              ?? "hid-" + folded(name)
                    var d = devices[id] ?? Device(id:id,name:name,kind:.guess("",name),link:link)
                    if let level { d.levels[.main] = level }
                    devices[id] = d
                    return
                }
                guard cls == "IOUSBHostDevice" || transport == "usb",
                      let vid = (f["VendorID"] ?? f["idVendor"]) as? Int,
                      let pid = (f["ProductID"] ?? f["idProduct"]) as? Int else { return }
                let code = (vid << 16) | pid
                guard looksWireless(code,name,flag:f["IsWireless"] as? Bool == true) else { return }
                let location = (f["LocationID"] ?? f["locationID"]) as? NSNumber
                let id = "usb-\(code)-\(location?.uint32Value ?? 0)"
                var r = receivers[id] ?? Receiver(id:id,code:code,name:name)
                if let level { r.level = level }
                if cls == "IOHIDDevice" && !passive {
                    let collections = (f["DeviceUsagePairs"] as? [Fields] ?? []).compactMap { $0["DeviceUsagePage"] as? Int }
                    let pages = Set(collections + [f["PrimaryUsagePage"] as? Int ?? 0])
                    let allowed: Set<Int>
                    switch code {
                    case G435.classic: allowed = [0xffc0]
                    case G435.modern: allowed = [0xff00]
                    case _ where Ardor.models[code] != nil: allowed = [0xff02,0xff01]
                    case _ where HIDPlus.multi.contains(code) || HIDPlus.single.contains(code): allowed = [0xff00,0xff43]
                    default: allowed = []
                    }
                    if let page = allowed.intersection(pages).sorted().first, let dev = IOHIDDeviceCreate(kCFAllocatorDefault,service) {
                        r.handles.append((page,dev))
                    }
                }
                receivers[id] = r
            }
        }
        recent = recent.filter { receivers[$0.key] != nil }
        var output = Array(devices.values)
        for r in receivers.values { output.append(contentsOf:probe(r,manual:manual,classic:classic,passive:passive)) }
        return output
    }
    static func probe(_ r:Receiver, manual:Bool, classic:Bool, passive:Bool = false) -> [Device] {
        let old = r.code == G435.classic
        let headset = old || r.code == G435.modern
        var d = Device(id:r.id,name:r.name.isEmpty ? "USB-приёмник" : r.name,kind:.receiver,link:.usb,model:r.label)
        d.levels[.main] = r.level
        if headset {
            d.name = "Logitech G435"
            d.kind = .headphones
            d.isClassic = old
        } else if let model = Ardor.models[r.code] {
            d.name = "ARDOR GAMING " + model
            d.kind = .mouse
        }
        if r.level != nil {
            recent[r.id] = nil
            if d.kind == .receiver { d.kind = .guess("",d.name) }
            return [d]
        }
        let supported = headset || Ardor.models[r.code] != nil || HIDPlus.multi.contains(r.code) || HIDPlus.single.contains(r.code)
        guard supported else { d.note = "Виден приёмник. Заряд недоступен."; return [d] }
        let policy = PollPolicy(manual:manual,passive:passive,legacyEnabled:classic)
        let now = Date(), previous = recent[r.id]
        let age = previous.map { now.timeIntervalSince($0.0) }
        let decision = policy.decide(headset:headset,legacy:old,age:age,audioIdle:AudioActivity.g435Idle) {
            // Only elapsed times, no input events or key contents.
            let types:[CGEventType] = [.mouseMoved,.leftMouseDragged,.rightMouseDragged,.keyDown,.scrollWheel,.leftMouseDown,.rightMouseDown]
            return types.allSatisfy { CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:$0) >= 3 }
        }
        switch decision {
        case .skip:
            recent[r.id] = nil
            d.note = passive ? "Прямой опрос отключён в настройках." : "Включите опрос G435 в настройках."
            return [d]
        case .cached: return previous?.1 ?? [d]
        case .waitForAudio,.waitForInput:
            let reason = headset ? "Ждём паузы в звуке." : "Ждём паузы во вводе."
            if let (date,items) = previous, items.contains(where:{ $0.primary != nil }), let age, age >= 0 && age < 3600 {
                return items.map { item in
                    var cached = item
                    cached.stale = true
                    cached.note = "Замер в " + timeLabel(date) + ". " + reason
                    return cached
                }
            }
            d.note = reason
            return [d]
        case .read:
            let devices = query(r,device:d)
            recent[r.id] = (Date(),devices)
            return devices
        }
    }

    private static func query(_ r:Receiver,device:Device) -> [Device] {
        var d = device
        let old = r.code == G435.classic
        if old || r.code == G435.modern {
            for (_,dev) in r.handles {
                if let mv = HIDChannel.use(dev,{ old ? G435.readClassic($0) : G435.readModern($0) }) {
                    d.levels[.main] = Level(value:G435.estimate(mv))
                    d.approximate = true
                    d.note = "Оценка по напряжению · \(mv) мВ · \(timeLabel(Date()))"
                    break
                }
            }
            if d.primary == nil { d.note = "Приёмник найден. Нет ответа о заряде." }
            return [d]
        }
        if Ardor.models[r.code] != nil {
            for (_,dev) in r.handles {
                if let level = HIDChannel.use(dev,{ Ardor.read($0,feature:r.code == 0x25a7fa7c) }) {
                    d.levels[.main] = level
                    break
                }
            }
            if d.primary == nil { d.note = "Подвигайте мышью и повторите поиск." }
        } else if HIDPlus.multi.contains(r.code) || HIDPlus.single.contains(r.code) {
            for (_,dev) in r.handles {
                let found: [Device]? = HIDChannel.use(dev) { port in
                    var items = [Device]()
                    let multiple = HIDPlus.multi.contains(r.code)
                    let slots:[UInt8] = multiple ? [1,2,3,4,5,6] : [1,2,3]
                    let prefersLong = r.code == 0x046dc548
                    for slot in slots {
                        let query = HIDPlus(port:port,slot:slot,long:prefersLong)
                        if let item = query.query(r.id,model:r.label) {
                            items.append(item)
                            if !multiple { break }
                        }
                    }
                    return items
                }
                if let found, !found.isEmpty { return found }
            }
        }
        if d.kind == .receiver && d.primary == nil { d.note = "Виден приёмник. Заряд недоступен." }
        if d.kind == .receiver && d.primary != nil { d.kind = .guess("",d.name) }
        return [d]
    }
}
