import Foundation
import XCTest
@testable import NoraNativeCore

final class AppLinksTests: XCTestCase {
    func testRejectsEmptyAndOversizedShortcutNames() {
        XCTAssertNil(AppLinks.shortcut(named: ""))
        XCTAssertNil(AppLinks.shortcut(named: " \t\n\r "))
        XCTAssertNil(AppLinks.shortcut(named: String(repeating: "a", count: 257)))
        XCTAssertNil(AppLinks.shortcut(named: String(repeating: "é", count: 129)))
    }

    func testShortcutNamesAtUTF8LimitAreAccepted() {
        XCTAssertNotNil(AppLinks.shortcut(named: String(repeating: "a", count: 256)))
        XCTAssertNotNil(AppLinks.shortcut(named: String(repeating: "é", count: 128)))
    }

    func testShortcutNameRoundTripsAsOneQueryItem() throws {
        let name = "Nora & café? + 東京 🕶️ #voice=name&input=ignored"
        let url = try XCTUnwrap(AppLinks.shortcut(named: name))
        let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))

        XCTAssertEqual(parts.scheme, "shortcuts")
        XCTAssertEqual(parts.host, "run-shortcut")
        XCTAssertNil(parts.user)
        XCTAssertNil(parts.password)
        XCTAssertNil(parts.fragment)
        let items = try XCTUnwrap(parts.queryItems)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.name, "name")
        XCTAssertEqual(items.first?.value, name)
    }
}
