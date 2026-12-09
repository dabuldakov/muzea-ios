import Foundation
import SwiftUI
import UserNotifications

/// Ручной DI-контейнер (аналог Hilt-модулей на Android): собирает сетевые
/// клиенты, SRP-репозитории, кэши и use-cases и раздаёт их экранам.
///
/// Зависимости объявлены протоколами, поэтому ViewModel-и легко подменяются в
/// тестах и не знают о конкретных реализациях.
@MainActor
final class AppContainer: ObservableObject {
    let tokenStore: TokenStore
    let consentManager: ConsentManager

    let authRepository: AuthRepositoryProtocol
    let userRepository: UserRepository
    let newsRepository: NewsRepository
    let newsLikeStore: NewsLikeStore
    let videoRepository: VideoRepository
    let contentReportRepository: ContentReportRepository
    let appUpdateRepository: AppUpdateRepository
    let cacheManager: CacheManager
    let networkMonitor: NetworkMonitor
    let videoDiskCache: VideoDiskCache
    let videoPlaybackManager: VideoPlaybackManager
    let chatRepository: ChatRepository
    let messageRepository: MessageRepository
    let messageActionsRepository: MessageActionsRepository
    let attachmentRepository: AttachmentRepository
    let gifRepository: GifRepository
    let messageReactionRepository: MessageReactionRepository
    let messageReceiptRepository: MessageReceiptRepository
    let messageStatusRepository: MessageStatusRepository
    let moderationRepository: ModerationRepository
    let chatDraftStore: ChatDraftStore
    let reactionHistoryStore: ReactionHistoryStore
    let chatOutboxStore: ChatOutboxStore
    let pendingAttachmentStore: PendingAttachmentStore
    let chatConversationServices: ChatConversationServices
    let contactRepository: ContactRepository
    let avatarRepository: AvatarRepository
    let chatSessionRepository: ChatSessionRepository
    let openPrivateChat: OpenPrivateChatUseCase

    private let chatListCache: ChatListCache
    private let chatMessagesCache: ChatMessagesCache
    private let privateChatCache: PrivateChatCache
    private let videoListCache: VideoListCache
    private var badgeRefreshTask: Task<Void, Never>?

    /// Держим координатор refresh живым: обработчики 401 ссылаются на него.
    private let tokenRefresher: TokenRefresher

    @Published var isLoggedIn: Bool
    @Published var isConsentAccepted: Bool
    @Published private(set) var sessionPhase: SessionPhase = .ready

