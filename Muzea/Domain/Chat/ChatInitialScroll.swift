import Foundation

/// Куда прокрутить переписку при первом открытии.
///
/// Повторяет Android `UnreadAnchor`: сервер считает непрочитанными только
/// чужие сообщения, поэтому «размер минус счётчик» даёт неверную позицию —
/// в хвосте могут быть свои сообщения. Идём с конца и отсчитываем чужие.
enum ChatInitialScroll {
    enum Anchor: Equatable {
        case top
        case center
        case bottom
    }

    enum Target: Equatable {
        case message(uuid: String, anchor: Anchor)
        case bottom
    }

    /// UUID первого непрочитанного сообщения или nil, если считать нечего.
    static func firstUnreadUUID(
        messages: [ChatMessage],
        unreadCount: Int64,
        myUserUuid: String?
    ) -> String? {
        guard !messages.isEmpty, unreadCount > 0 else { return nil }
        var remaining = unreadCount
        for message in messages.reversed() {
            if let myUserUuid, message.senderUuid == myUserUuid {
                continue
            }
            remaining -= 1
            if remaining <= 0 {
                return message.messageUuid
            }
        }
        return messages.first?.messageUuid
    }

    /// Приоритет: сообщение из push → первый непрочитанный → низ чата.
    static func target(
        messages: [ChatMessage],
        unreadCount: Int64,
        myUserUuid: String?,
        initialMessageUuid: String? = nil
    ) -> Target {
        guard !messages.isEmpty else { return .bottom }

        if let initialMessageUuid {
            if messages.contains(where: { $0.messageUuid == initialMessageUuid }) {
                return .message(uuid: initialMessageUuid, anchor: .center)
            }
            // Сообщение из push не попало в первую страницу — падаем вниз,
            // как и раньше; отдельная догрузка истории здесь не нужна.
            return .bottom
        }

        if let unread = firstUnreadUUID(
            messages: messages,
            unreadCount: unreadCount,
            myUserUuid: myUserUuid
        ) {
            return .message(uuid: unread, anchor: .top)
        }
        return .bottom
    }
}
