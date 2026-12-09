import Foundation

enum JWT {
    static func subject(from token: String?) -> String? {
        payload(from: token)?["sub"] as? String
    }

    /// Время истечения access-токена (`exp`, секунды Unix). Нужно, чтобы не
    /// показывать основной интерфейс с заведомо просроченным токеном.
    static func expirationDate(from token: String?) -> Date? {
        guard let exp = payload(from: token)?["exp"] as? NSNumber else { return nil }
        return Date(timeIntervalSince1970: exp.doubleValue)
    }

    /// Считаем токен просроченным, если его нельзя разобрать или до `exp`
    /// осталось меньше `leeway`. Небольшой запас компенсирует разницу часов.
    static func isExpired(
        _ token: String?,
        now: Date = Date(),
        leeway: TimeInterval = 30
    ) -> Bool {
        guard let expiration = expirationDate(from: token) else { return true }
        return expiration <= now.addingTimeInterval(leeway)
    }

    private static func payload(from token: String?) -> [String: Any]? {
        guard let token else { return nil }
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}
