import Foundation
import UIKit
import Display
import Postbox
import TelegramPresentationData
import Photos
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import AccountContext
import DeviceAccess
import DualRoundVideoMessageData
import DualRoundVideoModel
import DualRoundVideoSafeExport

public enum ComposedRoundVideoDestination {
    case photos
    case files
    case share
}

/// Change this only in a separately reviewed build after native decoder, UI, security, performance and
/// real destination-lifetime tests pass on the exact merged SHA. No debug/settings/premium bypass.
private let composedExportHasNativeProof = false

private struct ExportCandidate {
    let reference: AnyMediaReference
    let file: TelegramMediaFile
    let events: DualRoundVideoDisplayEvents
    let id: EngineMessage.Id

    init?(_ reference: AnyMediaReference) {
        guard case let .message(parent, media) = reference, let id = parent.id, parent.isSecret == false,
              id.namespace == Namespaces.Message.Cloud, id.peerId.namespace != Namespaces.Peer.SecretChat,
              let file = media as? TelegramMediaFile,
              file.isInstantVideo, file.alternativeRepresentations.isEmpty else { return nil }
        // Multiple Video attributes can disagree on dimensions, clock or which metadata is authoritative.
        let attrs = file.attributes.filter { if case .Video = $0 { return true }; return false }
        guard attrs.count == 1, case .events(let events)? = dualRoundVideoMessageLayout(of: file, in: nil),
              case .valid = events.check() else { return nil }
        self.reference=reference; self.file=file; self.events=events; self.id=id
    }

    static func peerAllowsExport(_ peer: Peer?) -> Bool {
        guard let peer else { return false }
        if let group=peer as? TelegramGroup { return !group.flags.contains(.copyProtectionEnabled) }
        if let channel=peer as? TelegramChannel { return !channel.flags.contains(.copyProtectionEnabled) }
        return peer is TelegramUser
    }

    func matches(_ message: Message?) -> Bool {
        // Do not use the fork's isCopyProtected() helper, which can honor a bypass preference.
        guard let message, message.id == id, !message.flags.contains(.CopyProtected),
              Self.peerAllowsExport(message.peers[id.peerId]), !message.shouldDrawSecretMediaBlur,
              !message.containsSecretMedia, !message.flags.isSending, !message.flags.contains(.Failed),
              !message.attributes.contains(where:{ $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute }),
              !VideoRawExportPolicy.hasLegacyMarker(message.attributes), message.media.count == 1,
              let current = message.media.first as? TelegramMediaFile else { return false }
        return current.fileId == file.fileId && current.resource.id == file.resource.id && current.isEqual(to:file)
    }
}

public func canPresentComposedRoundVideoExport(_ reference: AnyMediaReference) -> Bool {
    return composedExportHasNativeProof && ExportCandidate(reference) != nil
}

public func composedRoundVideoMessageReference(_ messages: [Message]) -> AnyMediaReference? {
    guard composedExportHasNativeProof, messages.count == 1, let message = messages.first,
          message.media.count == 1, let file = message.media.first as? TelegramMediaFile else { return nil }
    let reference = AnyMediaReference.message(message: MessageReference(message), media: file)
    guard let candidate = ExportCandidate(reference), candidate.matches(message) else { return nil }
    return reference
}

/// Only this explicit user action may fetch packed bytes. The URL is private to the exporter.
/// All original raw-path helpers and auto-save exclusion remain untouched.
@discardableResult public func presentComposedRoundVideoExport(
    context: AccountContext, reference: AnyMediaReference, destination: ComposedRoundVideoDestination,
    completion: @escaping (UIActivity.ActivityType?, Bool) -> Void = { _, _ in }
) -> Disposable {
    guard composedExportHasNativeProof, let candidate=ExportCandidate(reference),
          context.sharedContext.applicationBindings.isMainApp else {
        presentVideoExportUnavailable(context:context); completion(nil,false); return EmptyDisposable
    }
    let op=VisibleRoundExportOperation(context:context,candidate:candidate,destination:destination,completion:completion)
    op.start()
    return ActionDisposable { DispatchQueue.main.async { op.cancel() } }
}

