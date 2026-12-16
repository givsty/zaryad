import Foundation
@main struct Probe {
    static func main() {
        let s = MacReports.collect()
        print("Bluetooth:",s.message ?? "включён","· Устройств:",s.devices.count)
        for d in s.devices {
            print(d.kind.rawValue,d.link.rawValue,d.summary)
            for pair in d.details { print(pair.0,pair.1) }
        }
    }
}
