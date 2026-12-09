import Foundation

/// Что делать с сохранённой сессией при запуске приложения.
///
/// Главное правило: основной интерфейс нельзя показывать с просроченным
/// access-токеном. Иначе все запросы получают 401, а если сервер авторизации
/// недоступен, обновить пару не получается — пользователь навсегда остаётся
/// на экране со спиннером.
enum SessionStartupAction: Equatable {
    /// Сессии нет — показать вход.
    case loggedOut
    /// Access-токен ещё жив — можно сразу показывать основной интерфейс.
    case ready
    /// Нужно обновить пару до показа основного интерфейса.
    case refresh
}

enum SessionStartup {
    static func action(
        accessToken: String?,
        refreshToken: String?,
        now: Date = Date(),
        leeway: TimeInterval = 30
    ) -> SessionStartupAction {
        guard let refreshToken, !refreshToken.isEmpty else {
            // Без refresh сессию не восстановить: даже живой access истечёт,
            // а повторный вход потребуется в любом случае.
            return .loggedOut
        }
        guard let accessToken, !accessToken.isEmpty else {
            return .refresh
        }
        return JWT.isExpired(accessToken, now: now, leeway: leeway) ? .refresh : .ready
    }
}
