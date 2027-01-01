import Foundation

var assertions=0
func check(_ value:Bool,_ label:String) {
    precondition(value,label); assertions+=1
}

// Missing dismissal, authorization or presentation callback: all share one admission deadline.
for i in 0...1 {
    var state=VisibleRoundExportHandoff()
    check(state.begin(now:100,timeout:10),"begin")
    check(!state.acceptsNativeResult && !state.acceptsPhotosResult,"no unclaimed success")
    if i==1 { check(state.requestPresentation(now:101),"request pending") }
    check(state.waitingForHandoff,"still pending")
    check(!state.expired(now:109.999),"before timeout")
    check(state.expired(now:110),"missing callback expires")
    check(!state.confirmPresentation(now:110,ownerSceneActive:true,attachedToOwner:true),"late appearance rejected")
    check(state.terminate() == .revokeUnclaimedArtifact,"must unlink unclaimed file")
    check(state.terminate() == .alreadyTerminal,"cleanup once")
    check(!state.requestPresentation(now:111),"late request rejected")
    check(!state.confirmPresentation(now:111,ownerSceneActive:true,attachedToOwner:true),"no resurrection")
}
// Busy presenter/inactive owner/incorrect scene, including a misleading completion.
for flags in [(false,true),(true,false),(false,false)] {
    var state=VisibleRoundExportHandoff()
    check(state.begin(now:2,timeout:10),"begin mismatch")
    check(state.requestPresentation(now:3),"request mismatch")
    check(!state.confirmPresentation(now:4,ownerSceneActive:flags.0,attachedToOwner:flags.1),"completion alone not proof")
    check(!state.acceptsNativeResult,"no success")
    check(state.terminate() == .revokeUnclaimedArtifact,"invalid scene revokes")
    check(!state.confirmPresentation(now:5,ownerSceneActive:true,attachedToOwner:true),"late scene cannot revive")
}
// Cancellation before a queued callback or before presentation request.
for sent in [false,true] {
    var state=VisibleRoundExportHandoff()
    check(state.begin(now:0,timeout:1),"begin")
    if sent { check(state.requestPresentation(now:0.2),"sent") }
    check(state.terminate() == .revokeUnclaimedArtifact,"cancel unclaimed")
    check(!state.requestPresentation(now:0.3),"cancel then request")
    check(!state.confirmPresentation(now:0.3,ownerSceneActive:true,attachedToOwner:true),"cancel then appear")
    check(!state.acceptsNativeResult,"cancel then completion")
}
// Exact observed transition keeps the consumer lease even long after admission deadline.
var presented=VisibleRoundExportHandoff()
check(presented.begin(now:0,timeout:10),"start")
check(presented.requestPresentation(now:5),"presenting")
check(presented.confirmPresentation(now:9.9,ownerSceneActive:true,attachedToOwner:true),"actual proof")
check(presented.acceptsNativeResult && !presented.acceptsPhotosResult,"native result allowed only")
check(!presented.waitingForHandoff && !presented.expired(now:99),"don't auto-delete a provider's file")
check(!presented.confirmPresentation(now:11,ownerSceneActive:true,attachedToOwner:true),"duplicate proof ignored")
check(presented.terminate() == .preserveConsumerLease,"consumer lease")
check(presented.terminate() == .alreadyTerminal && !presented.acceptsNativeResult,"duplicate late result ignored")

// Photos has no presenter-completion dependency and no cross-route success; pending timeout can't
// delete a file Photos is still importing. Late callbacks after terminal are not recorded as success.
var photos=VisibleRoundExportHandoff()
check(photos.begin(now:1,timeout:10),"photo start")
check(!photos.submitPhotos(now:2,ownerSceneActive:false),"inactive photo rejected")
check(photos.submitPhotos(now:2,ownerSceneActive:true),"actual OS submit")
check(photos.acceptsPhotosResult && !photos.acceptsNativeResult,"photo result only")
check(!photos.expired(now:31),"external import not pre-handoff timeout")
check(photos.terminate() == .preserveConsumerLease,"missing photo callback ends own observers, preserve OS lease")
check(!photos.acceptsPhotosResult && photos.terminate() == .alreadyTerminal,"late photo callback ignored")

var invalid=VisibleRoundExportHandoff()
check(!invalid.begin(now:.nan,timeout:3),"bad clock")
check(!invalid.begin(now:0,timeout:0),"zero bounds")
check(!invalid.requestPresentation(now:0),"no start")
check(invalid.begin(now:1,timeout:3),"valid")
check(!invalid.begin(now:2,timeout:100),"no deadline refresh")
check(!invalid.requestPresentation(now:4),"deadline inclusive")
check(!invalid.submitPhotos(now:4,ownerSceneActive:true),"late import")
check(invalid.terminate() == .revokeUnclaimedArtifact,"expired cancel")
print("PASS \(assertions) actual Swift handoff-state assertions: no callback, wait, timeout, cancel, delayed callback, wrong scene, actual presentation, Photos lease, duplicate terminal")
