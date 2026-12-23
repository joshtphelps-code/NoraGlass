import Foundation
@testable import ReGlassKit
import XCTest

/// Synthetic schema validation only: no network, real Meta data, Keychain writes, or ownership operations.
final class MetaRuntimeConfigurationTests: XCTestCase {
    private let token = String(repeating: "a", count: 32)

    private func configuration(version: Int = 1, hardware: String? = nil,
                               table: String = "1 bk.action.test.First\n2 bk.action.test.Second\n") -> MetaRuntimeConfiguration {
        MetaRuntimeConfiguration(version: version, hardware: hardware ?? "HW|123456|\(token)",
                                 accountRecovery: "AR|123456|\(token)", firstRunLogin: "FRL|123456|\(token)",
                                 functionTable: table)
    }

    func testValidConfigurationAndJSONRoundTrip() throws {
        let fixture = configuration()
        XCTAssertTrue(fixture.isValid)
        let decoded = try JSONDecoder().decode(MetaRuntimeConfiguration.self, from: JSONEncoder().encode(fixture))
        XCTAssertTrue(decoded.isValid)
        XCTAssertEqual(Functions.parse(decoded.functionTable)?.byID[2], "bk.action.test.Second")
    }

    func testRejectsUnknownVersionAndInvalidTokenShape() {
        XCTAssertFalse(configuration(version: 2).isValid)
        XCTAssertFalse(configuration(hardware: "AR|123456|\(token)").isValid)
        XCTAssertFalse(configuration(hardware: "HW|123456|\(token)\n").isValid)
        XCTAssertFalse(configuration(hardware: "HW|123456|\(token)$(injected)").isValid)
    }

    func testRejectsEmptyDuplicateAndMalformedFunctionTables() {
        for table in ["", "0 bad\n", "1 one\n1 two\n", "1 one\n2 one\n", "1 contains whitespace\n"] {
            XCTAssertFalse(configuration(table: table).isValid)
        }
        XCTAssertFalse(configuration(table: "1 " + String(repeating: "a", count: 513)).isValid)
        XCTAssertNil(Functions.parse(String(repeating: "x", count: MetaRuntimeConfiguration.maximumBytes + 1)))
    }

    func testPublicImporterRejectsBadPayloadBeforeStorage() {
        XCTAssertThrowsError(try MetaClient.importConfiguration(Data("{}".utf8)))
        XCTAssertThrowsError(try MetaClient.importConfiguration(Data(repeating: 32, count: MetaRuntimeConfiguration.maximumBytes + 1)))
    }
}
