import Foundation
import UIKit

open class WindowCoveringView: UIView {
    open func updateLayout(_ size: CGSize) {
    }

    /// An independent privacy owner can revalidate after a real root replacement.
    open func windowRootDidChange() {
    }

    /// The owner of an authorized root reports its exact completed teardown,
    /// including logout where there is deliberately no replacement account.
    open func windowRootDidRetire(_ root: UIViewController, signedOut: Bool) {
    }
}
