import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import ChatListUI
import TelegramUIPreferences

// The inline forum (reference 14.1; CLC:3618-3660, CLCN:2533-2650): a forum opened from the root slides in over the
// list from the right, leaving the list's avatars column (72 pt) with the forum's row highlighted; the header shows the
// forum's title as its secondary content. A swipe right or the back button closes it.
extension ChatListV2Screen {
    public func setInlineChatList(location: ChatListControllerLocation?, animated: Bool = true) {
        self.inlineLockRequestId &+= 1
        let requestId = self.inlineLockRequestId
        self.inlineLockDisposable.set(nil)
        guard let location else {
            self.applyInlineChatList(location: nil, animated: animated)
            return
        }
        guard case let .forum(peerId) = location, let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: self.context.account.id.int64, accountPeerId: self.context.account.peerId) else {
            return
        }
        var didStart = false
        self.inlineLockDisposable.set((archivePeerLockStatusSignal(context: self.context, peerId: peerId)
        |> map { protection -> Bool in
            if case .notProtected = protection {
                return true
            }
            return false
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { [weak self] unprotected in
            guard let self, self.inlineLockRequestId == requestId else {
                return
            }
            guard unprotected else {
                // The ordinary forum can become protected while its first rows
                // are loading or while already open. Close without a closing animation.
                self.applyInlineChatList(location: nil, animated: false)
                self.inlineLockRequestId &+= 1
                return
            }
            guard !didStart, ArchiveLockSession.shared.authorizationGeneration(accountId: self.context.account.id.int64, accountPeerId: self.context.account.peerId) == generation else {
                return
            }
            didStart = true
            self.applyInlineChatList(location: location, animated: animated)
        }))
    }

    private func applyInlineChatList(location: ChatListControllerLocation?, animated: Bool) {
        if self.isSearchActive || self.isActivatingSearch {
            self.deactivateSearch(animated: false)
        }
        let animated = animated && !UIAccessibility.isReduceMotionEnabled
        if let location {
            guard let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: self.context.account.id.int64, accountPeerId: self.context.account.peerId) else {
                return
            }
            let presentationData = self.presentationData
            let data = ChatListV2PageData(context: self.context, location: location, filter: nil, presentationData: ChatListPresentationData(theme: presentationData.theme, fontSize: presentationData.listsFontSize, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat, nameSortOrder: presentationData.nameSortOrder, nameDisplayOrder: presentationData.nameDisplayOrder, disableAnimations: true), isSideList: false)
            data.interactionHost.isInlineMode = true
            self.setupPageHost(data, isInline: true)
            self.pendingInlineData = data
            // Shown once its first rows are there (the old screen waits for the forum's header to be ready).
            self.pendingInlineDisposable.set((data.dataReady.get()
            |> filter { $0 }
            |> take(1)
            |> deliverOnMainQueue).startStrict(next: { [weak self, weak data] _ in
                guard let self, let data, self.pendingInlineData === data, ArchiveLockSession.shared.authorizationGeneration(accountId: self.context.account.id.int64, accountPeerId: self.context.account.peerId) == generation else {
                    return
                }
                self.pendingInlineData = nil
                // The list in edit mode is the one on screen: the folder's, or a forum open inline that another replaces
                // (CLC:3640-3642).
                if self.chatListDisplayNode.effectiveContainerNode.currentItemNode.currentState.editing {
                    self.donePressed()
                }
                let headerModel = ChatListV2HeaderModel(context: self.context, location: location, screen: self, hideNetworkActivityStatus: false, currentHost: .single(data.interactionHost), isReorderingTabs: .single(false))
                self.inlineData = data
                self.inlineHeaderModel = headerModel
                // The selection toolbar is the forum's from now on (CLC:3645).
                self.setToolbar(headerModel.toolbar, transition: animated ? .animated(duration: 0.5, curve: .spring) : .immediate)
                self.componentView?.setInlinePage(data: data, headerModel: headerModel, animated: animated)
            }))
        } else {
            self.pendingInlineData = nil
            self.pendingInlineDisposable.set(nil)
            // The forum's edit mode ends with it, and the folder's toolbar comes back (CLC:3650-3655).
            if self.chatListDisplayNode.effectiveContainerNode.currentItemNode.currentState.editing {
                self.donePressed()
            }
            self.inlineData = nil
            self.inlineHeaderModel = nil
            self.setToolbar(self.headerModel?.toolbar, transition: animated ? .animated(duration: 0.5, curve: .spring) : .immediate)
            self.componentView?.setInlinePage(data: nil, headerModel: nil, animated: animated)
        }
    }
}
