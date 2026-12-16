import Foundation

enum Kind: String {
    case keyboard = "Клавиатура", mouse = "Мышь", headphones = "Наушники"
    case controller = "Геймпад", trackpad = "Трекпад", speaker = "Колонка"
    case phone = "Телефон", other = "Устройство", receiver = "USB-приёмник"

    static func guess(_ hint: String, _ name: String) -> Kind {
        for s in [hint.lowercased(), name.lowercased()] {
            func has(_ terms: [String]) -> Bool { terms.contains { s.contains($0) } }
            if has(["trackpad","touchpad","трекпад"]) { return .trackpad }
            if has(["keyboard","клавиат","mx keys","keychron","magic keys"]) { return .keyboard }
            if has(["mouse","мыш","mx master","mx anywhere","pointing","trackball"]) { return .mouse }
            if has(["headphone","headset","airpods","earbud","науш","гарнит","beats","earphone"]) { return .headphones }
            if has(["joystick","dualsense","gamepad","controller","геймпад","dualshock"]) { return .controller }
            if has(["speaker","колонка","homepod"]) { return .speaker }
            if has(["phone","телефон","smartphone"]) { return .phone }
        }
        return .other
    }
}

enum Link: String {
    case bluetooth = "Bluetooth", ble = "Bluetooth LE", usb = "USB-приёмник", radio = "Радиоканал"
}
enum Part: String, CaseIterable {
    case main = "Заряд", left = "Левый наушник", right = "Правый наушник", box = "Футляр"
    init(key: String) {
        let s = key.lowercased()
        if s.contains("left") { self = .left }
        else if s.contains("right") { self = .right }
        else if s.contains("case") { self = .box }
        else { self = .main }
    }
}
struct Level: Equatable {
    let value: Int
    var charging: Bool? = nil
}
struct Device: Equatable {
    let id: String
    var name: String
    var kind: Kind
    var link: Link = .bluetooth
    var levels: [Part:Level] = [:]
    var grade: String? = nil
    var note: String? = nil
    var model: String? = nil
    var approximate = false
    var isClassic = false
    var stale = false
    var hasPairedBuds = false
    var alternateIDs = Set<String>()
    var isRadio: Bool { link == .usb || link == .radio }
    var parts: [Part] { Part.allCases.filter { $0 != .main && levels[$0] != nil } }
    static let earbudParts: [Part] = [.left,.right,.box]
    var showsEarbuds: Bool {
        guard kind == .headphones, !isRadio else { return false }
        let title = folded(name)
        return hasPairedBuds || !parts.isEmpty || (title.contains("airpods") && !title.contains("airpodsmax"))
    }
    // A case must not hide a low earbud. Use the case only when it is the only reading.
    var primary: Level? {
        [levels[.left], levels[.right]].compactMap { $0 }.min { $0.value < $1.value }
            ?? levels[.main] ?? levels[.box]
    }
    var summary: String { primary.map { (approximate ? "≈" : "") + "\($0.value)%" } ?? grade ?? "Нет данных" }
    var details: [(String,String)] {
        if showsEarbuds {
            return Self.earbudParts.map { part in
                guard let level = levels[part] else { return (part.rawValue, "Нет данных") }
                return (part.rawValue, (level.charging == true ? "Заряжается · " : "") + "\(level.value)%")
            }
        }
        var lines = [(String,String)]()
        for p in parts {
            guard let l = levels[p] else { continue }
            lines.append((p.rawValue, (l.charging == true ? "Заряжается · " : "") + "\(l.value)%"))
        }
        if parts.isEmpty, let charging = primary?.charging {
            lines.append(("Питание", charging ? "Заряжается" : "От батареи"))
        }
        if kind != .receiver { lines.append((kind.rawValue, link.rawValue)) }
        else { lines.append(("Подключение", "USB")) }
        if let model { lines.append(("Приёмник", model)) }
        if let note { lines.append((note,"")) }
        else if primary == nil && grade == nil { lines.append(("Устройство не передаёт заряд в macOS.","")) }
        return lines
    }
}

typealias Fields = [String:Any]
func clean(_ text: String) -> String {
    String(text.prefix(160)).components(separatedBy: .controlCharacters)
        .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
}
func folded(_ text: String) -> String {
    clean(text).lowercased().filter { !$0.isWhitespace }
}
func address(_ text: String?) -> String? {
    guard let text else { return nil }
    let s = text.lowercased().filter { !":- ".contains($0) }
    guard s.count == 12, s.allSatisfy(\.isHexDigit), s != "000000000000" else { return nil }
    return s
}
func percent(_ raw: Any?) -> Int? {
    guard let raw, CFGetTypeID(raw as CFTypeRef) != CFBooleanGetTypeID() else { return nil }
    let s = String(describing: raw).filter { !$0.isWhitespace }
    let digits = s.hasSuffix("%") ? String(s.dropLast()) : s
    guard !digits.isEmpty, digits.allSatisfy(\.isNumber), let n = Int(digits), (0...100).contains(n) else { return nil }
    return n
}

struct Snapshot: Equatable {
    enum BluetoothState { case on, off, unavailable }
    var state: BluetoothState = .unavailable
    var devices = [Device]()
    var denied = false
    var message: String? {
        switch state {
        case .off: return "Bluetooth выключен"
        case .unavailable: return "Нет доступа к отчёту Bluetooth"
        case .on: return denied ? "Ограничен доступ к Bluetooth LE" : nil
        }
    }
    mutating func sort() {
        devices.sort {
            ($0.kind == .receiver ? 1 : 0, $0.name.lowercased(), $0.id)
                < ($1.kind == .receiver ? 1 : 0, $1.name.lowercased(), $1.id)
        }
    }
    func match(_ name: String, id: String? = nil) -> Int? {
        if let id, let index = devices.firstIndex(where: { $0.id == id || $0.alternateIDs.contains(id) }) { return index }
        guard !name.isEmpty else { return nil }
        let indices = devices.indices.filter { !devices[$0].isRadio && folded(devices[$0].name) == folded(name) }
        return indices.count == 1 ? indices[0] : nil
    }
}

func timeLabel(_ date:Date) -> String {
    let fmt = DateFormatter()
    fmt.dateFormat = "HH:mm"
    return fmt.string(from:date)
}