    init() {
        #if DEBUG
        let screenshotSession = ScreenshotBootstrap.session
        // Неподписанная Debug-сборка в симуляторе может не иметь доступа к
        // Keychain, поэтому для скриншотов держим токен в памяти процесса.
        let store = TokenStore(
            tokens: screenshotSession == nil ? KeychainTokenStore() : InMemoryTokenStore()
        )
        #else
        let store = TokenStore()
        #endif
        tokenStore = store
        RemoteImageCache.shared.authTokenProvider = { [store] in store.token }
        let consent = ConsentManager()
        consentManager = consent

        #if DEBUG
        if let screenshotSession {
            ScreenshotBootstrap.apply(screenshotSession, store: store, consent: consent)
        }
        #endif

        let api = API(tokenStore: store)

        let authImpl = AuthRepositoryImpl(client: api.auth, store: store)
        authRepository = authImpl
        userRepository = UserRepositoryImpl(client: api.makeup)
        let news = NewsRepositoryImpl(client: api.makeup)
        newsRepository = news
        newsLikeStore = NewsLikeStore(repository: news)
        contentReportRepository = ContentReportRepositoryImpl(client: api.makeup)
        appUpdateRepository = AppUpdateRepository()

        let diskCache = VideoDiskCache()
        videoDiskCache = diskCache
        let cacheDirectories: [URL] = [
            FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
            FileManager.default.temporaryDirectory.appendingPathComponent("attachment-cache"),
            diskCache.directory
        ].compactMap { $0 }
        cacheManager = CacheManager(
            directories: cacheDirectories,
            clearActions: [
                { await GifCache.shared.clearAll() },
                { RemoteImageCache.shared.clear() }
            ]
        )
        let monitor = NetworkMonitor()
        networkMonitor = monitor
        videoPlaybackManager = VideoPlaybackManager(
            tokenProvider: { [store] in store.token },
            networkMonitor: monitor,
            cache: diskCache
        )

        let videoCache = VideoListCache()
        videoListCache = videoCache
        videoRepository = VideoRepositoryImpl(client: api.makeup, cache: videoCache)

        let chatAuth = ChatAuthManager(client: api.chat, store: store)
        let authorization = ChatAuthorization(client: api.chat, auth: chatAuth)

        ErrorReporter.shared.configure(
            uploader: { [authorization] request in
                do {
                    let _: ErrorReportResponse = try await authorization.authorized {
                        try await authorization.client.request(
                            "POST",
                            "/api/telemetry/errors",
                            body: request
                        )
                    }
                    return true
                } catch {
                    return false
                }
            },
            userIdProvider: { [store] in store.chatUserUuid }
        )
        ErrorReporter.shared.install()
        ErrorReporter.shared.uploadPending()

        let listCache = ChatListCache()
        chatListCache = listCache
        let messagesCache = ChatMessagesCache()
        chatMessagesCache = messagesCache
        let privateCache = PrivateChatCache()
        privateChatCache = privateCache

        let chats = ChatRepositoryImpl(auth: authorization, listCache: listCache, privateCache: privateCache)
        chatRepository = chats
        let messages = MessageRepositoryImpl(auth: authorization, cache: messagesCache)
        messageRepository = messages
        let actions = MessageActionsRepositoryImpl(auth: authorization)
        messageActionsRepository = actions
        let attachments = AttachmentRepositoryImpl(auth: authorization)
        attachmentRepository = attachments
        gifRepository = KlipyGifRepository(auth: authorization)
        let reactions = MessageReactionRepositoryImpl(auth: authorization)
        messageReactionRepository = reactions
        let receipts = MessageReceiptRepositoryImpl(auth: authorization)
        messageReceiptRepository = receipts
        let statuses = MessageStatusRepositoryImpl(auth: authorization)
        messageStatusRepository = statuses
        let moderation = ModerationRepositoryImpl(auth: authorization)
        moderationRepository = moderation
        let drafts = UserDefaultsChatDraftStore()
        chatDraftStore = drafts
        let reactionHistory = UserDefaultsReactionHistoryStore()
        reactionHistoryStore = reactionHistory
        let outbox = FileChatOutboxStore()
        chatOutboxStore = outbox
        let pendingAttachments = FilePendingAttachmentStore()
        pendingAttachmentStore = pendingAttachments
        chatConversationServices = ChatConversationServices(
            messages: messages,
            actions: actions,
            attachments: attachments,
            reactions: reactions,
            receipts: receipts,
            statuses: statuses,
            moderation: moderation,
            drafts: drafts,
            reactionHistory: reactionHistory,
            outbox: outbox,
            pendingAttachments: pendingAttachments,
            chats: chats
        )
        contactRepository = ContactRepositoryImpl(auth: authorization)
        avatarRepository = AvatarRepositoryImpl(auth: authorization)
        chatSessionRepository = ChatSessionRepositoryImpl(auth: authorization)
        openPrivateChat = OpenPrivateChatUseCase(repository: chats)

        // Единый refresh-координатор: одноразовый refresh-токен нельзя дёргать
        // параллельно, иначе сервер отзовёт family.
        //
        // Отдельный клиент без `unauthorizedHandler`: сам `/auth/token/refresh`
        // не должен рекурсивно пытаться обновить себя.
        let refreshClient = HTTPClient(
            baseURL: Config.authBaseURL,
            tokenProvider: { store.token },
            requestTimeout: 15,
            resourceTimeout: 30
        )
        let refresher = TokenRefresher(client: refreshClient, store: store)
        tokenRefresher = refresher
        api.auth.unauthorizedHandler = { [weak refresher] failedToken in
            await refresher?.refresh(failedToken: failedToken) ?? false
        }
        api.makeup.unauthorizedHandler = { [weak refresher] failedToken in
            await refresher?.refresh(failedToken: failedToken) ?? false
        }
        api.chat.unauthorizedHandler = { [weak refresher] failedToken in
            await refresher?.refresh(failedToken: failedToken) ?? false
        }
        // makeup отвечает 403 на отсутствующий/просроченный токен.
        api.makeup.treatsForbiddenAsUnauthorized = true

        isLoggedIn = false
        isConsentAccepted = consent.isAccepted

        PushManager.shared.onToken = { [weak self] token in
            store.fcmToken = token
            store.registeredFcmToken = nil
            guard let self else { return }
            Task { @MainActor in
                guard self.sessionPhase == .ready, self.isLoggedIn else { return }
                await chatAuth.ensureAuthenticated()
            }
        }
        PushManager.shared.flushIfNeeded()

        Task { [weak self] in
            await refresher.setExpiredHandler { [weak self] in
                Task { @MainActor in
                    self?.clearLocalSession()
                }
            }
            await refresher.setSessionProblemHandler { [weak self] detail in
                Task { @MainActor in
                    self?.presentSessionProblem(detail)
                }
            }
        }

        startSession()
    }

    /// Проверяет сохранённую сессию до показа основного интерфейса.
    private func startSession() {
        switch SessionStartup.action(
            accessToken: tokenStore.token,
            refreshToken: tokenStore.refreshToken
        ) {
        case .loggedOut:
            isLoggedIn = false
            sessionPhase = .ready
        case .ready:
            isLoggedIn = true
            sessionPhase = .ready
        case .refresh:
            isLoggedIn = false
            sessionPhase = .checking
            Task { [weak self] in
                await self?.finishStartupRefresh()
            }
        }
    }

    /// Повторная проверка с экрана ошибки подключения. Всегда обновляем пару:
    /// прошлый 401 уже показал, что текущему access-токену доверять нельзя.
    func retrySession() {
        guard sessionPhase != .checking else { return }
        guard let refresh = tokenStore.refreshToken, !refresh.isEmpty else {
            startSession()
            return
        }
        isLoggedIn = false
        sessionPhase = .checking
        Task { [weak self] in
            await self?.finishStartupRefresh()
        }
    }

