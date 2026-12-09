import XCTest
@testable import Muzea

final class SessionStartupTests: XCTestCase {

    private func token(exp: Int) -> String {
        func base64URL(_ object: [String: Any]) -> String {
            let data = try! JSONSerialization.data(withJSONObject: object)
            return data.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        let header = base64URL(["alg": "HS256", "typ": "JWT"])
        let payload = base64URL(["sub": "user", "exp": exp])
        return "\(header).\(payload).signature"
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testWithoutRefreshTokenLogsOutEvenWithLiveAccess() {
        let access = token(exp: 1_800_000_900)
        XCTAssertEqual(
            SessionStartup.action(accessToken: access, refreshToken: nil, now: now),
            .loggedOut
        )
        XCTAssertEqual(
            SessionStartup.action(accessToken: access, refreshToken: "", now: now),
            .loggedOut
        )
    }

    func testLiveAccessTokenGoesStraightToMainUi() {
        let access = token(exp: 1_800_000_900)
        XCTAssertEqual(
            SessionStartup.action(accessToken: access, refreshToken: "refresh", now: now),
            .ready
        )
    }

    func testExpiredAccessTokenRequiresRefresh() {
        let access = token(exp: 1_799_999_000)
        XCTAssertEqual(
            SessionStartup.action(accessToken: access, refreshToken: "refresh", now: now),
            .refresh
        )
    }

    func testMissingOrMalformedAccessTokenRequiresRefresh() {
        XCTAssertEqual(
            SessionStartup.action(accessToken: nil, refreshToken: "refresh", now: now),
            .refresh
        )
        XCTAssertEqual(
            SessionStartup.action(accessToken: "not-a-jwt", refreshToken: "refresh", now: now),
            .refresh
        )
    }
}
