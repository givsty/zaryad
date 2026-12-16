import Foundation
import IOKit
import IOKit.hid

protocol ReportChannel {
    func send(_ bytes:[UInt8], id:Int, feature:Bool) -> Bool
    func receive(_ seconds:TimeInterval, until:(([UInt8])->Bool)?) -> [[UInt8]]
    func readFeature6() -> [UInt8]?
}
extension ReportChannel {
    func send(_ bytes:[UInt8], id:Int) -> Bool { send(bytes,id:id,feature:false) }
    func receive(_ seconds:TimeInterval) -> [[UInt8]] { receive(seconds,until:nil) }
}

// Open only the selected vendor HID collection, always in shared mode. The run loop,
// callback, buffer and close all live on one serial worker thread during a probe.
final class HIDChannel: ReportChannel {
    private let device: IOHIDDevice
    private var packets = [[UInt8]]()
    private init(_ device: IOHIDDevice) { self.device = device }

    static func use<T>(_ device: IOHIDDevice, _ body: (HIDChannel) -> T?) -> T? {
        guard IOHIDDeviceOpen(device, 0) == kIOReturnSuccess else { return nil }
        let channel = HIDChannel(device)
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 1024)
        let loop = CFRunLoopGetCurrent()!
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 1024, { ctx, result, _, _, id, ptr, len in
            guard let ctx, result == kIOReturnSuccess, len > 0, len <= 1024 else { return }
            let owner = Unmanaged<HIDChannel>.fromOpaque(ctx).takeUnretainedValue()
            guard owner.packets.count < 64 else { return }
            var packet = Array(UnsafeBufferPointer(start:ptr, count:len))
            if id > 0 && id < 256 && packet.first != UInt8(id) { packet.insert(UInt8(id), at:0) }
            owner.packets.append(packet)
        }, Unmanaged.passUnretained(channel).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device,loop,CFRunLoopMode.defaultMode.rawValue)
        defer {
            IOHIDDeviceUnscheduleFromRunLoop(device,loop,CFRunLoopMode.defaultMode.rawValue)
            IOHIDDeviceRegisterInputReportCallback(device, buffer, 1024, nil, nil)
            IOHIDDeviceClose(device, 0)
            buffer.deallocate()
            withExtendedLifetime(channel) {}
        }
        return body(channel)
    }

    func send(_ bytes: [UInt8], id: Int, feature: Bool = false) -> Bool {
        packets.removeAll(keepingCapacity:true)
        return IOHIDDeviceSetReport(device,feature ? kIOHIDReportTypeFeature : kIOHIDReportTypeOutput,
                                    id,bytes,bytes.count) == kIOReturnSuccess
    }
    func readFeature6() -> [UInt8]? {
        var b = [UInt8](repeating:0,count:64), len = 64
        b[0] = 6
        guard IOHIDDeviceGetReport(device,kIOHIDReportTypeFeature,6,&b,&len) == kIOReturnSuccess,
              (2...64).contains(len) else { return nil }
        return Array(b.prefix(len))
    }
    func receive(_ seconds: TimeInterval, until: (([UInt8]) -> Bool)? = nil) -> [[UInt8]] {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        repeat {
            if let until, packets.contains(where:until) { break }
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            if remaining <= 0 { break }
            if CFRunLoopRunInMode(.defaultMode,remaining,true) == .finished { break }
        } while true
        return packets
    }
}

enum Ardor {
    static let models: [Int:String] = [0x25a7fa7c:"Edge Air Ultra",0x3554f53e:"Rukh"]
    // JM03 battery query only. No configuration or EEPROM commands.
    static var request: [UInt8] { [8,4] + Array(repeating:0,count:14) + [0x49] }
    static func parse(_ b: [UInt8]) -> Level? {
        guard b.count >= 17, [8,9].contains(b[0]), b[1] == 4, b[2] == 0,
              (1...10).contains(b[5]), b[6] <= 100, b.prefix(17).reduce(0, &+) == 0x55
        else { return nil }
        return Level(value:Int(b[6]),charging:b[5] > 1 ? b[7] != 0 : nil)
    }
    static func read(_ port: ReportChannel, feature: Bool) -> Level? {
        guard port.send(request,id:8,feature:feature) else { return nil }
        return port.receive(0.60, until:{ parse($0) != nil }).compactMap(parse).first
    }
}

