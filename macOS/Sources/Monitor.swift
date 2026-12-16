import Foundation
import CoreBluetooth
import CryptoKit

// Repeated reads, reconnects and restarts must not spam the user.
struct WarningGate {
    var warned: Set<String> = []
    static func key(_ identifier: String) -> String {
        Data(SHA256.hash(data:Data(identifier.utf8))).base64EncodedString()
    }
    mutating func check(_ device:Device, threshold:Int) -> [(String,String)] {
        if device.stale { return [] }
        var warnings = [(String,String)]()
        let parts: [Part] = device.parts.isEmpty ? [.main] : device.parts
        for part in parts {
            guard let l = device.levels[part] else { continue }
            let key = Self.key(device.id + "/" + part.rawValue)
            if l.value > threshold + 2 || l.charging == true {
                warned.remove(key)
            } else if l.value <= threshold, warned.insert(key).inserted {
                warnings.append((key,part.rawValue + " " + (device.approximate ? "≈" : "") + "\(l.value)%"))
            }
        }
        return warnings
    }
}

// Ask the system for existing BLE connections. Never pair or scan strangers' advertisements.
final class BLEReader: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private var central: CBCentralManager?
    private var lastAttempt = [String:TimeInterval]()
    private var waiting = [UUID:CBPeripheral]()
    private var complete: ((Snapshot)->Void)?
    private var snapshot = Snapshot()
    private var timer: Timer?
    private let service = CBUUID(string:"180F")
    private let level = CBUUID(string:"2A19")
    func supplement(_ input:Snapshot, manual:Bool, done:@escaping(Snapshot)->Void) {
        snapshot = input
        let now = ProcessInfo.processInfo.systemUptime
        lastAttempt = lastAttempt.filter { now-$0.value < 180 }
        guard input.state != .off, input.devices.contains(where: { !$0.isRadio && $0.primary == nil && now - (lastAttempt[$0.id] ?? -.infinity) >= (manual ? 30 : 180) })
        else { done(input); return }
        let access = CBManager.authorization
        if access == .denied || access == .restricted {
            snapshot.denied = true
            done(snapshot)
            return
        }
        guard access == .allowedAlways || manual else { done(input); return }
        complete = done
        timer = Timer.scheduledTimer(withTimeInterval:access == .notDetermined ? 12 : 4,repeats:false) { [weak self] _ in self?.finish() }
        central = CBCentralManager(delegate:self, queue:.main, options:[CBCentralManagerOptionShowPowerAlertKey:false])
    }
    func centralManagerDidUpdateState(_ central:CBCentralManager) {
        guard central === self.central, complete != nil else { return }
        switch central.state {
        case .poweredOn:
            for p in central.retrieveConnectedPeripherals(withServices:[service]) {
                guard let name = p.name, let i = snapshot.match(name), snapshot.devices[i].primary == nil else { continue }
                let id = snapshot.devices[i].id
                let now = ProcessInfo.processInfo.systemUptime
                if let t = lastAttempt[id], now-t < 30 { continue }
                lastAttempt[id] = now
                waiting[p.identifier] = p
                p.delegate = self
                central.connect(p,options:nil)
            }
            if waiting.isEmpty { finish() }
        case .unknown, .resetting: break
        default:
            snapshot.denied = central.state == .unauthorized
            finish()
        }
    }
    func centralManager(_ central:CBCentralManager,didConnect p:CBPeripheral) {
        if central === self.central { p.discoverServices([service]) }
    }
    func centralManager(_ central:CBCentralManager,didFailToConnect p:CBPeripheral,error:Error?) {
        if central === self.central { release(p) }
    }
    func peripheral(_ p:CBPeripheral,didDiscoverServices error:Error?) {
        guard let s = p.services?.first(where: { $0.uuid == service }) else { release(p); return }
        p.discoverCharacteristics([level],for:s)
    }
    func peripheral(_ p:CBPeripheral,didDiscoverCharacteristicsFor s:CBService,error:Error?) {
        guard let c = s.characteristics?.first(where: { $0.uuid == level && $0.properties.contains(.read) }) else { release(p); return }
        p.readValue(for:c)
    }
    func peripheral(_ p:CBPeripheral,didUpdateValueFor c:CBCharacteristic,error:Error?) {
        if error == nil, c.uuid == level, let n = c.value?.first, n <= 100,
           let name = p.name, let index = snapshot.match(name) {
            snapshot.devices[index].levels[.main] = Level(value:Int(n))
            snapshot.devices[index].link = .ble
            lastAttempt[snapshot.devices[index].id] = nil
        }
        release(p)
    }
    private func release(_ p:CBPeripheral) {
        guard waiting.removeValue(forKey:p.identifier) != nil else { return }
        p.delegate = nil
        central?.cancelPeripheralConnection(p)
        if waiting.isEmpty { finish() }
    }
    func cancel() { if complete != nil { finish() } }
    private func finish() {
        timer?.invalidate()
        for p in waiting.values { p.delegate = nil; central?.cancelPeripheralConnection(p) }
        waiting.removeAll()
        central = nil
        let callback = complete
        complete = nil
        callback?(snapshot)
    }
}
