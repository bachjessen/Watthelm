import Foundation
import XCTest
@testable import ModelStatus

final class ResourceObservationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func observation(battery: Int? = 80, external: Bool? = false,
                             thermal: ResourceSnapshot.Thermal? = .nominal,
                             memory: ResourceSnapshot.Memory? = nil,
                             age: TimeInterval = 0) -> ResourceObservation {
        ResourceObservation(snapshot: ResourceSnapshot(batteryPercent: battery,
            isOnExternalPower: external, thermal: thermal, memory: memory),
            sampledAt: now.addingTimeInterval(-age))
    }

    func testNormalButIncompleteTelemetry() {
        let lines = ResourceObservationFormat.lines(observation(), now: now)
        XCTAssertEqual(lines[0], "Battery: 80% (Battery Power)")
        XCTAssertEqual(lines[1], "Thermal: Nominal")
        XCTAssertEqual(lines[2], "Memory pressure: Unknown")
        XCTAssertEqual(lines[4], "Normal operation (incomplete telemetry)")
    }

    func testLowBatteryAndSeriousThermalBothExplainConservation() {
        let lines = ResourceObservationFormat.lines(observation(battery: 24, thermal: .serious), now: now)
        XCTAssertEqual(lines[4], "Conserve resources")
        XCTAssertTrue(lines.contains("Battery below 30%"))
        XCTAssertTrue(lines.contains("Serious thermal pressure"))
    }

    func testCriticalBatteryAndThermal() {
        let lines = ResourceObservationFormat.lines(observation(battery: 14, thermal: .critical), now: now)
        XCTAssertEqual(lines[4], "Restrict new inference")
        XCTAssertTrue(lines.contains("Battery below 15%"))
        XCTAssertTrue(lines.contains("Critical thermal pressure"))
    }

    func testExternalPowerSuppressesBatteryReason() {
        let lines = ResourceObservationFormat.lines(observation(battery: 5, external: true), now: now)
        XCTAssertEqual(lines[0], "Battery: 5% (External Power)")
        XCTAssertEqual(lines[4], "Normal operation (incomplete telemetry)")
        XCTAssertFalse(lines.contains("Battery below 15%"))
    }

    func testMissingReadingsAreExplicit() {
        let lines = ResourceObservationFormat.lines(observation(battery: nil, external: nil, thermal: nil), now: now)
        XCTAssertEqual(lines[0], "Battery: Unknown")
        XCTAssertEqual(lines[1], "Thermal: Unknown")
        XCTAssertEqual(lines[2], "Memory pressure: Unknown")
        XCTAssertEqual(ResourceObservationFormat.lines(nil, now: now)[4], "Unknown (awaiting telemetry)")
    }

    func testStaleAndFutureReadingsNeverAppearCurrent() {
        let fresh = observation(age: 30)
        XCTAssertTrue(fresh.isFresh(at: now))
        let stale = observation(age: 31)
        XCTAssertFalse(stale.isFresh(at: now))
        XCTAssertEqual(ResourceObservationFormat.lines(stale, now: now)[4], "Unknown (stale telemetry)")
        XCTAssertEqual(ResourceObservationFormat.lines(stale, now: now)[0], "Battery: Unknown (stale)")
        XCTAssertFalse(observation(age: -1).isFresh(at: now))
    }

    func testFutureTimestampDisplaysUnknownInsteadOfCurrentConditions() {
        let future = observation(battery: 5, thermal: .critical, age: -1)
        let lines = ResourceObservationFormat.lines(future, now: now)
        XCTAssertEqual(lines[0], "Battery: Unknown (stale)")
        XCTAssertEqual(lines[1], "Thermal: Unknown (stale)")
        XCTAssertEqual(lines[4], "Unknown (stale telemetry)")
        XCTAssertFalse(lines.contains("Battery below 15%"))
        XCTAssertFalse(lines.contains("Critical thermal pressure"))
    }

    func testStaleCriticalObservationDoesNotDisplayOldRestriction() {
        let stale = observation(battery: 5, thermal: .critical, age: 31)
        let lines = ResourceObservationFormat.lines(stale, now: now)
        XCTAssertEqual(lines[4], "Unknown (stale telemetry)")
        XCTAssertFalse(lines.contains("Restrict new inference"))
        XCTAssertFalse(lines.contains("Battery below 15%"))
    }

    /// Suspends collection until the test explicitly completes it. The start
    /// handshake removes scheduler timing assumptions from the tests.
    private actor CollectionGate {
        private var started = false
        private var startWaiter: CheckedContinuation<Void, Never>?
        private var resultWaiter: CheckedContinuation<ResourceObservation?, Never>?
        private var completed = false
        private var completionWaiter: CheckedContinuation<Void, Never>?

        func collect() async -> ResourceObservation? {
            return await withCheckedContinuation { continuation in
                resultWaiter = continuation
                started = true
                startWaiter?.resume()
                startWaiter = nil
            }
        }

        func waitUntilStarted() async {
            if started { return }
            await withCheckedContinuation { continuation in
                startWaiter = continuation
            }
        }

        func finish(_ observation: ResourceObservation?) {
            resultWaiter?.resume(returning: observation)
            resultWaiter = nil
        }

        func acknowledgeCompletion() {
            completed = true
            completionWaiter?.resume()
            completionWaiter = nil
        }

        func waitUntilCompleted() async {
            if completed { return }
            await withCheckedContinuation { continuation in
                completionWaiter = continuation
            }
        }
    }

    @MainActor
    func testCancellationDuringCollectionDoesNotPublish() async {
        let delegate = AppDelegate()
        let gate = CollectionGate()
        delegate.resourceObservationCollector = { await gate.collect() }
        delegate.resourceSampleDidComplete = { Task { await gate.acknowledgeCompletion() } }
        delegate.refreshResourceObservation(force: true)
        await gate.waitUntilStarted()
        XCTAssertTrue(delegate.isResourceSampleInFlight)

        // Invalidation cancels the active request and starts a replacement.
        let replacement = CollectionGate()
        delegate.resourceObservationCollector = { await replacement.collect() }
        delegate.resourceSampleDidComplete = { Task { await replacement.acknowledgeCompletion() } }
        delegate.invalidateResourceObservation()
        await replacement.waitUntilStarted()
        XCTAssertTrue(delegate.isResourceSampleInFlight)
        XCTAssertNil(delegate.resourceObservation)

        await gate.finish(observation(battery: 5))
        await gate.waitUntilCompleted()
        XCTAssertNil(delegate.resourceObservation)
        XCTAssertTrue(delegate.isResourceSampleInFlight, "Cancelled A must not clear active replacement B")
        await replacement.finish(nil)
        await replacement.waitUntilCompleted()
        XCTAssertNil(delegate.resourceObservation)
        XCTAssertFalse(delegate.isResourceSampleInFlight)
    }

    @MainActor
    func testOlderCompletionCannotOverwriteOrClearNewerRequest() async {
        let delegate = AppDelegate()
        let oldGate = CollectionGate()
        delegate.resourceObservationCollector = { await oldGate.collect() }
        delegate.resourceSampleDidComplete = { Task { await oldGate.acknowledgeCompletion() } }
        delegate.refreshResourceObservation(force: true)
        await oldGate.waitUntilStarted()

        let newGate = CollectionGate()
        delegate.resourceObservationCollector = { await newGate.collect() }
        delegate.resourceSampleDidComplete = { Task { await newGate.acknowledgeCompletion() } }
        delegate.invalidateResourceObservation()
        await newGate.waitUntilStarted()
        XCTAssertTrue(delegate.isResourceSampleInFlight)

        let newer = observation(battery: 82)
        await newGate.finish(newer)
        await newGate.waitUntilCompleted()
        XCTAssertEqual(delegate.resourceObservation, newer)
        XCTAssertFalse(delegate.isResourceSampleInFlight)

        // A finishes after B has published; wait for A's actual completion
        // path before checking that the newer observation remains intact.
        await oldGate.finish(observation(battery: 4, thermal: .critical))
        await oldGate.waitUntilCompleted()
        XCTAssertEqual(delegate.resourceObservation, newer)
        XCTAssertFalse(delegate.isResourceSampleInFlight)
    }

    func testCriticalMemoryReasonCanBeDisplayedWithoutInventingMemoryTelemetry() {
        let lines = ResourceObservationFormat.lines(observation(memory: .critical), now: now)
        XCTAssertEqual(lines[2], "Memory pressure: Critical")
        XCTAssertTrue(lines.contains("Critical memory pressure"))
    }
}