private final class ExportProgressViewController: UIViewController {
    var onStart: (() -> Void)?
    var onCancel: (() -> Void)?
    var onUnexpectedDismissal: (() -> Void)?
    private let heading: String
    private let cancelTitle: String
    private let headingLabel=UILabel()
    private let progress=UIProgressView(progressViewStyle:.default)
    private let value=UILabel()
    private let formatter=NumberFormatter()
    init(heading:String,cancelTitle:String) {
        self.heading=heading; self.cancelTitle=cancelTitle
        super.init(nibName:nil,bundle:nil)
        modalPresentationStyle = .formSheet
        isModalInPresentation=true
        formatter.numberStyle = .percent
    }
    required init?(coder:NSCoder) { fatalError("code-only") }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.accessibilityViewIsModal=true
        headingLabel.text=heading
        headingLabel.font = .preferredFont(forTextStyle:.headline)
        headingLabel.adjustsFontForContentSizeCategory=true; headingLabel.numberOfLines=0
        headingLabel.accessibilityTraits.insert(.header)
        value.font = .preferredFont(forTextStyle:.body)
        value.adjustsFontForContentSizeCategory=true; value.numberOfLines=0
        value.isAccessibilityElement=false
        progress.isAccessibilityElement=true; progress.accessibilityLabel=heading
        let cancel=UIButton(type:.system)
        cancel.setTitle(cancelTitle,for:.normal)
        cancel.titleLabel?.font = .preferredFont(forTextStyle:.body)
        cancel.titleLabel?.adjustsFontForContentSizeCategory=true
        cancel.titleLabel?.numberOfLines=0
        cancel.heightAnchor.constraint(greaterThanOrEqualToConstant:44).isActive=true
        cancel.addTarget(self,action:#selector(tappedCancel),for:.touchUpInside)
        let stack=UIStackView(arrangedSubviews:[headingLabel,progress,value,cancel])
        stack.axis = .vertical; stack.spacing=16; stack.translatesAutoresizingMaskIntoConstraints=false
        let scroll=UIScrollView()
        scroll.alwaysBounceVertical=false; scroll.translatesAutoresizingMaskIntoConstraints=false
        view.addSubview(scroll); scroll.addSubview(stack)
        let safe=view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo:safe.topAnchor),scroll.bottomAnchor.constraint(equalTo:safe.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo:safe.leadingAnchor),scroll.trailingAnchor.constraint(equalTo:safe.trailingAnchor),
            stack.leadingAnchor.constraint(equalTo:scroll.contentLayoutGuide.leadingAnchor,constant:24),
            stack.trailingAnchor.constraint(equalTo:scroll.contentLayoutGuide.trailingAnchor,constant:-24),
            stack.widthAnchor.constraint(equalTo:scroll.frameLayoutGuide.widthAnchor,constant:-48),
            stack.topAnchor.constraint(equalTo:scroll.contentLayoutGuide.topAnchor,constant:24),
            stack.bottomAnchor.constraint(equalTo:scroll.contentLayoutGuide.bottomAnchor,constant:-24)
        ])
        update(0)
    }
    override func viewDidAppear(_ animated:Bool) {
        super.viewDidAppear(animated)
        UIAccessibility.post(notification:.screenChanged,argument:headingLabel)
        let action=onStart; onStart=nil; action?()
    }
    override func viewDidDisappear(_ animated:Bool) {
        super.viewDidDisappear(animated); onUnexpectedDismissal?()
    }
    @objc private func tappedCancel(){ onCancel?() }
    override func accessibilityPerformEscape() -> Bool { onCancel?(); return true }
    func update(_ fraction:Double) {
        let f=max(0,min(0.99,fraction))
        let percent=formatter.string(from:NSNumber(value:f))
        progress.progress=Float(f); progress.accessibilityValue=percent; value.text=percent
    }
}

