import SwiftUI

/// Пока проверяем сохранённую сессию, не показываем вкладки: иначе при
/// недоступном auth-сервере весь интерфейс выглядит как вечный спиннер.
struct SessionCheckingView: View {
    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
                .scaleEffect(1.2)
            Text(L10n.sessionChecking)
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .preferredColorScheme(.light)
    }
}

/// Сессию не удалось обновить по сети. Даём явный выход и повтор, чтобы
/// приложение не оставалось на экране с бесконечной загрузкой.
struct SessionUnavailableView: View {
    let message: String
    let retry: () -> Void
    let logout: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 42))
                .foregroundColor(.secondary)

            Text(L10n.sessionUnavailableTitle)
                .font(.headline)
                .multilineTextAlignment(.center)

            Text(L10n.sessionUnavailableBody)
                .font(.footnote)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            Text(L10n.sessionUnavailableDetails(message))
                .font(.caption2)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)

            Button(L10n.retry, action: retry)
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)

            Button(L10n.signOut, action: logout)
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .preferredColorScheme(.light)
    }
}