enum G435 {
    static let modern = 0x046d0adf, classic = 0x046d0acb
    static func crc(_ bytes: [UInt8]) -> UInt16 {
        var acc: UInt16 = 0
        for b in bytes {
            acc ^= UInt16(b) << 8
            for _ in 0..<8 { acc = (acc << 1) ^ ((acc & 0x8000 == 0) ? 0 : 0x1021) }
        }
        return acc
    }
    static func frame(_ op: UInt8, _ body: [UInt8]) -> [UInt8] {
        var data = [op,UInt8(body.count),0,0] + body + Array(repeating:0,count:60-body.count)
        let check = crc(data)
        data[2] = UInt8(truncatingIfNeeded:check)
        data[3] = UInt8(check >> 8)
        return data
    }
    static func voltage(_ bytes: [UInt8]) -> Int? {
        guard bytes.count >= 7 else { return nil }
        for i in 0...(bytes.count-7) where bytes[i] == 7 && bytes[i+1] == 0 &&
            bytes[i+2] == 6 && bytes[i+3] >= 128 && bytes[i+4] == 0 {
            let mv = Int(bytes[i+5]) + Int(bytes[i+6]) * 256
            if (2800...4400).contains(mv) { return mv }
        }
        return nil
    }
    // Approximate open-circuit LiPo curve. Do not present voltage as an exact percentage.
    static func estimate(_ mv: Int) -> Int {
        let points = [(3400,0),(3600,8),(3700,18),(3750,30),(3810,50),(3900,68),(4000,82),(4100,92),(4200,100)]
        for (lo,hi) in zip(points,points.dropFirst()) where mv <= hi.0 {
            return max(0,lo.1 + (mv-lo.0)*(hi.1-lo.1)/(hi.0-lo.0))
        }
        return 100
    }
    static func readModern(_ port: ReportChannel) -> Int? {
        func exchange(_ code:UInt8, _ data:[UInt8], _ ms:Int) -> [UInt8]? {
            guard port.send(frame(code,data),id:0) else { return nil }
            return port.receive(Double(ms)/1000).flatMap { $0 }
        }
        guard exchange(0x84,[1],60) != nil, exchange(0x85,[1],60) != nil else { return nil }
        defer { _ = exchange(0x85,[2],60) }
        let ready: [UInt8] = [0x50,0x41,6,1,13,0,0x25,0x34,0x12,0x5a,0x5a,1,0,0,0,0xf0,0,0,0]
        guard exchange(0x80,ready,460) != nil,
              exchange(0x80,[0x50,0x41,14,2,1,0xe0],125) != nil,
              exchange(0x80,[0x50,0x41,14,3,2,0xe1,1],125) != nil,
              exchange(0x80,[0x50,0x41,14,4,1,0xe0],125) != nil,
              let reply = exchange(0x80,[0x50,0x41,6,5,1,0,0x31],350) else { return nil }
        return voltage(reply)
    }

    // 0ACB: explicitly opt-in. Audio pauses during the bridge session.
    // Always exit, even on an ACK timeout. Never ask for battery as first command.
    static func readClassic(_ port: ReportChannel) -> Int? {
        func bridge(_ op: UInt8, _ body: [UInt8] = []) -> Bool {
            let b: [UInt8] = [6,op,3] + body + Array(repeating:0,count:512-body.count)
            guard port.send(b,id:6) else { return false }
            func ack(_ p:[UInt8]) -> Bool { p.count >= 2 && p[0] == 6 && (p[1] == 0x5a || p[1] == 0xfe) }
            return port.receive(0.7,until:ack).contains(where:ack)
        }
        func request(_ body: [UInt8], match: ([UInt8]) -> Bool) -> [UInt8]? {
            guard bridge(4,[UInt8(body.count),0]+body) else { return nil }
            for _ in 0..<30 {
                Thread.sleep(forTimeInterval:0.03)
                guard let response = port.readFeature6(),response.count > 1 else { return nil }
                if response[1] != 0xff && match(response) { return response }
            }
            return nil
        }
        defer { if !bridge(8) { _ = bridge(8) } }
        guard bridge(1) else { return nil }
        for _ in 0..<12 { guard let r = port.readFeature6(), r.count > 1 else { return nil }; if r[1] == 0xff { break } }
        let status = request([0x50,0x41,14,1,1,0xe3]) { Data($0).range(of:Data([2,0,0xe3])) != nil }
        guard let status, Data(status).range(of:Data([2,0,0xe3,1])) != nil else { return nil }
        func battery(_ seq:UInt8) -> Int? {
            let r = request([0x50,0x41,6,seq,1,0,0x31]) { Data($0).range(of:Data([7,0,6,seq|128])) != nil }
            return r.flatMap(voltage)
        }
        if let n = battery(2) { return n }
        guard request([0x50,0x41,14,3,2,0xe1,1],match:{ _ in true }) != nil else { return nil }
        return battery(4)
    }
}

