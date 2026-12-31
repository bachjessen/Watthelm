import XCTest
@testable import ModelStatus

final class ResourcePolicyTests: XCTestCase {

    private func snapshot(
        battery: Int? = 80,
        onExternalPower: Bool? = false,
        thermal: ResourceSnapshot.Thermal? = .nominal,
        memory: ResourceSnapshot.Memory? = .normal
    ) -> ResourceSnapshot {
        ResourceSnapshot(
            batteryPercent: battery,
            isOnExternalPower: onExternalPower,
            thermal: thermal,
            memory: memory
        )
    }

    func testNormalConditions() {
        let decision = ResourcePolicy.evaluate(snapshot())
        XCTAssertEqual(decision.level, .normal)
        XCTAssertFalse(decision.incompleteTelemetry)
    }

    func testBatteryThresholds() {
        XCTAssertEqual(
            ResourcePolicy.evaluate(snapshot(battery: 30)).level,
            .normal
        )
        XCTAssertEqual(
            ResourcePolicy.evaluate(snapshot(battery: 29)).level,
            .conserve
        )
        XCTAssertEqual(
            ResourcePolicy.evaluate(snapshot(battery: 15)).level,
            .conserve
        )
        XCTAssertEqual(
            ResourcePolicy.evaluate(snapshot(battery: 14)).level,
            .restrictNewInference
        )
    }

    func testExternalPowerSuppressesBatteryRestriction() {
        // External power is not equivalent to actively charging a battery.
        let decision = ResourcePolicy.evaluate(
            snapshot(battery: 5, onExternalPower: true)
        )
        XCTAssertEqual(decision.level, .normal)
    }

    func testBatteryPowerTriggersRestriction() {
        let decision = ResourcePolicy.evaluate(
            snapshot(battery: 5, onExternalPower: false)
        )
        XCTAssertEqual(decision.level, .restrictNewInference)
    }

    func testUnknownExternalPowerDoesNotAssumeBatteryOperation() {
        let decision = ResourcePolicy.evaluate(
            snapshot(battery: 5, onExternalPower: nil)
        )
        XCTAssertEqual(decision.level, .normal)
        XCTAssertTrue(decision.incompleteTelemetry)
    }

    func testCriticalThermalPressure() {
        let decision = ResourcePolicy.evaluate(
            snapshot(thermal: .critical)
        )
        XCTAssertEqual(decision.level, .restrictNewInference)
    }

    func testSeriousThermalPressure() {
        let decision = ResourcePolicy.evaluate(
            snapshot(thermal: .serious)
        )
        XCTAssertEqual(decision.level, .conserve)
    }

    func testCriticalMemoryPressure() {
        let decision = ResourcePolicy.evaluate(
            snapshot(memory: .critical)
        )
        XCTAssertEqual(decision.level, .restrictNewInference)
    }

    func testMemoryWarning() {
        let decision = ResourcePolicy.evaluate(
            snapshot(memory: .warning)
        )
        XCTAssertEqual(decision.level, .conserve)
    }

    func testHighestSeverityWins() {
        let decision = ResourcePolicy.evaluate(
            snapshot(
                battery: 20,
                thermal: .critical,
                memory: .warning
            )
        )
        XCTAssertEqual(decision.level, .restrictNewInference)
        XCTAssertEqual(decision.reasons.count, 3)
    }

    func testUnknownTelemetryIsReported() {
        let decision = ResourcePolicy.evaluate(
            snapshot(
                battery: nil,
                onExternalPower: nil,
                thermal: nil,
                memory: nil
            )
        )
        XCTAssertTrue(decision.incompleteTelemetry)
        XCTAssertEqual(decision.level, .normal)
    }

    func testInvalidBatteryIsReported() {
        let decision = ResourcePolicy.evaluate(
            snapshot(battery: 150)
        )
        XCTAssertTrue(decision.incompleteTelemetry)
        XCTAssertEqual(decision.level, .normal)
    }
}
