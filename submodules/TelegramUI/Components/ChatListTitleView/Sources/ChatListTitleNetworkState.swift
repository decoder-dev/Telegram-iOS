import Foundation
import SwiftSignalKit
import TelegramCore

public func chatListTitleNetworkState(_ source: Signal<AccountNetworkState, NoError>) -> Signal<AccountNetworkState, NoError> {
    return Signal { subscriber in
        // Only the displayed state determines the grace period. Replacing a pending
        // status must neither bypass the delay nor restart it indefinitely.
        var displayed: AccountNetworkState?
        var deadline: TimeInterval?
        return (source
        |> deliverOnMainQueue
        |> distinctUntilChanged
        |> mapToSignal { value -> Signal<AccountNetworkState, NoError> in
            guard let displayed, displayed != value else {
                return .single(value)
            }
            if case .online = value {
                return .single(value)
            }
            let now = ProcessInfo.processInfo.systemUptime
            if deadline == nil {
                if case .online = displayed {
                    deadline = now + 0.3
                } else {
                    deadline = now + 0.1
                }
            }
            if let deadline, deadline > now {
                return .single(value) |> delay(deadline - now, queue: .mainQueue())
            }
            return .single(value)
        }).start(next: { value in
            deadline = nil
            if displayed != value {
                displayed = value
                subscriber.putNext(value)
            }
        }, completed: {
            subscriber.putCompletion()
        })
    }
}
