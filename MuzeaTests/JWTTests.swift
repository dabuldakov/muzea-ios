import XCTest
@testable import Muzea

final class JWTTests: XCTestCase {

    private func base64URL(_ object: [String: Any]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: object)
        return data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func token(sub: String) -> String {
        let header = base64URL(["alg": "HS256", "typ": "JWT"])
        let payload = base64URL(["sub": sub, "iat": "1"])
        return "\(header).\(payload).signature"
    }

    private func token(exp: Int) -> String {
        let header = base64URL(["alg": "HS256", "typ": "JWT"])
        let payload = base64URL(["sub": "user", "exp": exp])
        return "\(header).\(payload).signature"
    }

    func testExtractsSubject() {
        XCTAssertEqual(JWT.subject(from: token(sub: "user-123")), "user-123")
    }

    func testNilTokenReturnsNil() {
        XCTAssertNil(JWT.subject(from: nil))
    }

    func testMalformedTokensReturnNil() {
        XCTAssertNil(JWT.subject(from: "not-a-jwt"))
        XCTAssertNil(JWT.subject(from: "only.two"))
        XCTAssertNil(JWT.subject(from: "a.!!!.c"))
    }

    func testPayloadWithoutSubjectReturnsNil() {
        let header = base64URL(["alg": "HS256"])
        let payload = base64URL(["iat": "1"])
        XCTAssertNil(JWT.subject(from: "\(header).\(payload).sig"))
    }

    func testExpirationDate() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let value = token(exp: 1_800_000_900)
        XCTAssertEqual(JWT.expirationDate(from: value), Date(timeIntervalSince1970: 1_800_000_900))
        XCTAssertFalse(JWT.isExpired(value, now: now, leeway: 0))
        XCTAssertTrue(JWT.isExpired(value, now: now.addingTimeInterval(901), leeway: 0))
    }

    func testTokenWithoutExpirationIsExpired() {
        XCTAssertTrue(JWT.isExpired(token(sub: "user")))
        XCTAssertTrue(JWT.isExpired(nil))
        XCTAssertTrue(JWT.isExpired("not-a-jwt"))
    }

    func testExpirationLeewayTreatsSoonExpiringTokenAsExpired() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let value = token(exp: 1_800_000_020)
        XCTAssertTrue(JWT.isExpired(value, now: now, leeway: 30))
        XCTAssertFalse(JWT.isExpired(value, now: now, leeway: 0))
    }
}