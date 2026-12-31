import Foundation

/// Resource conditions captured at one point in time.
/// Nil means the measurement is unavailable.
struct ResourceSnapshot: Sendable, Equatable {
    enum Thermal: Sendable {
        case nominal
        case fair
        case serious
        case critical
    }

    enum Memory: Sendable {
        case normal
        case warning
        case critical
    }

    let batteryPercent: Int?
    /// True when connected to external power, whether or not the battery is actively charging.
    let isOnExternalPower: Bool?
    let thermal: Thermal?
    let memory: Memory?
}

/// Observation-only resource recommendations.
/// This component never starts or stops inference services.
enum ResourcePolicy {

    enum Level: Int, Comparable, Sendable {
        case normal = 0
        case conserve = 1
        case restrictNewInference = 2

        static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    struct Decision: Equatable, Sendable {
        let level: Level
        let reasons: [String]
        let incompleteTelemetry: Bool
    }

    static func evaluate(_ snapshot: ResourceSnapshot) -> Decision {
        var level: Level = .normal
        var reasons: [String] = []

        func escalate(_ candidate: Level, _ reason: String) {
            level = max(level, candidate)
            reasons.append(reason)
        }

        if let battery = snapshot.batteryPercent,
           (0...100).contains(battery),
           snapshot.isOnExternalPower == false {

            if battery < 15 {
                escalate(.restrictNewInference, "Battery below 15%")
            } else if battery < 30 {
                escalate(.conserve, "Battery below 30%")
            }
        }

        switch snapshot.thermal {
        case .serious:
            escalate(.conserve, "Serious thermal pressure")
        case .critical:
            escalate(.restrictNewInference, "Critical thermal pressure")
        default:
            break
        }

        switch snapshot.memory {
        case .warning:
            escalate(.conserve, "Memory pressure warning")
        case .critical:
            escalate(.restrictNewInference, "Critical memory pressure")
        default:
            break
        }

        let validBattery = snapshot.batteryPercent.map {
            (0...100).contains($0)
        } ?? false

        let incomplete = !validBattery
            || snapshot.isOnExternalPower == nil
            || snapshot.thermal == nil
            || snapshot.memory == nil

        return Decision(
            level: level,
            reasons: reasons,
            incompleteTelemetry: incomplete
        )
    }
}
