import Foundation
import os

/// Единственный владелец обновления пары токенов.
///
/// Refresh-токен одноразовый: повторное использование отзывает всю family и
/// разлогинивает пользователя. Поэтому все параллельные 401 ждут один общий
/// запрос, а запрос, чей токен уже заменён, не делает второй refresh.
actor TokenRefresher {
    private static let logger = Logger(subsystem: "com.cyber.muzea", category: "Auth")

    private let client: HTTPClient
    private let store: TokenStore
    private var inFlight: Task<Bool, Never>?
    private var expiredHandler: (@Sendable () -> Void)?
    /// Вызывается, когда refresh не смог связаться с auth-сервером. Сессию не
    /// очищаем (токены могут ещё пригодиться), но UI должен показать ошибку,
    /// а не оставлять вкладки со спиннерами.
    private var sessionProblemHandler: (@Sendable (String) -> Void)?
    /// Последняя причина неудачи refresh — для диагностического экрана.
    private var lastFailure: String?
    /// UI мог ещё не успеть подписаться на истечение сессии, когда первый же
    /// запрос при запуске получил 401. Запоминаем событие и доставляем его
    /// обработчику, как только он появится, — иначе приложение навсегда
    /// остаётся на основном экране с 401 и спиннерами.
    private var expirationNotified = false

    init(client: HTTPClient, store: TokenStore) {
        self.client = client
        self.store = store
    }

    func setExpiredHandler(_ handler: @escaping @Sendable () -> Void) {
        expiredHandler = handler
        if expirationNotified {
            handler()
        }
    }

    func setSessionProblemHandler(_ handler: @escaping @Sendable (String) -> Void) {
        sessionProblemHandler = handler
        if let lastFailure, expirationNotified == false {
            // Сеть уже падала до подписки UI — не теряем диагностику.
            handler(lastFailure)
        }
    }

    func lastFailureDescription() -> String? {
        lastFailure
    }

    /// `failedToken` — токен, с которым ушёл запрос, получивший 401/403.
    func refresh(failedToken: String?) async -> Bool {
        // После повторного входа в том же процессе сессия снова активна:
        // следующее истечение должно снова дойти до UI.
        if let current = store.token, !current.isEmpty {
            expirationNotified = false
        }
        // Даже если Keychain временно не читается, сам факт 401 с токеном
        // означает, что сессия была.
        let hadSession = !(failedToken ?? "").isEmpty
            || !(store.token ?? "").isEmpty
            || !(store.refreshToken ?? "").isEmpty

        if let failedToken, !failedToken.isEmpty {
            // Пока запрос ждал, токен уже обновил другой запрос.
            if let current = store.token, !current.isEmpty, current != failedToken {
                return true
            }
        }
        // `failedToken == nil` означает, что запрос ушёл без Authorization:
        // Keychain не отдал токен в момент создания запроса. Даже если токен
        // уже читается, он может быть просрочен, поэтому обновляем пару, а не
        // просто повторяем запрос со старым значением.

        if let inFlight {
            return await inFlight.value
        }

        let task = Task { await self.performRefresh(hadSession: hadSession) }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }

    private func performRefresh(hadSession: Bool) async -> Bool {
        lastFailure = nil
        guard let refreshToken = store.refreshToken, !refreshToken.isEmpty else {
            Self.logger.error("refresh skipped: no refresh token in store")
            lastFailure = "missing_refresh_token"
            expire(hadSession: hadSession)
            return false
        }

        do {
            let response: AuthTokenResponse = try await client.request(
                "POST",
                "/auth/token/refresh",
                body: AuthRefreshRequest(refreshToken: refreshToken, deviceId: store.deviceId),
                authorized: false
            )
            // Сначала refresh, потом access: если процесс убьют между записями,
            // на диске останется новый refresh и старый access. Следующий 401
            // обновит пару. Обратный порядок оставил бы уже использованный
            // refresh-токен, и сервер отозвал бы всю family.
            store.refreshToken = response.refreshToken
            store.token = response.accessToken
            if let user = response.user {
                if let username = user.username { store.username = username }
                if let email = user.email { store.email = email }
            }
            expirationNotified = false
            Self.logger.info("token refresh succeeded")
            return true
        } catch let error as APIError {
            lastFailure = error.localizedDescription
            switch error {
            case .unauthorized:
                Self.logger.error("token refresh rejected: unauthorized")
                expire(hadSession: hadSession)
            case .server(let code, _) where [400, 401, 403].contains(code):
                Self.logger.error("token refresh rejected: status=\(code)")
                expire(hadSession: hadSession)
            default:
                // Сеть/5xx/разбор ответа: токены не трогаем, повторим позже.
                Self.logger.error("token refresh failed: \(error.localizedDescription, privacy: .public)")
                if hadSession {
                    sessionProblemHandler?(lastFailure ?? "unknown")
                }
            }
            return false
        } catch {
            lastFailure = error.localizedDescription
            Self.logger.error("token refresh failed: \(error.localizedDescription, privacy: .public)")
            if hadSession {
                sessionProblemHandler?(lastFailure ?? "unknown")
            }
            return false
        }
    }

    /// Очищает сессию и один раз сообщает UI. Повторные 401 после очистки не
    /// должны заново дёргать обработчик, но и потерять первое событие нельзя:
    /// если обработчик ещё не установлен, он сработает в `setExpiredHandler`.
    private func expire(hadSession: Bool) {
        store.clearSession()
        guard !expirationNotified else { return }
        expirationNotified = true
        guard hadSession else { return }
        expiredHandler?()
    }
}
