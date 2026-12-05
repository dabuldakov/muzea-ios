import SwiftUI

/// Экран согласия на обработку персональных данных (ст. 9 ФЗ-152).
/// Показывается при первом запуске и повторно, если редакция согласия изменилась.
struct ConsentView: View {
    let consent: ConsentManager
    let onAccept: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var showDeclineNotice = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(L10n.consentTitle)
                        .font(.title2)
                        .bold()

                    Text(Legal.consentBody)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)

                    VStack(alignment: .leading, spacing: 12) {
                        legalLink(L10n.consentOpenTerms, url: Legal.termsURL)
                        legalLink(L10n.consentOpenPolicy, url: Legal.policyURL)
                    }
                }
                .padding()
            }

            VStack(spacing: 12) {
                Button {
                    consent.accept()
                    onAccept()
                } label: {
                    Text(L10n.consentAccept).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                // Не завершаем процесс: App Review воспринимает резкий exit
                // как краш. Объясняем, почему без согласия продолжить нельзя.
                Button(L10n.consentDecline) { showDeclineNotice = true }
                    .foregroundColor(.secondary)
            }
            .padding()
        }
        .alert(L10n.consentDeclineTitle, isPresented: $showDeclineNotice) {
            Button(L10n.done, role: .cancel) {}
        } message: {
            Text(L10n.consentDeclineBody)
        }
    }

    private func legalLink(_ title: String, url: String) -> some View {
        Button(title) {
            guard let target = URL(string: url) else { return }
            openURL(target)
        }
        .font(.callout)
    }
}
