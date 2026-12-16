import Foundation

enum MacReports {
    static func read(_ executable: String, _ arguments: [String]) -> Data? {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        let timeout = DispatchWorkItem { if task.isRunning { task.terminate() } }
        do { try task.run() } catch { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now()+7, execute: timeout)
        defer { timeout.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return task.terminationStatus == 0 ? data : nil
    }

    // A single pair can have a primary Classic address and a secondary LE
    // address. Keep the primary ID for disclosure state and notification keys.
    private struct BluetoothRow {
        var device: Device
        let serial: String?
        let product: String?
        let isPrimary: Bool

        func compatible(with other: BluetoothRow) -> Bool {
            if let a = serial, let b = other.serial { return a == b }
            if let a = product, let b = other.product, a != b { return false }
            if isPrimary && other.isPrimary { return false }
            let a = Set(device.parts), b = Set(other.device.parts)
            guard !a.isEmpty || !b.isEmpty else { return false }
            if isPrimary != other.isPrimary {
                let secondary = isPrimary ? other.device : device
                return !secondary.parts.isEmpty && secondary.levels[.main] == nil
            }
            return !a.isEmpty && !b.isEmpty && a.isDisjoint(with:b)
        }
    }

    private static func joined(_ rows:[BluetoothRow]) -> [Device] {
        let headphones = rows.indices.filter { rows[$0].device.showsEarbuds }
        let groups = Dictionary(grouping:headphones) { folded(rows[$0].device.name) }
        var output = rows.map(\.device)
        var hidden = Set<Int>()
        for group in groups.values where group.count > 1 {
            let primary = group.filter { rows[$0].isPrimary }
            // Never assign an ambiguous accessory to one of two same-name headsets.
            if primary.count > 1 && (primary.contains { rows[$0].serial == nil } ||
                Set(primary.compactMap { rows[$0].serial }).count != 1) { continue }
            let sorted = group.sorted { a,b in
                let l = rows[a], r = rows[b]
                if l.isPrimary != r.isPrimary { return l.isPrimary }
                if (l.serial != nil) != (r.serial != nil) { return l.serial != nil }
                return l.device.id < r.device.id
            }
            guard let main = sorted.first, sorted.allSatisfy({ i in
                sorted.allSatisfy { j in i == j || rows[i].compatible(with:rows[j]) }
            }) else { continue }
            for i in sorted.dropFirst() {
                output[main].levels.merge(output[i].levels) { value,_ in value }
                output[main].alternateIDs.insert(rows[i].device.id)
                hidden.insert(i)
            }
        }
        return output.indices.compactMap { hidden.contains($0) ? nil : output[$0] }
    }

    static func bluetooth(_ data: Data?) -> Snapshot {
        var result = Snapshot()
        guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? Fields,
              let reports = json["SPBluetoothDataType"] as? [Fields] else { return result }
        var rows = [BluetoothRow]()
        for report in reports {
            let state = (report["controller_properties"] as? Fields)?["controller_state"] as? String
            if state == "attrib_off" { if result.state != .on { result.state = .off }; continue }
            guard state == "attrib_on" || report["device_connected"] != nil else { continue }
            result.state = .on
            for entry in report["device_connected"] as? [Fields] ?? [] {
                for (rawName, value) in entry {
                    guard let info = value as? Fields else { continue }
                    let name = clean(rawName)
                    let kind = Kind.guess(info["device_minorType"] as? String ?? "", name)
                    let id = address(info["device_address"] as? String) ?? "name-" + folded(name)
                    var d = Device(id: id, name: name.isEmpty ? kind.rawValue : name, kind: kind)
                    for key in info.keys.sorted() where key.lowercased().hasPrefix("device_batterylevel") {
                        if let n = percent(info[key]) { d.levels[Part(key: key)] = Level(value: n) }
                    }
                    let serial = info["device_serialNumber"] as? String
                    let product = info["device_productID"] as? String
                    d.hasPairedBuds = info["device_serialNumberLeft"] != nil || info["device_serialNumberRight"] != nil
                    if d.hasPairedBuds || (!d.parts.isEmpty && d.kind == .other) { d.kind = .headphones }
                    if let i = rows.firstIndex(where:{ $0.device.id == id }) {
                        rows[i].device.levels.merge(d.levels) { first,_ in first }
                        continue
                    }
                    rows.append(BluetoothRow(device:d,serial:serial,product:product,
                        isPrimary:serial != nil || d.hasPairedBuds || (product != nil && info["device_minorType"] != nil)))
                }
            }
        }
        result.devices = joined(rows)
        return result
    }

    // pmset emits one independent property list per power source, not a plist array.
    static func powerSources(_ data: Data?) -> [Fields] {
        guard let data, let xml = String(data:data, encoding:.utf8) else { return [] }
        return xml.components(separatedBy: "</plist>").compactMap { item in
            guard let start = item.range(of: "<plist ")?.lowerBound else { return nil }
            let bytes = Data((item[start...] + "</plist>").utf8)
            guard let row = try? PropertyListSerialization.propertyList(from: bytes, format: nil) as? Fields,
                  row["Type"] as? String == "Accessory Source", row["Is Present"] as? Bool != false,
                  (row["Transport Type"] as? String)?.lowercased().hasPrefix("bluetooth") == true
            else { return nil }
            return row
        }
    }

    static func supplement(_ result: inout Snapshot, power: [Fields]) {
        guard result.state != .off else { return }
        // A case often has a generic name. Its group or accessory key can link it
        // to a named earbud even if its own advertisement arrived first.
        func keys(_ row:Fields) -> [String] {
            ["Group Identifier","Accessory Identifier"].compactMap { field in
                guard let key = row[field] as? String, !key.isEmpty else { return nil }
                return address(key) ?? key
            }
        }
        var groups = [String:Set<Int>]()
        var direct = [Int:Int]()
        for (i,row) in power.enumerated() {
            let name = clean(row["Name"] as? String ?? "")
            let ids = keys(row)
            var index = ids.compactMap { result.match("",id:$0) }.first ?? result.match(name)
            if index == nil && result.state == .unavailable && !name.isEmpty &&
               Part(key:row["Part Identifier"] as? String ?? "") != .box {
                let kind = Kind.guess(row["Accessory Category"] as? String ?? "",name)
                index = result.devices.count
                result.devices.append(Device(id:ids.first ?? "power-" + folded(name),name:name,kind:kind))
            }
            if let index {
                direct[i] = index
                for key in ids { groups[key,default:[]].insert(index) }
            }
        }
        let system = result.devices.map(\.levels)
        var priorities = [Int:[Part:Int]]()
        for (i,row) in power.enumerated() {
            let ids = keys(row)
            let matches = Set(ids.flatMap { groups[$0] ?? [] })
            guard let index = direct[i] ?? (matches.count == 1 ? matches.first : nil),
                  let n = percent(row["Current Capacity"]), (row["Max Capacity"] as? Int ?? 100) == 100
            else { continue }
            let part = Part(key:row["Part Identifier"] as? String ?? "")
            // An LE cache may still mark a playing bud as charging. Prefer a live
            // primary-address reading. Never override a conflicting reported value
            // with a weaker name-only match. This is independent of report order.
            let exact = ids.contains(result.devices[index].id)
            let agrees = system[index][part]?.value == n
            if !result.devices[index].alternateIDs.isEmpty && !exact && system[index][part] != nil && !agrees { continue }
            let rank = (exact ? 8 : 0) + (agrees ? 4 : 0) + (direct[i] != nil ? 2 : 0)
                + (row["Is Charging"] != nil ? 1 : 0)
            if rank <= (priorities[index]?[part] ?? -1) { continue }
            priorities[index,default:[:]][part] = rank
            result.devices[index].levels[part] = Level(value:n,charging:row["Is Charging"] as? Bool)
        }
    }

    static func collect(manual: Bool = false, classic: Bool = false, passive:Bool = false) -> Snapshot {
        var result = bluetooth(read("/usr/sbin/system_profiler",["SPBluetoothDataType","-json"]))
        let hardware = Hardware.collect(manual:manual, classic:classic,passive:passive)
        for d in hardware where !d.isRadio && result.state != .off {
            if let i = result.match(d.name, id:d.id) {
                if let level = d.primary { result.devices[i].levels[.main] = level }
                if result.devices[i].kind == .other { result.devices[i].kind = d.kind }
            } else { result.devices.append(d) }
        }
        supplement(&result, power:powerSources(read("/usr/bin/pmset",["-g","accps","-xml"])))
        result.devices += hardware.filter(\.isRadio)
        result.sort()
        return result
    }
}