/// Retains the operation + artifact for as long as native Files owns it. UIKit's delegate itself is weak.
@available(iOS 13.0, *)
private final class OwnedExportPicker: UIDocumentPickerViewController, UIDocumentPickerDelegate {
    var ownedArtifact: DualRoundVideoExportArtifact?
    var result: ((Bool) -> Void)?
    var closing=false
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls:[URL]) {
        closing=true; let cb=result; result=nil; cb?(!urls.isEmpty)
    }
    func documentPickerWasCancelled(_ controller:UIDocumentPickerViewController) {
        closing=true; let cb=result; result=nil; cb?(false)
    }
    deinit { result?(false) }
}

private final class VisibleRoundExportOperation {
    let context:AccountContext
    let candidate:ExportCandidate
    let destination:ComposedRoundVideoDestination
    let completion:(UIActivity.ActivityType?,Bool)->Void
    let lifetime=MetaDisposable()
    let media=MetaDisposable()
    let recheck=MetaDisposable()
    private var exporter:DualRoundVideoExportJob?
    private var artifact:DualRoundVideoExportArtifact?
    private var authorized=false
    private var ended=false
    private var prepared=false
    private var began=false
    private var sourcePath:String?
    private var delivering=false
    private var reachedDestination=false
    private var ownerObserver:NSObjectProtocol?
    private weak var status:ExportProgressViewController?
    private weak var consumer:UIViewController?
    private var highest=0.0

    init(context:AccountContext,candidate:ExportCandidate,destination:ComposedRoundVideoDestination,
         completion:@escaping (UIActivity.ActivityType?,Bool)->Void) {
        self.context=context; self.candidate=candidate; self.destination=destination; self.completion=completion
    }

    func start() {
        if destination == .photos {
            DeviceAccess.authorizeAccess(to:.mediaLibrary(.save),presentationData:context.sharedContext.currentPresentationData.with { $0 },present:{ c,a in
                self.context.sharedContext.presentGlobalController(c,a)
            },openSettings:context.sharedContext.applicationBindings.openSettings,{ [self] granted in
                DispatchQueue.main.async {
                    guard !self.ended else { return }
                    if granted { self.showProgress() } else { self.finish(activity:nil,success:false) }
                }
            })
        } else { showProgress() }
    }
    private func showProgress() {
        guard !ended else { return }
        let strings=context.sharedContext.currentPresentationData.with { $0 }.strings
        let vc=ExportProgressViewController(heading:strings.Channel_NotificationLoading,cancelTitle:strings.Common_Cancel)
        status=vc
        vc.onStart={ [self] in observeAndFetch() }
        vc.onCancel={ [self] in cancel() }
        vc.onUnexpectedDismissal={ [weak self] in
            if let self, !self.delivering && !self.ended { self.cancel() }
        }
        context.sharedContext.applicationBindings.presentNativeController(vc)
        // A queued/failed presentation cannot start a hidden export. Do not retain a native controller indefinitely.
        DispatchQueue.main.asyncAfter(deadline:.now()+10) { [weak self] in
            if let self, !self.began && !self.ended { self.cancel() }
        }
    }

