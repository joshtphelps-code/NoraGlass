import Foundation
@testable import ReGlassKit
import XCTest

/// Exercises the production request/response path with an in-memory uploader. No URLSession, account data,
/// device access, keys or ownership operations are used. All response bodies are synthetic public fixtures.
final class PairingBackendHTTPTests: XCTestCase {
    private let endpoint = URL(string: "https://graph.facebook-hardware.com/pair_request")!
    private let validBody = Data(#"{"pending_ownership_receipt":" {\"fixture\":1} ","receipt_signature":"AQ=="}"#.utf8)

    private func http(_ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: endpoint, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
    }

    private func backend(data: Data, response: URLResponse, calls: Locked<Int>) -> PairingBackend {
        PairingBackend(userToken: "", universe: "ar", appToken: "") { _, _ in
            calls.withLock { $0 += 1 }
            return (data, response)
        }
    }

    private func request(_ backend: PairingBackend) async throws -> OwnershipReceipt {
        try await backend.pairRequest(certificate: [], serial: "synthetic-fixture", deviceNonce: [], appPublicKey: [])
    }

    func testRedirectAndInformationalResponsesCannotReturnAReceiptOrRetry() async {
        for status in [199, 300, 301, 302, 303, 307, 308] {
            let calls = Locked(0)
            do {
                _ = try await request(backend(data: validBody, response: http(status), calls: calls))
                XCTFail("Non-success HTTP status must not return a receipt: \(status)")
            } catch {
                XCTAssertEqual(error as? ReGlassError, .metaRejected(status: status))
            }
            XCTAssertEqual(calls.current, 1, "The original response must not trigger a retry")
        }
    }

    func testNonHTTPResponseCannotReturnAReceiptOrRetry() async {
        let calls = Locked(0)
        let response = URLResponse(url: endpoint, mimeType: "application/json", expectedContentLength: validBody.count,
                                   textEncodingName: "utf-8")
        do {
            _ = try await request(backend(data: validBody, response: response, calls: calls))
            XCTFail("A non-HTTP response must not return a receipt")
        } catch {
            XCTAssertEqual(error as? ReGlassError, .network(code: URLError.badServerResponse.rawValue))
        }
        XCTAssertEqual(calls.current, 1)
    }

    func testHTTP403AlwaysRemainsRejectedWithoutRetry() async {
        for data in [validBody, Data(#"{"error":{"code":190,"message":"synthetic-private-message"}}"#.utf8),
                     Data("<html>synthetic error</html>".utf8), Data()] {
            let calls = Locked(0)
            do {
                _ = try await request(backend(data: data, response: http(403), calls: calls))
                XCTFail("HTTP 403 must remain rejected regardless of its body")
            } catch {
                XCTAssertEqual(error as? ReGlassError, .metaRejected(status: 403))
            }
            XCTAssertEqual(calls.current, 1)
        }
    }

    func testFinalPairHTTP403RemainsRejectedWithoutRetry() async {
        let calls = Locked(0)
        let response = HTTPURLResponse(url: URL(string: "https://graph.facebook-hardware.com/pair")!,
                                       statusCode: 403, httpVersion: "HTTP/1.1", headerFields: nil)!
        let client = backend(data: Data("synthetic refusal".utf8), response: response, calls: calls)
        do {
            _ = try await client.pair(devicePendingReceipt: OwnershipReceipt(signature: [], body: []))
            XCTFail("The final pairing request must also preserve HTTP 403 as a failure")
        } catch {
            XCTAssertEqual(error as? ReGlassError, .metaRejected(status: 403))
        }
        XCTAssertEqual(calls.current, 1)
    }

    func testHTTPSuccessPreservesReceiptStringBytesAndSignature() async throws {
        let calls = Locked(0)
        let receipt = try await request(backend(data: validBody, response: http(200), calls: calls))
        XCTAssertEqual(receipt.body, Array(" {\"fixture\":1} ".utf8))
        XCTAssertEqual(receipt.signature, [1])
        XCTAssertTrue(receipt.isWellFormed)
        XCTAssertEqual(calls.current, 1)
    }

    func testHTTPSuccessStillRequiresJSONAndRequiredResponseFields() async {
        for text in ["not JSON", "[]", "{}", #"{"pending_ownership_receipt":{}}"#,
                     #"{"pending_ownership_receipt":{},"receipt_signature":[]}"#] {
            let calls = Locked(0)
            do {
                _ = try await request(backend(data: Data(text.utf8), response: http(200), calls: calls))
                XCTFail("HTTP success must not bypass response validation")
            } catch {
                guard case .protocolFailure? = error as? ReGlassError else {
                    XCTFail("Expected a protocol failure")
                    continue
                }
            }
            XCTAssertEqual(calls.current, 1)
        }
    }

    func testHTTPSuccessDoesNotBypassExistingReceiptShapeCheck() async throws {
        // OwnershipTransfer requires isWellFormed before forwarding a receipt. Preserve that independent check:
        // HTTP 2xx alone cannot make a missing signature or a non-object receipt body well formed.
        for text in [#"{"pending_ownership_receipt":{},"receipt_signature":""}"#,
                     #"{"pending_ownership_receipt":null,"receipt_signature":"AQ=="}"#,
                     #"{"pending_ownership_receipt":"not JSON","receipt_signature":"AQ=="}"#] {
            let calls = Locked(0)
            let receipt = try await request(backend(data: Data(text.utf8), response: http(200), calls: calls))
            XCTAssertFalse(receipt.isWellFormed)
            XCTAssertEqual(calls.current, 1)
        }
    }

    func testHTTP200ErrorDocumentRemainsRejectedWithoutRetry() async {
        for text in [#"{"error":{"code":190}}"#, #"{"error":null}"#] {
            let calls = Locked(0)
            do {
                _ = try await request(backend(data: Data(text.utf8), response: http(200), calls: calls))
                XCTFail("An error document must remain rejected")
            } catch {
                XCTAssertEqual(error as? ReGlassError, .metaRejected(status: 200))
            }
            XCTAssertEqual(calls.current, 1)
        }
    }
}
