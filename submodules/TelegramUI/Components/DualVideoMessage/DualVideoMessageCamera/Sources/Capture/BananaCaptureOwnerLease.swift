/// Monotonic lifetime of one foreground recorder and its asynchronous media work.
/// Confined to the main queue by the owner. No account, frame or credentials stored.
struct BananaCaptureOwnerLease {
    private enum State { case pending, admitted, revoked }
    private var state: State = .pending
    var admitted: Bool { self.state == .admitted }
    var revoked: Bool { self.state == .revoked }

    mutating func observe(ownerAndSceneMatch: Bool) {
        guard !self.revoked else { return }
        self.state = ownerAndSceneMatch ? .admitted : .revoked
    }
}
