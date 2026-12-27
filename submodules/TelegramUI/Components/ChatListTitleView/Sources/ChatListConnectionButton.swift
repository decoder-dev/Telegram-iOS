import UIKit
import AccountContext
import Display
import TelegramPresentationData
import TelegramUIPreferences
import SwiftSignalKit

/// Both header implementations use the same delay. Replacing the status text or
/// relaying out a story strip must not restart it.
public final class ChatListConnectionButton: UIButton {
    private var context: AccountContext?
    private var delay: DispatchWorkItem?
    public var visibilityChanged: (() -> Void)?

    public override init(frame: CGRect) {
        super.init(frame: frame)
        self.isHidden = true
        self.addTarget(self, action: #selector(self.openSettings), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(context: AccountContext, active: Bool, strings: PresentationStrings, title: String?) {
        let label = ForkPresentationLanguage.prefersRussianStrings ? "Проверка подключения" : "Connection Check"
        self.accessibilityIdentifier = title == nil ? "connection.indicator" : "connection.title"
        self.accessibilityLabel = title ?? label
        self.accessibilityHint = title == nil ? nil : label
        self.accessibilityTraits = title == nil ? .button : [.button, .header]
        let wasActive = self.context != nil
        self.context = active ? context : nil
        if active != wasActive {
            self.updateDelay()
        }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        self.updateDelay()
    }

    private func updateDelay() {
        self.delay?.cancel()
        self.delay = nil
        if !self.isHidden {
            self.isHidden = true
            self.visibilityChanged?()
        }
        guard self.window != nil, self.context != nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.context != nil, self.window != nil else { return }
            self.delay = nil
            self.isHidden = false
            self.visibilityChanged?()
        }
        self.delay = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0, execute: work)
    }

    @objc private func openSettings() {
        guard let context = self.context, !self.isHidden else { return }
        let shared = context.sharedContext
        shared.openExternalUrl(context: context, urlContext: .generic, url: "tg://settings/bananagram/network/139", forceExternal: false, presentationData: shared.currentPresentationData.with { $0 }, navigationController: shared.mainWindow?.viewController as? NavigationController, dismissInput: {})
    }
}
