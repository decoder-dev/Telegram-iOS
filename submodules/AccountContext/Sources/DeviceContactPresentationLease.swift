import Foundation
import UIKit
import Display

/// One rendered-address-book card, never an account-wide setting. Children inherit
/// the original receipt, including after replacing the card that created them.
public final class DeviceContactPresentationLease {
    // Used by source/manager queues only. No UIKit, weak UI objects, or main-
    // confined navigation state crosses this boundary.
    private final class SourceLifetime {
        private let lock = NSLock()
        private var live = true
        var current: Bool { self.lock.lock(); defer { self.lock.unlock() }; return self.live }
        func revoke() { self.lock.lock(); self.live = false; self.lock.unlock() }
    }
    private let sourceLifetime = SourceLifetime()
    private let sourceValid: (() -> Bool)?
    private let valid: () -> Bool
    private var revoked = false
    private var navigationIntent: (UUID, () -> Void)?
    private var closing: [() -> Void] = []
    private static var associationKey: UInt8 = 0
    private var members: [(alive: () -> Bool, hide: () -> Void, close: () -> Void)] = []

    public init(valid: @escaping () -> Bool, sourceValid: (() -> Bool)? = nil) {
        self.valid = valid
        self.sourceValid = sourceValid
    }
    /// Capture on main. Invoke on a producer queue, immediately before its effect.
    public func captureSourceValidation() -> (() -> Bool)? {
        guard self.isCurrent, let sourceValid = self.sourceValid, sourceValid() else { return nil }
        let lifetime = self.sourceLifetime
        return { lifetime.current && sourceValid() }
    }
    public var isCurrent: Bool { !self.revoked && self.sourceValid?() != false && self.valid() }
    public var hasLiveMembers: Bool { self.members.contains { $0.alive() } }

    @discardableResult
    public func track<T: AnyObject>(_ owner: T, hide: @escaping (T) -> Void, close: @escaping (T) -> Void) -> Bool {
        guard self.isCurrent else { return false }
        self.members.removeAll { !$0.alive() }
        self.members.append(({ [weak owner] in owner != nil }, { [weak owner] in
            if let owner { hide(owner) }
        }, { [weak owner] in if let owner { close(owner) } }))
        return true
    }

    public func revokeIfNeeded() { if !self.isCurrent { self.revoke() } }

    public func replacePendingNavigation(cancel: @escaping () -> Void) -> UUID? {
        guard self.isCurrent else { return nil }
        let previous = self.navigationIntent
        let ticket = UUID()
        self.navigationIntent = (ticket, cancel)
        previous?.1()
        return ticket
    }
    public func finishPendingNavigation(_ ticket: UUID) -> Bool {
        guard let pending = self.navigationIntent, pending.0 == ticket else { return false }
        self.navigationIntent = nil
        return self.isCurrent
    }

    public func derived(alsoValid: @escaping () -> Bool, sourceValid: (() -> Bool)? = nil) -> DeviceContactPresentationLease? {
        let joint: (() -> Bool)?
        if let sourceValid, let parent = self.captureSourceValidation() {
            joint = { parent() && sourceValid() }
        } else { joint = nil }
        let child = DeviceContactPresentationLease(valid: { self.isCurrent && alsoValid() }, sourceValid: joint)
        guard self.ownDerived(child) else { return nil }
        return child
    }

    /// Child owns its upstream grants; parents track it weakly for synchronous two-phase retirement.
    @discardableResult public func ownDerived(_ child: DeviceContactPresentationLease) -> Bool {
        guard child !== self, child.isCurrent else { return false }
        return self.track(child, hide: { $0.hideForRevocation() }, close: { $0.closeAfterRevocation() })
    }

    public func revoke() { self.hideForRevocation(); self.closeAfterRevocation() }
    private func hideForRevocation() {
        guard !self.revoked else { return }
        self.sourceLifetime.revoke()
        self.revoked = true
        let pending = self.navigationIntent
        self.navigationIntent = nil
        pending?.1()
        let members = self.members
        self.members.removeAll()
        self.closing = members.reversed().map { $0.close }
        for member in members { member.hide() }
    }
    private func closeAfterRevocation() {
        let close = self.closing
        self.closing.removeAll()
        for release in close { release() }
    }

    @discardableResult public func ownPushed(_ controller: ViewController, navigation: NavigationController) -> Bool {
        guard self.isCurrent else { return false }
        MainActor.assumeIsolated {
            // The rendered controller holds the derived permission until it leaves the stack.
            // The lease holds only weak UI members; independent controllers are never adopted.
            objc_setAssociatedObject(controller, &Self.associationKey, self, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            if let child = controller as? DeviceContactPresentationLeaseOwner { child.deviceContactPresentationLease = self }
        }
        return self.track(controller, hide: { c in MainActor.assumeIsolated {
            c.view.isHidden = true
            c.view.accessibilityElementsHidden = true
            c.navigationItem.titleView?.isHidden = true
        } }, close: { [weak navigation] c in MainActor.assumeIsolated {
            navigation?.filterController(c, animated: false)
        } })
    }

    public static func owning(_ controller: UIViewController) -> DeviceContactPresentationLease? {
        MainActor.assumeIsolated { objc_getAssociatedObject(controller, &Self.associationKey) as? DeviceContactPresentationLease }
    }

    @discardableResult public func ownPresented(_ controller: UIViewController) -> Bool {
        guard self.isCurrent else { return false }
        MainActor.assumeIsolated {
            // The rendered controller holds the derived permission until it leaves the stack.
            // The lease holds only weak UI members; independent controllers are never adopted.
            objc_setAssociatedObject(controller, &Self.associationKey, self, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            if let child = controller as? DeviceContactPresentationLeaseOwner { child.deviceContactPresentationLease = self }
        }
        return self.track(controller, hide: { c in MainActor.assumeIsolated {
            c.view.isHidden = true
            c.view.accessibilityElementsHidden = true
        } }, close: { c in MainActor.assumeIsolated {
            if let appController = c as? ViewController { appController.dismiss() }
            else { c.dismiss(animated: false) }
        } })
    }
}

@MainActor public protocol DeviceContactPresentationLeaseOwner: AnyObject {
    var deviceContactPresentationLease: DeviceContactPresentationLease? { get set }
}