// HID++ 2.0 discovery and read-only feature queries, for selected mouse/keyboard receivers.
struct HIDPlus {
    static let multi: Set<Int> = [0x046dc548,0x046dc52b,0x046dc532]
    static let single: Set<Int> = [0x046dc539,0x046dc53a,0x046dc53d,0x046dc53f,0x046dc541,0x046dc545,0x046dc547,0x046dc54d]
    let port: ReportChannel
    let slot: UInt8
    let long: Bool

    private func call(_ index:UInt8,_ function:UInt8,_ args:[UInt8] = []) -> [UInt8]? {
        let fn = (function << 4) | UInt8.random(in: 1...15)
        let id:UInt8 = long ? 0x11 : 0x10
        var message = [id,slot,index,fn] + args
        message += Array(repeating:0,count:(long ? 20 : 7)-message.count)
        guard port.send(message,id:Int(id)) else { return nil }
        func matches(_ b:[UInt8]) -> Bool {
            guard b.count >= 7, b[1] == slot, b[0] == 16 || b[0] == 17 else { return false }
            return (b[2] == index && b[3] == fn) ||
                ((b[2] == 0xff || b[2] == 0x8f) && b[3] == index && b[4] == fn)
        }
        guard let packet = port.receive(0.35,until:matches).first(where:matches), packet[2] == index else { return nil }
        return Array(packet.dropFirst(4))
    }
    private func feature(_ number:UInt16) -> UInt8? {
        guard let i = call(0,0,[UInt8(number >> 8),UInt8(truncatingIfNeeded:number)])?.first,
              i > 0 && i < 0x80 else { return nil }
        return i
    }
    static func decode(_ status:[UInt8], precise:Bool) -> (Level?,String?) {
        guard status.count >= 3 else { return (nil,nil) }
        if precise, status[0] <= 100 {
            return (Level(value:Int(status[0]),charging:[1,2].contains(status[2])),nil)
        }
        if !precise { return (nil,[1:"Критично",2:"Низкий",4:"Средний",8:"Полный"][Int(status[1])]) }
        return (nil,nil)
    }
    func query(_ id:String, model:String) -> Device? {
        guard let first = call(0,0,[0x10,0x04])?.first else { return nil }
        var result: (Level?,String?) = (nil,nil)
        if first > 0 && first < 0x80, let caps = call(first,0), let raw = call(first,1) {
            result = Self.decode(raw, precise:caps[1] & 2 != 0)
        }
        if result.0 == nil && result.1 == nil, let index = feature(0x1000), let raw = call(index,0), raw[0] > 0 {
            result = Self.decode(raw,precise:true)
        }
        var name = "Logitech · \(slot)"
        if let n = feature(5), let length = call(n,0)?.first, (1...80).contains(length) {
            var bytes = [UInt8]()
            while bytes.count < Int(length), let next = call(n,1,[UInt8(bytes.count)]) {
                bytes.append(contentsOf:next)
            }
            if bytes.count >= length, let string = String(bytes:bytes.prefix(Int(length)),encoding:.utf8),
               !clean(string).isEmpty { name = clean(string) }
        }
        var d = Device(id:id+"-\(slot)",name:name,kind:.guess("",name),link:.usb,grade:result.1,model:model)
        d.levels[.main] = result.0
        return d
    }
}
