import Foundation
import XCTest
@testable import NoraNativeCore

final class AppLinksTests: XCTestCase {
    func testAcceptsOwnSchemeWithOneMetaAction() throws {
        // This gate recognizes the SDK callback key. The SDK validates its value.
        let callbacks = [
            "noraglassnative://callback?metaWearablesAction=register&state=opaque",
            "NoraGlassNative://callback?metaWearablesAction=register",
            "noraglassnative://callback?metaWearablesAction",
            "noraglassnative://callback?metaWearablesAction="
        ]
        for value in callbacks {
            let callback = try XCTUnwrap(URL(string: value))
            XCTAssertTrue(AppLinks.isMetaCallback(callback), value)
        }
    }

    func testRejectsUnrelatedOrMissingActionCallbacks() throws {
        let invalidCallbacks = [
            "otherapp://callback?metaWearablesAction=register",
            "https://example.com/?metaWearablesAction=register",
            "noraglassnative://callback",
            "noraglassnative://callback?state=opaque",
            "noraglassnative://callback?MetaWearablesAction=register"
        ]

        for value in invalidCallbacks {
            let callback = try XCTUnwrap(URL(string: value))
            XCTAssertFalse(AppLinks.isMetaCallback(callback), value)
        }
    }

    func testRejectsDuplicateActionsIncludingEmptyOrEncodedDuplicates() throws {
        let invalidCallbacks = [
            "noraglassnative://callback?metaWearablesAction=register&metaWearablesAction=register",
            "noraglassnative://callback?metaWearablesAction=register&metaWearablesAction=unregister",
            "noraglassnative://callback?metaWearablesAction=register&metaWearablesAction=",
            "noraglassnative://callback?metaWearablesAction=register&%6DetaWearablesAction=unregister"
        ]

        for value in invalidCallbacks {
            let callback = try XCTUnwrap(URL(string: value))
            XCTAssertFalse(AppLinks.isMetaCallback(callback), value)
        }
    }

    func testRejectsFragmentsAndUserInfo() throws {
        let invalidCallbacks = [
            "noraglassnative://callback?metaWearablesAction=register#injected",
            "noraglassnative://callback?metaWearablesAction=register#",
            "noraglassnative://user@callback?metaWearablesAction=register",
            "noraglassnative://user:password@callback?metaWearablesAction=register"
        ]

        for value in invalidCallbacks {
            let callback = try XCTUnwrap(URL(string: value))
            XCTAssertFalse(AppLinks.isMetaCallback(callback), value)
        }
    }

    func testRejectsOversizedCallbackURL() throws {
        let callback = try XCTUnwrap(URL(string:
            "noraglassnative://callback?metaWearablesAction=register&state="
                + String(repeating: "a", count: 8193)
        ))
        XCTAssertFalse(AppLinks.isMetaCallback(callback))
    }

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
