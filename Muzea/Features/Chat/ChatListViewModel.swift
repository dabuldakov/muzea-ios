import Foundation

@MainActor
final class ChatListViewModel: ObservableObject {
    @Published private(set) var state: ChatListUiState

    private let repository: ChatRepository
    private var isLoading = false

    init(repository: ChatRepository) {
        self.repository = repository
        // Стартуем с кэша, чтобы список был виден до первой сетевой загрузки.
        let cached = repository.cachedChats()
        state = ChatListUiState(chats: cached, isLoading: cached.isEmpty)
    }

    /// Экран дёргает загрузку из `.task` и из автообновления раз в 8 секунд.
    /// Флаг не даёт запросам накладываться друг на друга.
    func load() async {
        guard !isLoading else { return }
        isLoading = true
        if state.chats.isEmpty { state.isLoading = true }

        do {
            let chats = try await repository.loadChats()
            state = ChatListUiState(chats: chats, isLoading: false, error: nil)
        } catch {
            state.isLoading = false
            // Список из кэша ценнее сообщения об ошибке: не даём ошибке занять
            // место данных, но и молча не проглатываем.
            state.error = state.chats.isEmpty ? error.localizedDescription : L10n.errorDetails(error.localizedDescription)
        }
        isLoading = false
    }

    func startAutoRefresh() async {
        while !Task.isCancelled {
            await load()
            try? await Task.sleep(nanoseconds: Config.chatListRefreshInterval)
        }
    }

    /// Вызывается сторожем экрана, если загрузка не завершилась за отведённое
    /// время. Сам сетевой запрос не отменяем: если он всё-таки ответит,
    /// состояние обновится обычным путём.
    func failIfLoading() {
        state.failIfLoading(L10n.networkUnavailable)
    }

    /// Повтор после таймаута: снимаем внутренний флаг, иначе `load()` навсегда
    /// заблокирован зависшим запросом.
    func retryLoading() async {
        isLoading = false
        await load()
    }

    func consumeError() {
        state.error = nil
    }
}
