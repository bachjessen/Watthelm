import Foundation
import XCTest
@testable import ModelStatus

final class WatthelmIdentityTests: XCTestCase {
    private let expectedID = "dk.bachjessen.Watthelm"

    func testBundleIdentifierNamespace() {
        XCTAssertEqual(ConfigManager.bundleIdentifier, expectedID)
        XCTAssertNotEqual(
            ConfigManager.bundleIdentifier,
            "com.lucasmullikin.ModelStatus"
        )
    }

    func testIndependentConfigurationFilename() {
        let filename = ConfigManager.bundleIdentifier + ".json"
        XCTAssertEqual(filename, "dk.bachjessen.Watthelm.json")
        XCTAssertNotEqual(
            filename,
            "com.lucasmullikin.ModelStatus.json"
        )
    }

    func testAuthenticationServiceNamespace() {
        XCTAssertEqual(
            ConfigManager.bundleIdentifier + ".auth",
            "dk.bachjessen.Watthelm.auth"
        )
    }

    func testOriginalDefaultRemainsEmpty() {
        XCTAssertTrue(AppConfig.default.instances.isEmpty)
    }
}
