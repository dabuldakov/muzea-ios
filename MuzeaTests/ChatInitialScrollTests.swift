import XCTest
@testable import Muzea

final class ChatInitialScrollTests: XCTestCase {
    private func messages() -> [ChatMessage] {
        [
            TestData.message("m1", sender: "other"),
            TestData.message("m2", sender: "other"),
            TestData.message("m3", sender: "me"),
            TestData.message("m4", sender: "other")
        ]
    }

    func testFirstUnreadSkipsOwnMessagesAtTail() {
        XCTAssertEqual(
            ChatInitialScroll.firstUnreadUUID(
                messages: messages(),
                unreadCount: 2,
                myUserUuid: "me"
            ),
            "m2"
        )
    }

    func testNoUnreadReturnsNil() {
        XCTAssertNil(
            ChatInitialScroll.firstUnreadUUID(
                messages: messages(),
                unreadCount: 0,
                myUserUuid: "me"
            )
        )
    }

    func testUnreadCountLargerThanIncomingFallsBackToFirstMessage() {
        XCTAssertEqual(
            ChatInitialScroll.firstUnreadUUID(
                messages: messages(),
                unreadCount: 99,
                myUserUuid: "me"
            ),
            "m1"
        )
    }

    func testWithoutOwnUuidAllTailMessagesCountAsUnread() {
        XCTAssertEqual(
            ChatInitialScroll.firstUnreadUUID(
                messages: messages(),
                unreadCount: 2,
                myUserUuid: nil
            ),
            "m3"
        )
    }

    func testTargetUsesFirstUnreadOverBottom() {
        XCTAssertEqual(
            ChatInitialScroll.target(
                messages: messages(),
                unreadCount: 1,
                myUserUuid: "me"
            ),
            .message(uuid: "m4", anchor: .top)
        )
    }

    func testTargetUsesBottomWithoutUnread() {
        XCTAssertEqual(
            ChatInitialScroll.target(
                messages: messages(),
                unreadCount: 0,
                myUserUuid: "me"
            ),
            .bottom
        )
    }

    func testPushMessageWinsOverUnread() {
        XCTAssertEqual(
            ChatInitialScroll.target(
                messages: messages(),
                unreadCount: 1,
                myUserUuid: "me",
                initialMessageUuid: "m1"
            ),
            .message(uuid: "m1", anchor: .center)
        )
    }

    func testMissingPushMessageFallsBackToBottom() {
        XCTAssertEqual(
            ChatInitialScroll.target(
                messages: messages(),
                unreadCount: 1,
                myUserUuid: "me",
                initialMessageUuid: "missing"
            ),
            .bottom
        )
    }

    func testAllOwnMessagesFallBackToFirstMessage() {
        let own = [
            TestData.message("own-1", sender: "me"),
            TestData.message("own-2", sender: "me")
        ]
        XCTAssertEqual(
            ChatInitialScroll.firstUnreadUUID(
                messages: own,
                unreadCount: 2,
                myUserUuid: "me"
            ),
            "own-1"
        )
    }

    func testPushMessageWorksWithoutUnread() {
        XCTAssertEqual(
            ChatInitialScroll.target(
                messages: messages(),
                unreadCount: 0,
                myUserUuid: "me",
                initialMessageUuid: "m2"
            ),
            .message(uuid: "m2", anchor: .center)
        )
    }

    func testEmptyConversationTargetsBottom() {
        XCTAssertEqual(
            ChatInitialScroll.target(
                messages: [],
                unreadCount: 3,
                myUserUuid: "me"
            ),
            .bottom
        )
    }
}