    private func finishStartupRefresh() async {
        let failedToken = tokenStore.token
        let ok = await tokenRefresher.refresh(failedToken: failedToken)
        // Пока шёл refresh, пользователь мог войти заново: не перетираем
        // новую сессию результатом старой проверки.
        guard sessionPhase == .checking else { return }

        if ok,
           !(tokenStore.token ?? "").isEmpty,
           !(tokenStore.refreshToken ?? "").isEmpty {
            isLoggedIn = true
            sessionPhase = .ready
            updateBadge()
            return
        }

        if (tokenStore.token ?? "").isEmpty && (tokenStore.refreshToken ?? "").isEmpty {
            isLoggedIn = false
            sessionPhase = .ready
            return
        }

        let detail = await tokenRefresher.lastFailureDescription() ?? "unknown"
        isLoggedIn = false
        sessionPhase = .unavailable(detail)
    }

    /// Refresh получил 401, но auth-сервер недоступен. Не оставляем вкладки
    /// с вечными спиннерами: показываем экран с повтором и выходом.
    private func presentSessionProblem(_ detail: String) {
        guard isLoggedIn || sessionPhase == .checking else { return }
        isLoggedIn = false
        sessionPhase = .unavailable(detail)
    }

    /// UUID текущего пользователя на chat-сервере.
    ///
    /// Это не `sub` access-токена: токен принадлежит IdP, а chat-пользователь
    /// провижинится отдельно, и его UUID сохраняется в `TokenStore.chatUserUuid`.
    /// Именно с ним сравнивается `senderUuid` сообщений (аналог Android
    /// `TokenChatUserIdentity`).
    var myUserUuid: String? {
        guard let uuid = tokenStore.chatUserUuid, !uuid.isEmpty else { return nil }
        return uuid
    }

    func didLogin() {
        sessionPhase = .ready
        isLoggedIn = true
        ErrorReporter.shared.uploadPending()
        updateBadge()
    }

    /// Красный бейдж на иконке = серверное число непрочитанных, а не «1» от
    /// последнего push. Вызывается при возврате в приложение и после чата.
    func updateBadge() {
        guard isLoggedIn, sessionPhase == .ready else { return }
        scheduleBadgeRefresh(after: 0)
    }

    /// Частое обновление при чтении: пока пользователь листает чат, счётчик
    /// уменьшается, но запросы к серверу дебаунсятся.
    func scheduleBadgeRefresh(after seconds: Double = 0.5) {
        guard isLoggedIn, sessionPhase == .ready else { return }
        badgeRefreshTask?.cancel()
        badgeRefreshTask = Task {
            if seconds > 0 {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
            guard !Task.isCancelled else { return }
            let count = (try? await chatSessionRepository.totalUnreadCount()) ?? 0
            guard !Task.isCancelled else { return }
            try? await UNUserNotificationCenter.current().setBadgeCount(Int(max(0, count)))
        }
    }

    /// Локально снять бейдж, когда пользователь уже открыл чат и читает.
    func clearBadge() {
        badgeRefreshTask?.cancel()
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(0) }
    }

    func didAcceptConsent() {
        isConsentAccepted = true
    }

    /// Разлогин: локальные токены чистятся сразу, refresh-сессия отзывается
    /// best-effort. Отдельного chat-логаута больше нет — сервер один.
    func logout() async {
        await authRepository.logout()
        clearCaches()
        sessionPhase = .ready
        isLoggedIn = false
    }

    /// Локальный выход без обращения к серверу. Нужен после удаления аккаунта,
    /// когда серверная сессия уже уничтожена.
    func clearLocalSession() {
        authRepository.clearLocalSession()
        clearCaches()
        sessionPhase = .ready
        isLoggedIn = false
    }

    /// Полная локальная очистка после удаления аккаунта (ст. 14 ФЗ-152):
    /// сессия, кэши, ключи устройства и отзыв согласия.
    func didDeleteAccount() {
        clearLocalSession()
        tokenStore.clearAll()
        consentManager.revoke()
        isConsentAccepted = false
    }

    /// Сброс in-memory кэшей при смене пользователя, чтобы данные прошлого
    /// аккаунта не «протекли» в интерфейс.
    func clearCaches() {
        chatListCache.clear()
        chatMessagesCache.clear()
        privateChatCache.clear()
        videoListCache.clear()
        videoPlaybackManager.close()
        videoDiskCache.clear()
        // Аватары и картинки ленты могли принадлежать прошлому аккаунту.
        RemoteImageCache.shared.clear()
        // Черновики содержат текст прошлого пользователя — после выхода их быть
        // не должно.
        chatDraftStore.clearAll()
        chatOutboxStore.clearAll()
        pendingAttachmentStore.clearAll()
        URLCache.shared.removeAllCachedResponses()
        AttachmentFileCache.shared.removeAll()
        AttachmentImageCache.shared.clear()
        ErrorReporter.shared.clearPending()
        Task { await GifCache.shared.clearAll() }
    }
}
