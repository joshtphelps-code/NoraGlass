import Foundation
@testable import ReGlassKit
import XCTest

/// Synthetic response filtering only: no HTTP requests, account data, keys or ownership operations.
final class PairingFailureDiagnosticTests: XCTestCase {
    private func suffix(_ json: String) -> String {
        PairingFailureDiagnostic.suffix(for: Data(json.utf8))
    }

    func testOnlyNumericErrorFieldsSurviveSensitiveResponse() {
        let json = #"{"error":{"code":190,"error_subcode":12345,"message":"private-message","type":"private-type","fbtrace_id":"private-trace","access_token":"private-token"},"receipt":"private-receipt","user_id":"private-user"}"#
        let result = suffix(json)
        XCTAssertEqual(result, " metaCode=190 metaSubcode=12345")
        XCTAssertFalse(result.contains("private"))
    }

    func testEachFieldIsIndependentlyOptional() {
        XCTAssertEqual(suffix(#"{"error":{"code":190,"error_subcode":"private"}}"#), " metaCode=190")
        XCTAssertEqual(suffix(#"{"error":{"code":false,"error_subcode":12345}}"#), " metaSubcode=12345")
        XCTAssertEqual(suffix(#"{"error":{"error_subcode":0}}"#), " metaSubcode=0")
    }

    func testRejectsInvalidTypesAndRanges() {
        for value in [#""190""#, "true", "false", "null", "1.5", "-1", "2147483648", "1e100", "{}", "[]"] {
            XCTAssertEqual(suffix("{\"error\":{\"code\":\(value),\"error_subcode\":\(value)}}"), "", value)
        }
    }

    func testOnlyNestedErrorFieldsAreRead() {
        for json in [#"{"code":190}"#, #"{"other":{"code":190}}"#, #"{"error":"private"}"#,
                     #"{"error":[{"code":190}]}"#, #"[{"error":{"code":190}}]"#] {
            XCTAssertEqual(suffix(json), "")
        }
    }

    func testMalformedAndNonJSONBodiesAreIgnored() {
        for json in ["", "<html>private</html>", #"{"error":{"code":123abc}}"#,
                     #"{"error":{"code":190}} trailing"#, #"{"error":{"code":190}"#] {
            XCTAssertEqual(suffix(json), "")
        }
    }

    func testBoundaryCodesAndSizeLimit() {
        let json = #"{"error":{"code":0,"error_subcode":2147483647}}"#
        XCTAssertEqual(suffix(json), " metaCode=0 metaSubcode=2147483647")
        let atLimit = json + String(repeating: " ", count: PairingFailureDiagnostic.maximumBytes - json.utf8.count)
        XCTAssertEqual(suffix(atLimit), " metaCode=0 metaSubcode=2147483647")
        XCTAssertEqual(suffix(atLimit + " "), "")
    }

    func testResponseKindsAreFixedAndBoundedWithoutReturningContents() {
        let examples: [(String, PairingFailureDiagnostic.ResponseKind)] = [
            ("", .empty), (" ", .nonJSON), ("<html>synthetic-private</html>", .nonJSON),
            (#"{"error":{"message":"synthetic-private"}}"#, .jsonObjectError),
            (#"{"error":null}"#, .jsonObjectError), (#"{"error":"synthetic-private"}"#, .jsonObjectError),
            (#"{"message":"synthetic-private"}"#, .jsonObject), ("[]", .jsonArray),
            (#""synthetic-private""#, .jsonScalar), ("true", .jsonScalar), ("null", .jsonScalar),
            ("123", .jsonScalar), (#"{"error":{}"#, .nonJSON)
        ]
        for (text, expected) in examples {
            XCTAssertEqual(PairingFailureDiagnostic.responseKind(for: Data(text.utf8)), expected)
            XCTAssertFalse(PairingFailureDiagnostic.failureSuffix(for: Data(text.utf8)).contains("synthetic-private"))
        }
        let atLimit = "{}" + String(repeating: " ", count: PairingFailureDiagnostic.maximumBytes - 2)
        XCTAssertEqual(PairingFailureDiagnostic.responseKind(for: Data(atLimit.utf8)), .jsonObject)
        XCTAssertEqual(PairingFailureDiagnostic.responseKind(for: Data((atLimit + " ").utf8)), .oversize)
        XCTAssertEqual(PairingFailureDiagnostic.failureSuffix(for: Data((atLimit + " ").utf8)), " responseKind=oversize")
    }

    func testFailureSuffixPreservesNumericPrefixAndAddsOnlyFixedCategory() {
        let data = Data(#"{"error":{"code":190,"error_subcode":12345,"message":"synthetic-private","fbtrace_id":"synthetic-private"}}"#.utf8)
        XCTAssertEqual(PairingFailureDiagnostic.suffix(for: data), " metaCode=190 metaSubcode=12345")
        XCTAssertEqual(PairingFailureDiagnostic.failureSuffix(for: data),
                       " metaCode=190 metaSubcode=12345 responseKind=jsonObjectError")
        XCTAssertEqual(PairingFailureDiagnostic.failureSuffix(for: Data()), " responseKind=empty")
        XCTAssertEqual(PairingFailureDiagnostic.failureSuffix(for: Data("[]".utf8)), " responseKind=jsonArray")
    }
}