    private func authorization() -> Signal<Bool,NoError> {
        let root=context.sharedContext
        let a=context.account.id.int64
        let settings = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings))
        |> map { entry -> Bool in
            if let entry {
                guard let state=entry.get(ChatArchiveSettings.self), !state.isPasswordConfigured,
                      state.legacyLockPasswordHash == nil, state.passwordVerifier == nil, state.individuallyLockedPeers.isEmpty else { return false }
            }
            return true
        }
        // Initially admit only known-unprotected accounts; never treat an unreadable Keychain item
        // as absent, nor an old Archive privacy mirror or temporary unlock as export authority.
        let storedHidden = root.accountManager.sharedData(keys:[ApplicationSpecificSharedDataKeys.hiddenAccountsSettings])
        |> map { snapshot -> Bool in
            if let entry=snapshot.entries[ApplicationSpecificSharedDataKeys.hiddenAccountsSettings] {
                guard let settings=entry.get(HiddenAccountsSettings.self) else { return false }
                return !settings.isHidden(a)
            }
            return true
        }
        let identity=combineLatest(root.activeAccountContexts,root.appLockContext.isPasscodeLocked,HiddenAccountsSession.shared.stateSignal,storedHidden) |> map { accounts,locked,hidden,storedUnhidden in
            return accounts.primary === self.context && !locked && storedUnhidden && hidden.isResolved && !hidden.hiddenAccountIds.contains(a) && !hidden.revealBlocked
        }
        let validity=combineLatest(settings,ArchiveProtectionPresentationFence.state(accountId:a,accountPeerId:context.account.peerId),
                                   context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id:candidate.id)),
                                   context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id:candidate.id.peerId)))
        |> map { safe,fence,message,peer in
            return safe && (fence.revision == nil || fence.committed)
                && self.candidate.matches(message?._asMessage()) && ExportCandidate.peerAllowsExport(peer?._asPeer())
        }
        return combineLatest(identity,validity,root.applicationBindings.applicationInForeground)
        |> map { identity,validity,foreground in identity && validity && foreground }
        |> deliverOnMainQueue
        |> map { valid in valid && ArchivePasswordKeychain.definitelyAbsentForVisibleExport(peerId:self.context.account.peerId) }
    }

    private func observeAndFetch() {
        guard !ended else { return }
        began=true
        // Live revocation; fresh authoritative checks again after decoding and after the progress sheet goes away.
        lifetime.set(authorization().start(next:{ [weak self] allowed in
            guard let self, !self.ended else { return }
            if !allowed { self.cancel(); return }
            if !self.authorized { self.authorized=true; self.prepare() }
        }))
        // Inactive before handoff means even a temporary lock or account chooser must not finalize in the background.
        if !ended {
            ownerObserver=NotificationCenter.default.addObserver(forName:UIApplication.didEnterBackgroundNotification,object:nil,queue:.main) { [weak self] _ in self?.cancel() }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+10) { [weak self] in
            if let self, !self.authorized && !self.ended { self.cancel() }
        }
    }

    private func prepare() { fetch() }

    private func fetch() {
        let resource=EngineMediaResource(candidate.file.resource)
        let fetch=context.engine.resources.fetch(reference:candidate.reference.resourceReference(candidate.file.resource),
            userLocation:.peer(candidate.id.peerId),userContentType:MediaResourceUserContentType(file:candidate.file)).start()
        let d=(context.engine.resources.data(resource:resource,pathExtension:nil,waitUntilFetchStatus:true) |> deliverOnMainQueue).start(next:{ [weak self] data in
            guard let self, !self.ended, self.authorized else { return }
            if self.prepared {
                if !data.isComplete || self.sourcePath != data.path { self.cancel() }
                return
            }
            guard data.isComplete else { return }
            self.prepared=true; self.sourcePath=data.path
            self.exporter=DualRoundVideoSafeExporter.start(source:URL(fileURLWithPath:data.path),events:self.candidate.events,progress:{ [weak self] p in
                self?.display(0.2+0.79*p)
            },completion:{ [weak self] result in
                guard let self, !self.ended else { return }
                switch result {
                case let .success(artifact):
                    self.artifact=artifact; self.beforeHandoff()
                case .failure: self.deny()
                }
            })
        })
        let progress=(context.engine.resources.status(resource:resource) |> deliverOnMainQueue).start(next:{ [weak self] s in
            switch s {
            case let .Fetching(_,p), let .Paused(p): self?.display(Double(p)*0.2)
            case .Local: self?.display(0.2)
            case .Remote: break
            }
        })
        media.set(ActionDisposable { fetch.dispose(); d.dispose(); progress.dispose() })
        DispatchQueue.main.asyncAfter(deadline:.now()+180) { [weak self] in
            if let self, !self.prepared && !self.ended { self.deny() }
        }
    }
    private func display(_ f:Double) {
        guard !ended, f.isFinite else { return }
        highest=max(highest,f); status?.update(highest)
    }

    private func beforeHandoff() {
        guard !ended, authorized, artifact != nil, let status else { deny(); return }
        delivering=true
        status.onUnexpectedDismissal=nil; status.onStart=nil; status.onCancel=nil
        status.dismiss(animated:true) { [self] in
            guard !self.ended else { return }
            self.recheck.set((self.authorization() |> take(1)).start(next:{ [weak self] valid in
                guard let self, !self.ended else { return }
                if valid { self.deliver() } else { self.cancel() }
            }))
            DispatchQueue.main.asyncAfter(deadline:.now()+10) { [weak self] in
                if let self, !self.reachedDestination && !self.ended { self.cancel() }
            }
        }
    }

    private func deliver() {
        guard !ended, authorized, let artifact, UIApplication.shared.applicationState == .active,
              ArchivePasswordKeychain.definitelyAbsentForVisibleExport(peerId:context.account.peerId),
              HiddenAccountsSession.shared.state.isResolved,
              !HiddenAccountsSession.shared.state.hiddenAccountIds.contains(context.account.id.int64)
              else { cancel(); return }
        reachedDestination=true
        switch destination {
        case .photos:
            PHPhotoLibrary.shared().performChanges({
                PHAssetCreationRequest.forAsset().addResource(with:.video,fileURL:artifact.movieURL,options:nil)
            },completionHandler:{ [self,artifact] ok,error in
                _=artifact // Hold through Photos import even when the user locks/backgrounds the application.
                DispatchQueue.main.async { self.finish(activity:nil,success:ok && error == nil,showError:!ok || error != nil) }
            })
        case .files:
            if #available(iOS 14.0, *) {
                let picker=OwnedExportPicker(forExporting:[artifact.movieURL],asCopy:true)
                picker.ownedArtifact=artifact; picker.delegate=picker
                picker.result={ [self] success in finish(activity:nil,success:success) }
                consumer=picker
                context.sharedContext.applicationBindings.presentNativeController(picker)
            } else { deny() }
        case .share:
            let share=UIActivityViewController(activityItems:[artifact.movieURL],applicationActivities:nil)
            share.completionWithItemsHandler={ [self,artifact] type,done,_,error in
                _=artifact
                DispatchQueue.main.async { self.finish(activity:type,success:done && error == nil,showError:error != nil) }
            }
            if let source=context.sharedContext.mainWindow?.hostView.containerView {
                share.popoverPresentationController?.sourceView=source
                share.popoverPresentationController?.sourceRect=CGRect(x:source.bounds.midX,y:source.bounds.maxY-1,width:1,height:1)
            }
            consumer=share
            context.sharedContext.applicationBindings.presentNativeController(share)
        }
    }
    func cancel() { finish(activity:nil,success:false) }
    private func deny() { finish(activity:nil,success:false,showError:true) }
    private func finish(activity:UIActivity.ActivityType?,success:Bool,showError:Bool=false) {
        guard !ended else { return }; ended=true; exporter?.cancel(); exporter=nil
        lifetime.dispose(); media.dispose(); recheck.dispose()
        if let ownerObserver { NotificationCenter.default.removeObserver(ownerObserver); self.ownerObserver=nil }
        let progress=status; progress?.onStart=nil; progress?.onCancel=nil; progress?.onUnexpectedDismissal=nil
        // The consumer additionally retains the artifact through its callback/deinit. Never remove a URL
        // while Photos, Files or a share extension may still be asynchronously reading it.
        artifact=nil
        let report={ [self] in if showError { presentVideoExportUnavailable(context:context) }; completion(activity,success) }
        if let progress, progress.presentingViewController != nil { progress.dismiss(animated:true,completion:report) }
        else if let consumer, !success, consumer.presentingViewController != nil { consumer.dismiss(animated:true,completion:report) }
        else { report() }
    }
    deinit {
        if let ownerObserver { NotificationCenter.default.removeObserver(ownerObserver) }
        lifetime.dispose(); media.dispose(); recheck.dispose(); exporter?.cancel()
    }
}
