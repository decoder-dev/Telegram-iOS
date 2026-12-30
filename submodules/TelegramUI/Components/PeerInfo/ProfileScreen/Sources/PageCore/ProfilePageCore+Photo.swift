import Foundation
import UIKit
import Display
import ContextUI
import ComponentFlow
import TelegramCore
import CoreList
import ProfileModel
import ProfileMotion
import TelegramUIPreferences

/// The expanded photo (slice 2b): its open and close on the motion clock, with their haptics.
extension ProfilePageCore {
    func preparedHaptic(expand: Bool) -> UIImpactFeedbackGenerator {
        if expand {
            let haptic = self.expandHaptic ?? UIImpactFeedbackGenerator(style: .light)
            self.expandHaptic = haptic
            return haptic
        } else {
            let haptic = self.collapseHaptic ?? UIImpactFeedbackGenerator(style: .light)
            self.collapseHaptic = haptic
            return haptic
        }
    }

    var signaturePhotoMotionAllowed: Bool {
        return BananaChatChromePolicy.allowsDecorativeMotion(
            reduceMotion: UIAccessibility.isReduceMotionEnabled || (self.context?.sharedContext.currentPresentationData.with { $0.reduceMotion } ?? false),
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
            reduceTransparency: UIAccessibility.isReduceTransparencyEnabled
        )
    }

    /// The peer has a photo to expand into.
    var hasPhoto: Bool {
        // A topic shows its icon: no photo to expand (today's `chatLocation.threadId == nil` test, slice 5d).
        return self.peer?.smallProfileImage != nil && self.controller?.pageThread == nil
    }

    /// Whether the expanded photo fits this layout (portrait, room below the buttons' labels).
    var photoFits: Bool {
        guard let input = self.headerView.restGeometry else {
            return false
        }
        return profilePhotoExpansionFits(containerSize: self.host?.pageCoreBoundsSize ?? CGSize(), bandWidth: input.bandWidth)
    }

    /// The photo opens (F §3.5): `spring(0.38, 0.3)` from wherever the expansion is, with a rigid tap (F §4.4).
    func expandPhoto() {
        // Never from a scrolled page: the photo would open over a page left scrolled under it (final review I1).
        guard !self.isPhotoExpanded, self.hasPhoto, self.photoFits, self.pageScroller.offset <= 0.5, !self.isLentToExpansion, !(self.host?.pageCoreSearchIsActive ?? false), self.snapshot?.isMediaOnly != true else {
            return
        }
        self.isPhotoExpanded = true
        self.photoView.collapsesFromLaterPage = false
        if self.motion.value(.expand) <= 0.0005 {
            self.photoView.listContainer?.selectFirstItem()
        }
        let animated = self.signaturePhotoMotionAllowed
        if animated {
            self.motion.animate(.expand, to: 1.0, .spring(0.38, bounce: 0.3))
        } else {
            self.motion.set(.expand, 1.0)
        }
        self.pageMotion.photoMotionChanged()
        if HapticFeedback.interactionFeedbackEnabled {
            self.preparedHaptic(expand: true).impactOccurred(intensity: 0.5)
            self.preparedHaptic(expand: false).prepare()
        }
        self.photoView.listContainer?.view.isUserInteractionEnabled = true
        self.host?.pageCorePhotoNeedsUpdate(animated: animated)
    }

    /// The photo closes (F §3.5): `spring(0.42, 0.3)` with a soft tap, or at once where today's closes at once (a tab
    /// change, a pin, a layout it no longer fits, search). `relayout` false from inside the page's own update.
    /// `pass` false from inside the page's layout, which ends with its own pass over the new geometry.
    func collapsePhoto(animated: Bool = true, relayout: Bool = true, pass: Bool = true) {
        let animated = animated && self.signaturePhotoMotionAllowed
        // At once also finishes an animated collapse still running (search, rotation, a tab change mid-collapse).
        guard self.isPhotoExpanded || (!animated && abs(self.motion.value(.expand)) > 0.0005) else {
            return
        }
        self.isPhotoExpanded = false
        // The collapsing photo neither pages nor takes taps.
        self.photoView.listContainer?.view.isUserInteractionEnabled = false
        if animated {
            // From a later page the round avatar fades in over it, so the circle lands on the avatar.
            self.photoView.collapsesFromLaterPage = (self.photoView.listContainer?.currentIndex ?? 0) != 0
            self.motion.animate(.expand, to: 0.0, .spring(0.42, bounce: 0.3), completion: { [weak self] in
                self?.photoCollapsed()
            })
            self.pageMotion.photoMotionChanged()
            if HapticFeedback.interactionFeedbackEnabled {
                self.preparedHaptic(expand: false).impactOccurred(intensity: 0.5)
            }
        } else {
            self.motion.set(.expand, 0.0)
            self.pageMotion.photoMotionChanged()
            self.photoCollapsed()
            if pass {
                self.pageMotion.apply(afterLayout: false)
            }
        }
        if relayout {
            self.host?.pageCorePhotoNeedsUpdate(animated: animated)
        }
    }

    func photoCollapsed() {
        self.photoView.collapsesFromLaterPage = false
        self.photoView.listContainer?.selectFirstItem()
    }
}
