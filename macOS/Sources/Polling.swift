import Foundation

// Policy is independent of IOKit and testable without peripherals.
struct PollPolicy {
    let manual: Bool
    let passive: Bool
    let legacyEnabled: Bool
    enum Decision: Equatable { case skip, cached, waitForAudio, waitForInput, read }

    func decide(headset:Bool, legacy:Bool, age:TimeInterval?, audioIdle:()->Bool, inputIdle:()->Bool) -> Decision {
        if passive || (legacy && !legacyEnabled) { return .skip }
        let interval:TimeInterval = legacy ? 900 : headset ? 300 : 180
        if let age, age >= 0 && age < (manual ? 30 : interval) { return .cached }
        if headset {
            return audioIdle() ? .read : .waitForAudio
        }
        if !manual && !inputIdle() { return .waitForInput }
        return .read
    }
}

struct ScanGate {
    private(set) var busy = false
    private var last:TimeInterval?
    mutating func begin(manual:Bool, now:TimeInterval) -> Bool {
        guard !busy else { return false }
        if !manual, let last, now-last < 12 { return false }
        busy = true
        last = now
        return true
    }
    mutating func end() { busy = false }
}
