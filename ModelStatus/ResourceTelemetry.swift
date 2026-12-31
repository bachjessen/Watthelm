import Foundation
import IOKit.ps

/// Reads macOS resource conditions without modifying system state.
/// No readings are persisted and no inference services are controlled.
enum ResourceTelemetry {
    typealias BatteryReading = (percent: Int?, isOnExternalPower: Bool?)

    static func snapshot() -> ResourceSnapshot {
        let battery = readBattery()
        return ResourceSnapshot(
            batteryPercent: battery.percent,
            isOnExternalPower: battery.isOnExternalPower,
            thermal: interpretThermal(ProcessInfo.processInfo.thermalState),
            // macOS memory-pressure notifications describe transitions, not a
            // guaranteed initial state. Until a trustworthy initial reading
            // is available, do not classify pressure as normal.
            memory: nil
        )
    }

    /// Interpret an IOPowerSources description independently of hardware.
    /// A missing or malformed field remains unknown rather than becoming zero.
    static func interpretBattery(_ description: [String: Any]) -> BatteryReading {
        guard let type = description[kIOPSTypeKey] as? String,
              type == kIOPSInternalBatteryType else {
            return (nil, nil)
        }

        let percent: Int?
        if let current = description[kIOPSCurrentCapacityKey] as? Int,
           let maximum = description[kIOPSMaxCapacityKey] as? Int,
           maximum > 0,
           current >= 0,
           current <= maximum {
            // Integer arithmetic avoids floating-point overflow and rounding
            // an invalid input into an apparently valid percentage.
            let ratio = Double(current) / Double(maximum)
            percent = Int((ratio * 100).rounded())
        } else {
            percent = nil
        }

        let externalPower: Bool?
        switch description[kIOPSPowerSourceStateKey] as? String {
        case kIOPSACPowerValue:
            externalPower = true
        case kIOPSBatteryPowerValue:
            externalPower = false
        default:
            externalPower = nil
        }

        return (percent, externalPower)
    }

    static func interpretThermal(_ state: ProcessInfo.ThermalState) -> ResourceSnapshot.Thermal? {
        switch state {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return nil
        }
    }

    /// Select an internal battery without depending on the order of IOKit sources.
    /// Conflicting complete readings are ambiguous and must not be reported as fact.
    static func selectBattery(from descriptions: [[String: Any]]) -> BatteryReading {
        var selected: BatteryReading = (nil, nil)
        for description in descriptions {
            guard description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else {
                continue
            }
            let reading = interpretBattery(description)
            guard reading.percent != nil, reading.isOnExternalPower != nil else {
                continue
            }
            if selected.percent != nil {
                guard selected.percent == reading.percent,
                      selected.isOnExternalPower == reading.isOnExternalPower else {
                    return (nil, nil)
                }
            } else {
                selected = reading
            }
        }
        return selected
    }

    private static func readBattery() -> BatteryReading {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        guard let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return (nil, nil)
        }

        let descriptions = sources.compactMap { source in
            IOPSGetPowerSourceDescription(info, source)?
                .takeUnretainedValue() as? [String: Any]
        }
        return selectBattery(from: descriptions)
    }
}
