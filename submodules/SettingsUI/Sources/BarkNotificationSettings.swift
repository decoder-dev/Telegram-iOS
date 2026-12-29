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
              value.endpoint.range(of: #"^https://[a-zA-Z0-9.-]+/p/[a-zA-Z0-9_-]{32}\z"#, options: .regularExpression) != nil,
              URL(string: value.endpoint)?.host != nil else { return nil }
        func normalized(_ key: String, length: Int) -> String? {
            guard key.range(of: #"^[a-zA-Z0-9_-]+={0,2}\z"#, options: .regularExpression) != nil else { return nil }
            let raw = String(key.prefix { $0 != "=" })
            let padded = raw + String(repeating: "=", count: (4 - raw.count % 4) % 4)
            let base64 = padded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            guard key == raw || key == padded, let bytes = Data(base64Encoded: base64),
                  bytes.count == length, bytes.base64EncodedString() == base64,
                  length != 65 || bytes.first == 4 else { return nil }
            return raw
        }
        guard let point = normalized(value.keys.p256dh, length: 65),
              let auth = normalized(value.keys.auth, length: 16) else { return nil }
        return Self(endpoint: value.endpoint, keys: Keys(p256dh: point, auth: auth))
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
        // UIKit dismisses an alert automatically after its action handler. Wait for
        // that transition before asking the root controller to present another one.
        func afterDismissal(_ alert: UIAlertController?, _ action: @escaping () -> Void) {
            DispatchQueue.main.async {
                if let coordinator = alert?.transitionCoordinator,
                   coordinator.animate(alongsideTransition: nil, completion: { _ in action() }) {
                    return
                }
                action()
            }
        }
        func explain(_ text: String) {
            let alert = UIAlertController(title: title, message: text, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            forkExtrasPresentNativeController(alert, context: context)
        }
        let storageFailure = russian ? "Нет доступа к связке ключей. Разблокируйте устройство и повторите попытку." : "Cannot access Keychain. Unlock the device and try again."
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
                    explain(storageFailure)
                    return
                }
            }
            inFlight.insert(id)
            let waiting = russian ? "Ждём ответа Telegram…" : "Waiting for Telegram…"
            let progress = UIAlertController(title: title, message: waiting, preferredStyle: .alert)
            progress.addAction(UIAlertAction(title: "OK", style: .default))
            forkExtrasPresentNativeController(progress, context: context)

            // Update the same alert even for an immediate reply. If it was closed,
            // keep the last acknowledgement with the exact subscription in Keychain.
            let request = context.engine.accountData.setBarkWebPush(subscription: token, enabled: enabled)
            |> then(.single(false))
            |> take(1)
            |> map { value -> Bool? in value }
            |> timeout(20.0, queue: Queue.mainQueue(), alternate: .single(nil))
            |> deliverOnMainQueue
            let _ = request.startStandalone(next: { ok in
                inFlight.remove(id)
                let message: String
                if ok == nil {
                    message = russian ? "Telegram не ответил за 20 секунд. Повторите попытку в настройках Bark." : "Telegram did not respond within 20 seconds. Retry in Bark settings."
                } else if ok != true {
                    message = failure
                } else if enabled {
                    // Match the token too, so a late reply cannot confirm a replacement.
                    var match = query(id)
                    match[kSecReturnData as String] = true
                    var current: CFTypeRef?
                    if SecItemCopyMatching(match as CFDictionary, &current) == errSecSuccess,
                       (current as? Data) == Data(token.utf8),
                       SecItemUpdate(query(id) as CFDictionary, [kSecAttrGeneric as String: Data([1])] as CFDictionary) == errSecSuccess {
                        message = russian ? "Telegram подтвердил подписку. Для проверки сверните приложение и попросите прислать сообщение." : "Telegram confirmed registration. Background the app and have someone send a message to test delivery."
                    } else {
                        message = russian ? "Telegram подтвердил подписку, но сохранить статус в связке ключей не удалось." : "Telegram confirmed registration, but Keychain could not save the status."
                    }
                } else if remove(accountId: id) {
                    message = russian ? "Подписка отключена." : "Subscription disabled."
                } else {
                    message = storageFailure
                }
                progress.message = message
                if progress.viewIfLoaded?.window != nil {
                    UIAccessibility.post(notification: .announcement, argument: message)
                }
            })
        }
        var lookup = query(id)
        lookup[kSecReturnData as String] = true
        lookup[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecSuccess, let item = result as? [String: Any],
           let bytes = item[kSecValueData as String] as? Data, let token = String(data: bytes, encoding: .utf8) {
            let confirmed = (item[kSecAttrGeneric as String] as? Data) == Data([1])
            let message = confirmed
                ? (russian ? "Telegram ранее подтвердил подписку для этого аккаунта." : "Telegram previously confirmed registration for this account.")
                : (russian ? "Подписка сохранена без подтверждения Telegram. Повторите подключение." : "Subscription saved without confirmation from Telegram. Retry registration.")
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: russian ? "Повторить подключение" : "Retry registration", style: .default) { [weak alert] _ in
                afterDismissal(alert) { apply(token, enabled: true) }
            })
            alert.addAction(UIAlertAction(title: russian ? "Отключить" : "Disable", style: .destructive) { [weak alert] _ in
                afterDismissal(alert) { apply(token, enabled: false) }
            })
            alert.addAction(UIAlertAction(title: cancel, style: .cancel))
            forkExtrasPresentNativeController(alert, context: context)
            return
        }
        guard status == errSecItemNotFound else { explain(storageFailure); return }
        let input = UIAlertController(title: title, message: russian ? "Установите Bark и вставьте JSON подписки своего сервера. Для каждого аккаунта нужен отдельный код." : "Install Bark and paste the subscription JSON from your server. Use a separate code for each account.", preferredStyle: .alert)
        input.addTextField { field in
            field.placeholder = russian ? "JSON подписки" : "Subscription JSON"
            field.isSecureTextEntry = true
            field.smartQuotesType = .no
            field.smartDashesType = .no
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
        }
        input.addAction(UIAlertAction(title: cancel, style: .cancel))
        input.addAction(UIAlertAction(title: russian ? "Продолжить" : "Continue", style: .default) { [weak input] _ in
            guard let text = input?.textFields?.first?.text, let subscription = BarkSubscription.parse(text),
                  let data = try? JSONEncoder().encode(subscription), let token = String(data: data, encoding: .utf8),
                  let host = URL(string: subscription.endpoint)?.host else {
                afterDismissal(input) {
                    explain(russian ? "Нужно содержимое файла .pair-….json с вашего сервера. Ключ устройства и ссылка из Bark для этого не подходят." : "Paste the contents of the .pair-….json file from your relay. A Bark device key or URL cannot be used here.")
                }
                return
            }
            let consent = russian ? "Сервер \(host) сможет читать текст уведомлений и пересылать их в Bark. Подключайте только свой сервер и свой код." : "The server at \(host) can read notification text and forward it to Bark. Use only your own server and pairing code."
            let confirmation = UIAlertController(title: title, message: consent, preferredStyle: .alert)
            confirmation.addAction(UIAlertAction(title: cancel, style: .cancel))
            confirmation.addAction(UIAlertAction(title: russian ? "Подключить" : "Enable", style: .default) { [weak confirmation] _ in
                afterDismissal(confirmation) { apply(token, enabled: true, save: true) }
            })
            afterDismissal(input) { forkExtrasPresentNativeController(confirmation, context: context) }
        })
        forkExtrasPresentNativeController(input, context: context)
    }
}
