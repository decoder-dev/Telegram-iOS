"""Release source contracts only, not native tests."""
from pathlib import Path
root=Path(__file__).resolve().parents[2]
read=lambda path: (root/path).read_text()
op=read("submodules/SaveToCameraRoll/Sources/ComposedRoundVideoExport.swift")
camera=read("submodules/SaveToCameraRoll/Sources/SaveToCameraRoll.swift")
share=read("submodules/ShareController/Sources/ExternalShare.swift")
screen=read("submodules/TelegramUI/Components/ShareScreen/Sources/ShareScreen.swift")
files=read("submodules/TelegramUI/Sources/SaveMediaToFiles.swift")
chat=read("submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift")
keychain=read("submodules/TelegramUIPreferences/Sources/ArchivePasswordKeychain.swift")
preferences=read("submodules/TelegramUIPreferences/Sources/ChatArchiveSettings.swift")
build=read("submodules/SaveToCameraRoll/BUILD")
checks = {
    "no new Postbox ownership": "import Postbox" not in op and "//submodules/Postbox" not in build and "sharedData(keys:" not in op,
    "engine wrappers for message and peer": "func matches(_ message: EngineMessage?)" in op and "peerAllowsExport(_ peer: EnginePeer?)" in op and "message.enginePeers[id.peerId]" in op and "candidate.matches(EngineMessage(message))" in op and "candidate.matches(message) && ExportCandidate.peerAllowsExport(peer)" in op,
    "strict stored protection adapters": "archiveSettingsPermitUnprotectedVisibleExport(engine:context.engine)" in op and "storedHiddenAccountPermitsVisibleExport(accountManager:root.accountManager,accountId:a)" in op and "guard let settings = entry.get(HiddenAccountsSettings.self) else { return false }" in preferences and "!state.isPasswordConfigured" in preferences,
    "proof disabled": "private let composedExportHasNativeProof = false" in op,
    "gate pre native operation": op.index("guard composedExportHasNativeProof, let candidate") < op.index("let op=VisibleRoundExportOperation"),
    "only immutable direct file": "message.media.count == 1" in op and "current.isEqual(to:file)" in op and "current.resource.id == file.resource.id" in op,
    "raw flags not copy bypass": ".CopyProtected" in op and op.count(".copyProtectionEnabled") == 2 and "!message.isCopyProtected()" not in op,
    "reject all expiry attributes": "AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute" in op,
    "monitor account/foreground/hidden": all(x in op for x in ["accounts.primary === self.context","applicationInForeground","hidden.isResolved","storedUnhidden","isPasscodeLocked"]),
    "exact Keychain absence": "SecItemCopyMatching(self.query(peerId: peerId) as CFDictionary, nil) == errSecItemNotFound" in keychain,
    "archive mirror pending fence": "ArchiveProtectionPresentationFence.state(" in op and "fence.revision == nil || fence.committed" in op and "!state.isPasswordConfigured" in preferences,
    "fresh recheck after HUD dismissal": "self.authorization() |> take(1)" in op and "status.dismiss(animated:false)" in op,
    "only original cache input stays in exporter": op.count("data.path")==3 and "DualRoundVideoSafeExporter.start(source:URL(fileURLWithPath:data.path)" in op,
    "no raw fallback branch": op.count("artifact.movieURL")==3 and "artifact.thumbnailURL" not in op and "fetchMediaData(" not in op and "copyItem(" not in op and "linkItem(" not in op,
    "raw helpers remain closed": camera.count("VideoRawExportPolicy.requiresComposition") >= 3 and "ComposedRound" not in camera,
    "actual Photos result": "success:ok && error == nil" in op and ".addResource(with:.video,fileURL:artifact.movieURL" in op,
    "safe Files retention": "picker.ownedArtifact=artifact" in op and "didPickDocumentsAt urls:[URL]" in op and "cb?(!urls.isEmpty)" in op,
    "safe share retention": "activityItems:[artifact.movieURL]" in op and "[self,artifact] type,done" in op and "success:done && error == nil" in op,
    "external selection denied unless single": "messages.count == 1" in op and "if let safeReference" in share and "if !shareAsLink" in share and "return .single(.done([]))" in share,
    "files route explicit": "presentComposedRoundVideoExport(context:context, reference:fileReference.abstract, destination:.files)" in files,
    "screen save completion checked": "destination:.photos,completion:" in screen and "if success { self.actionCompleted?(); self.close() }" in screen,
    "chat explicit actions": "destination:.photos,completion:" in chat and "destination:.files)" in chat and "if resourceAvailable, !isCopyProtected" in chat,
    "cancel revokes job": "exporter?.cancel()" in op and "didEnterBackgroundNotification" in op and "self.sourcePath != data.path" in op,
    "presentation proof not request": "handoff.confirmPresentation(" in op and "controller.viewIfLoaded?.window?.windowScene === scene" in op and "root.presentedViewController === controller" in op and "reachedDestination" not in op,
    "active original scene and idle presenter": "scene.activationState == .foregroundActive" in op and "owner.isKeyWindow" in op and "root.presentedViewController == nil" in op and "root.transitionCoordinator == nil" in op,
    "watchdog before dismissal": op.index("handoff.begin(now:now,timeout:10)") < op.index("if handoff.waitingForHandoff { cancel() }") < op.index("status.dismiss(animated:false)"),
    "revocation before claim unlinks artifact": "ownership == .revokeUnclaimedArtifact" in op and "artifact?.remove()" in op and "picker.ownedArtifact=nil" in op,
    "result after proof only": "guard handoff.acceptsNativeResult else" in op and "guard let self, self.handoff.acceptsPhotosResult" in op,
    "Photos missing callback releases operation": "completionHandler:{ [weak self,artifact]" in op and "deadline:.now()+120) { [self]" in op,
    "bounded late presentation": "root.present(controller,animated:false" in op and "if ended || root.presentedViewController !== controller" in op and "Self.dismissIfOwned(controller); return" in op,
    "no UI callback controls terminal cleanup": "let ownership=handoff.terminate()" in op and "lifetime.dispose(); media.dispose(); recheck.dispose()" in op and "completion:report" not in op and "sceneObserver" in op,
    "native progress accessible": "accessibilityPerformEscape()" in op and "greaterThanOrEqualToConstant:44" in op and "adjustsFontForContentSizeCategory" in op and "progress.accessibilityValue=percent" in op,
}
for name, passed in checks.items():
    assert passed, name
print("PASS",len(checks),"release source contracts; native UI/authorization/egress not run")
