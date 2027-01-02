import Foundation
import IOKit.ps
import XCTest
@testable import ModelStatus

final class ResourceTelemetryTests: XCTestCase {
    private func battery(
        current: Any? = 50,
        maximum: Any? = 100,
        state: String? = kIOPSBatteryPowerValue,
        type: String = kIOPSInternalBatteryType
    ) -> [String: Any] {
        var description: [String: Any] = [kIOPSTypeKey: type]
        if let current { description[kIOPSCurrentCapacityKey] = current }
        if let maximum { description[kIOPSMaxCapacityKey] = maximum }
        if let state { description[kIOPSPowerSourceStateKey] = state }
        return description
    }

    func testBatteryPower() {
        let reading = ResourceTelemetry.interpretBattery(battery(current: 27))
        XCTAssertEqual(reading.percent, 27)
        XCTAssertEqual(reading.isOnExternalPower, false)
    }

    func testExternalPowerDoesNotRequireActiveCharging() {
        let reading = ResourceTelemetry.interpretBattery(
            battery(current: 100, state: kIOPSACPowerValue)
        )
        XCTAssertEqual(reading.percent, 100)
        XCTAssertEqual(reading.isOnExternalPower, true)
    }

    func testCapacityRatioAndRounding() {
        let reading = ResourceTelemetry.interpretBattery(battery(current: 1, maximum: 3))
        XCTAssertEqual(reading.percent, 33)
    }

    func testInvalidCapacitiesAreUnknown() {
        let invalid: [(Any?, Any?)] = [
            (-1, 100), (101, 100), (50, 0), (50, -1),
            (nil, 100), (50, nil), ("50", 100), (50, "100")
        ]
        for (current, maximum) in invalid {
            let reading = ResourceTelemetry.interpretBattery(
                battery(current: current, maximum: maximum)
            )
            XCTAssertNil(reading.percent)
            XCTAssertEqual(reading.isOnExternalPower, false)
        }
    }

    func testMissingOrUnknownPowerSourceState() {
        XCTAssertNil(ResourceTelemetry.interpretBattery(battery(state: nil)).isOnExternalPower)
        XCTAssertNil(ResourceTelemetry.interpretBattery(battery(state: "unknown")).isOnExternalPower)
    }

    func testNonBatteryPowerSourceIsNotMistakenForInternalBattery() {
        let reading = ResourceTelemetry.interpretBattery(
            battery(type: "UPS")
        )
        XCTAssertNil(reading.percent)
        XCTAssertNil(reading.isOnExternalPower)
    }

    func testMissingBatteryTypeIsUnknown() {
        XCTAssertNil(ResourceTelemetry.interpretBattery([:]).percent)
        XCTAssertNil(ResourceTelemetry.interpretBattery([:]).isOnExternalPower)
    }

    func testSelectionSkipsMalformedInternalBattery() {
        let reading = ResourceTelemetry.selectBattery(from: [
            battery(current: 120, maximum: 100),
            battery(current: 42, maximum: 100, state: kIOPSACPowerValue)
        ])
        XCTAssertEqual(reading.percent, 42)
        XCTAssertEqual(reading.isOnExternalPower, true)
    }

    func testSelectionIgnoresExternalPowerSources() {
        let reading = ResourceTelemetry.selectBattery(from: [
            battery(current: 99, type: "UPS"),
            battery(current: 27)
        ])
        XCTAssertEqual(reading.percent, 27)
        XCTAssertEqual(reading.isOnExternalPower, false)
    }

    func testSelectionWithNoInternalBatteryIsUnknown() {
        let reading = ResourceTelemetry.selectBattery(from: [
            battery(type: "UPS")
        ])
        XCTAssertNil(reading.percent)
        XCTAssertNil(reading.isOnExternalPower)
    }

    func testSelectionRejectsConflictingInternalBatteryReadings() {
        let reading = ResourceTelemetry.selectBattery(from: [
            battery(current: 25),
            battery(current: 75, state: kIOPSACPowerValue)
        ])
        XCTAssertNil(reading.percent)
        XCTAssertNil(reading.isOnExternalPower)
    }

    func testSelectionDoesNotPromotePartialReadings() {
        let reading = ResourceTelemetry.selectBattery(from: [
            battery(current: 50, state: nil)
        ])
        XCTAssertNil(reading.percent)
        XCTAssertNil(reading.isOnExternalPower)
    }

    func testSelectionAcceptsConsistentInternalBatteryReadings() {
        let reading = ResourceTelemetry.selectBattery(from: [
            battery(current: 50), battery(current: 50)
        ])
        XCTAssertEqual(reading.percent, 50)
        XCTAssertEqual(reading.isOnExternalPower, false)
    }

    func testSelectionIsIndependentOfSourceEnumerationOrder() {
        let valid = battery(current: 42, state: kIOPSACPowerValue)
        let malformed = battery(current: 110)
        let forward = ResourceTelemetry.selectBattery(from: [malformed, valid])
        let reversed = ResourceTelemetry.selectBattery(from: [valid, malformed])
        XCTAssertEqual(forward.percent, 42)
        XCTAssertEqual(reversed.percent, forward.percent)
        XCTAssertEqual(reversed.isOnExternalPower, forward.isOnExternalPower)

        let conflicting = battery(current: 15)
        for descriptions in [[valid, conflicting], [conflicting, valid]] {
            let result = ResourceTelemetry.selectBattery(from: descriptions)
            XCTAssertNil(result.percent)
            XCTAssertNil(result.isOnExternalPower)
        }
    }

    func testThermalMappings() {
        XCTAssertEqual(ResourceTelemetry.interpretThermal(.nominal), .nominal)
        XCTAssertEqual(ResourceTelemetry.interpretThermal(.fair), .fair)
        XCTAssertEqual(ResourceTelemetry.interpretThermal(.serious), .serious)
        XCTAssertEqual(ResourceTelemetry.interpretThermal(.critical), .critical)
    }

    func testLiveTelemetryDiagnostic() {
        let reading = ResourceTelemetry.snapshot()
        print("Watthelm live telemetry: batteryPercent=\(String(describing: reading.batteryPercent)), isOnExternalPower=\(String(describing: reading.isOnExternalPower)), thermal=\(String(describing: reading.thermal)), memory=\(String(describing: reading.memory))")
        XCTAssertNil(reading.memory, "Initial memory pressure must remain unknown")
        if let percent = reading.batteryPercent {
            XCTAssertTrue((0...100).contains(percent))
        }
    }
}
