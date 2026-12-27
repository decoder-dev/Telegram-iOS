import Foundation
import UIKit
import Security
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import TelegramPresentationData
import AccountContext

struct BarkSubscription: Codable {
    struct Keys: Codable {
        let p256dh: String
        let auth: String
    }
    let endpoint: String
    let keys: Keys

    static func parse(_ text: String) -> BarkSubscription? {
        guard text.utf8.count <= 1024,
              let value = try? JSONDecoder().decode(Self.self, from: Data(text.utf8)),
              value.endpoint.range(of: #"^https://[a-zA-Z0-9.-]+/p/[a-zA-Z0-9_-]{32}$"#, options: .regularExpression) != nil,
              URL(string: value.endpoint)?.host != nil else { return nil }
        func decoded(_ key: String) -> Data? {
            guard key.range(of: #"^[a-zA-Z0-9_-]+$"#, options: .regularExpression) != nil else { return nil }
            let base64 = key.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            return Data(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4))
        }
        guard let point = decoded(value.keys.p256dh), point.count == 65, point.first == 4,
              decoded(value.keys.auth)?.count == 16 else { return nil }
        return value
    }
}

public enum BarkNotificationSettings {
    private static var inFlight = Set<Int64>()

    private static func query(_ id: Int64) -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "BananaGram") + ".privateWebPush",
            kSecAttrAccount as String: String(id)
        ]
    }

    @discardableResult public static func remove(accountId: Int64) -> Bool {
        let status = SecItemDelete(query(accountId) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    static func present(context: AccountContext) {
        let id = context.account.id.int64
        let russian = ForkPresentationLanguage.prefersRussianStrings
        let title = russian ? "Уведомления через Bark" : "Bark Notifications"
        let cancel = context.sharedContext.currentPresentationData.with { $0 }.strings.Common_Cancel
        func explain(_ text: String) {
            let alert = UIAlertController(title: title, message: text, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            forkExtrasPresentNativeController(alert, context: context)
        }
        let failure = russian ? "Не удалось подтвердить изменение. Проверьте подключение и повторите попытку." : "Change unconfirmed. Check your connection and retry."
        guard !inFlight.contains(id) else {
            explain(russian ? "Дождитесь ответа Telegram." : "Waiting for Telegram.")
            return
        }
        func apply(_ token: String, enabled: Bool, save: Bool = false) {
            guard !inFlight.contains(id) else { return }
            if save {
                var item = query(id)
                item[kSecValueData as String] = Data(token.utf8)
                item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                // Keep the exact token even on timeout: registration may have reached
                // Telegram, and revocation requires the same byte sequence.
                guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
                    explain(failure)
                    return
                }
            }
            inFlight.insert(id)
            let _ = (context.engine.accountData.setBarkWebPush(subscription: token, enabled: enabled)
            |> timeout(20.0, queue: Queue.mainQueue(), alternate: .single(false))
            |> deliverOnMainQueue).startStandalone(next: { ok in
                inFlight.remove(id)
                guard ok, enabled || remove(accountId: id) else {
                    explain(failure)
                    return
                }
                explain(enabled ? (russian ? "Подписка включена." : "Subscription enabled.") : (russian ? "Подписка отключена." : "Subscription disabled."))
            })
        }
        var lookup = query(id)
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecSuccess, let bytes = result as? Data, let token = String(data: bytes, encoding: .utf8) {
            let alert = UIAlertController(title: title, message: russian ? "Подписка сохранена для этого аккаунта." : "A subscription is saved for this account.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: russian ? "Повторить подключение" : "Retry registration", style: .default) { _ in
                apply(token, enabled: true)
            })
            alert.addAction(UIAlertAction(title: russian ? "Отключить" : "Disable", style: .destructive) { _ in apply(token, enabled: false) })
            alert.addAction(UIAlertAction(title: cancel, style: .cancel))
            forkExtrasPresentNativeController(alert, context: context)
            return
        }
        guard status == errSecItemNotFound else { explain(failure); return }
        let input = UIAlertController(title: title, message: russian ? "Установите Bark и вставьте JSON подписки своего сервера. Для каждого аккаунта нужен отдельный код." : "Install Bark and paste the subscription JSON from your server. Use a separate code for each account.", preferredStyle: .alert)
        input.addTextField { field in
            field.placeholder = russian ? "Код подключения" : "Pairing code"
            field.isSecureTextEntry = true
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
        }
        input.addAction(UIAlertAction(title: cancel, style: .cancel))
        input.addAction(UIAlertAction(title: russian ? "Продолжить" : "Continue", style: .default) { [weak input] _ in
            guard let text = input?.textFields?.first?.text, let subscription = BarkSubscription.parse(text),
                  let data = try? JSONEncoder().encode(subscription), let token = String(data: data, encoding: .utf8),
                  let host = URL(string: subscription.endpoint)?.host else {
                explain(russian ? "Некорректный код подключения." : "Invalid pairing code.")
                return
            }
            let consent = russian ? "Сервер \(host) сможет читать текст уведомлений и пересылать их в Bark. Подключайте только свой сервер и свой код." : "The server at \(host) can read notification text and forward it to Bark. Use only your own server and pairing code."
            let confirmation = UIAlertController(title: title, message: consent, preferredStyle: .alert)
            confirmation.addAction(UIAlertAction(title: cancel, style: .cancel))
            confirmation.addAction(UIAlertAction(title: russian ? "Подключить" : "Enable", style: .default) { _ in apply(token, enabled: true, save: true) })
            DispatchQueue.main.async { forkExtrasPresentNativeController(confirmation, context: context) }
        })
        forkExtrasPresentNativeController(input, context: context)
    }
}
