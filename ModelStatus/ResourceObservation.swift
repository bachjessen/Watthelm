import Foundation

/// A timestamped observation. Never presents expired measurements as current.
struct ResourceObservation: Sendable, Equatable {
    let snapshot: ResourceSnapshot
    let sampledAt: Date

    static let maximumAge: TimeInterval = 30

    func isFresh(at now: Date) -> Bool {
        let age = now.timeIntervalSince(sampledAt)
        return age >= 0 && age <= Self.maximumAge
    }
}

/// Pure menu text formatting, independent of AppKit and hardware.
enum ResourceObservationFormat {
    static func lines(_ observation: ResourceObservation?, now: Date) -> [String] {
        guard let observation else {
            return ["Battery: Unknown", "Thermal: Unknown", "Memory pressure: Unknown", "Resource Policy", "Unknown (awaiting telemetry)"]
        }
        guard observation.isFresh(at: now) else {
            return ["Battery: Unknown (stale)", "Thermal: Unknown (stale)", "Memory pressure: Unknown", "Resource Policy", "Unknown (stale telemetry)"]
        }

        let snapshot = observation.snapshot
        let battery: String
        if let percent = snapshot.batteryPercent, (0...100).contains(percent) {
            switch snapshot.isOnExternalPower {
            case .some(true): battery = "Battery: \(percent)% (External Power)"
            case .some(false): battery = "Battery: \(percent)% (Battery Power)"
            case .none: battery = "Battery: \(percent)% (Power source unknown)"
            }
        } else {
            battery = "Battery: Unknown"
        }

        let thermal: String
        switch snapshot.thermal {
        case .nominal: thermal = "Thermal: Nominal"
        case .fair: thermal = "Thermal: Fair"
        case .serious: thermal = "Thermal: Serious"
        case .critical: thermal = "Thermal: Critical"
        case nil: thermal = "Thermal: Unknown"
        }

        let memory: String
        switch snapshot.memory {
        case .normal: memory = "Memory pressure: Normal"
        case .warning: memory = "Memory pressure: Warning"
        case .critical: memory = "Memory pressure: Critical"
        case nil: memory = "Memory pressure: Unknown"
        }

        let decision = ResourcePolicy.evaluate(snapshot)
        let recommendation: String
        switch decision.level {
        case .normal: recommendation = decision.incompleteTelemetry ? "Normal operation (incomplete telemetry)" : "Normal operation"
        case .conserve: recommendation = "Conserve resources"
        case .restrictNewInference: recommendation = "Restrict new inference"
        }
        return [battery, thermal, memory, "Resource Policy", recommendation] + decision.reasons
    }
}
