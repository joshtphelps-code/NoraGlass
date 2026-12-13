import Foundation
import XCTest
@testable import NoraGlassCore

final class VoiceRoutingTests: XCTestCase {
    func testShortcutNameIsExactlyOneQueryValue() throws {
        for name in ["Nora", "Nora & Voice #1", "日本語 + Nora?", "Nora%26test"] {
            let url = try XCTUnwrap(VoiceRouting.shortcutURL(name: name))
            let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
            XCTAssertEqual(components.scheme, "shortcuts")
            XCTAssertEqual(components.host, "run-shortcut")
            XCTAssertEqual(components.queryItems, [URLQueryItem(name: "name", value: name)])
        }
        XCTAssertNil(VoiceRouting.shortcutURL(name: " \n"))
        XCTAssertNil(VoiceRouting.shortcutURL(name: String(repeating: "a", count: 201)))
        XCTAssertTrue(VoiceRouting.shortcutURL(name: "Nora + Voice")!.absoluteString.contains("%2B"))
    }

    func testOnlySelectedGestureRoutesToShortcut() {
        for selected in VoiceGesture.allCases {
            for received in VoiceGesture.allCases {
                XCTAssertEqual(VoiceRouting.action(mode: .shortcut, selected: selected, received: received),
                               selected == received ? .shortcut : .ignore)
            }
        }
    }

    func testUpstreamFallbackDoesNotHijackButtons() {
        for received in VoiceGesture.allCases {
            XCTAssertEqual(VoiceRouting.action(mode: .upstream, selected: .actionButton, received: received),
                           received == .assistantActivation ? .upstream : .ignore)
        }
    }

    func testDebounceUsesAcceptedTimeNotRepeats() {
        var gate = ActivationDebouncer(interval: 1.5)
        XCTAssertTrue(gate.accept(uptime: 100))
        XCTAssertFalse(gate.accept(uptime: 100.2))
        XCTAssertFalse(gate.accept(uptime: 101.4))
        XCTAssertTrue(gate.accept(uptime: 101.5))
        XCTAssertFalse(gate.accept(uptime: 100))
        XCTAssertFalse(gate.accept(uptime: .nan))
        XCTAssertFalse(gate.accept(uptime: .infinity))
    }
}
