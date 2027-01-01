import XCTest
@testable import CloudCore

final class CloudCoreTests: XCTestCase {
    func testCookieHeaderPreservesSignedValues() throws {
        let value = "session=abc==; session.sig=xyz; other=a=b"
        XCTAssertEqual(try CloudSession(cookieHeader: value).cookieHeader, value)
    }
    func testRejectsHeaderInjectionAndMalformedCookies() {
        for value in ["", "token", "session=x\r\nHost: evil.test", "a=x;", "bad name=x"] {
            XCTAssertThrowsError(try CloudSession(cookieHeader: value))
        }
    }
    func testEndpointCannotChangeOrigin() throws {
        let url = try CloudEndpoint.signaling(deviceID: "abc&other=1#fragment")
        XCTAssertEqual(url.host, "api.jetkvm.com")
        XCTAssertEqual(url.scheme, "wss")
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.count, 1)
    }
    func testICEAcceptsServerAndURLVariants() throws {
        for json in [
            #"{"iceServers":{"urls":"turn:relay.example:3478","username":"u","credential":"c"}}"#,
            #"{"iceServers":[{"urls":["stun:stun.example:3478","turns:relay.example:443"]}]}"#
        ] {
            let value = try JSONDecoder().decode(CloudICEConfiguration.self, from: Data(json.utf8))
            XCTAssertEqual(value.iceServers.count, 1)
        }
    }
    func testRejectsInvalidICE() {
        for json in [#"{"iceServers":[]}"#, #"{"iceServers":{"urls":"https://example.com"}}"#] {
            XCTAssertThrowsError(try JSONDecoder().decode(CloudICEConfiguration.self, from: Data(json.utf8)))
        }
    }
}

final class RetryPolicyTests: XCTestCase {
    func testFiniteBackoffAndExhaustion() {
        var policy = RetryPolicy()
        XCTAssertEqual(policy.nextDelay(), 2)
        XCTAssertEqual(policy.nextDelay(), 5)
        XCTAssertEqual(policy.nextDelay(), 10)
        XCTAssertNil(policy.nextDelay())
        XCTAssertNil(policy.nextDelay())
        XCTAssertEqual(policy.attempts, 3)
    }
    func testSuccessResetsRecoveryBudget() {
        var policy = RetryPolicy()
        _ = policy.nextDelay()
        policy.reset()
        XCTAssertEqual(policy.attempts, 0)
        XCTAssertEqual(policy.nextDelay(), 2)
    }
}
