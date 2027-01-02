import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import PasscodeCore
import SwiftSignalKit
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import ShareController
import ShareScreen
import LegacyUI
import PeerInfoUI
import ShareItems
import ShareItemsImpl
import SettingsUI
import PasscodeUI
import OpenSSLEncryptionProvider
import AppLock
import AppLockState
import Intents
import UniformTypeIdentifiers
import OverlayStatusController
import PresentationDataUtils
import ChatImportUI
import ZipArchive
import ActivityIndicator
import DebugSettingsUI
import ManagedFile
import TelegramUIDeclareEncodables
import TelegramUIDeclareEncodables
import TelegramAccountAuxiliaryMethods
import PeerSelectionController
import ContextMenuScreen
import NavigationBarNode
import ContextUI
import ContextControllerImpl
import AlertComponent
import ComponentFlow

private var installedSharedLogger = false

private func setupSharedLogger(rootPath: String, path: String) {
    if !installedSharedLogger {
        installedSharedLogger = true
        Logger.setSharedLogger(Logger(rootPath: rootPath, basePath: path))
    }
}

private enum ShareAuthorizationError {
    case unauthorized
}

/// Read the on-disk record snapshot as well as the AccountManager transaction:
/// the extension's long-lived manager may retain an obsolete current record.
/// Hidden policy parsing is the same strict persisted policy used for WidgetKit.
private func shareVisibleAccounts(accountManager: AccountManager<TelegramAccountManagerTypes>, rootPath: String, expectedPrimary: AccountRecordId, candidates: Set<Int64>, permitsLock: ((PostboxAccessChallengeData) -> Bool)? = nil) -> Signal<Set<Int64>, NoError> {
    return accountManager.transaction { transaction in
        guard let (current, _) = transaction.getCurrent(), current == expectedPrimary,
              let snapshot = AccountManager<TelegramAccountManagerTypes>.sharePresentationSnapshot(basePath: rootPath + "/accounts-metadata"),
              transaction.getAccessChallengeData() == snapshot.challenge,
              permitsLock?(snapshot.challenge) ?? true else {
            return []
        }
        return shareExtensionVisibleAccountIds(expectedPrimary: expectedPrimary, currentId: snapshot.currentId,
            records: snapshot.records, hiddenEntry: transaction.getFreshSharedData(ApplicationSpecificSharedDataKeys.hiddenAccountsSettings), candidates: candidates)
    }
}

/// The common share coordinator supports other in-app providers that complete
/// without a status. An OS share must emit an explicit successful send status,
/// never turn an empty/cancelled preparation into a success indication.
private func requireExplicitShareDone(_ signal: Signal<ShareControllerExternalStatus, ShareControllerError>) -> Signal<ShareControllerExternalStatus, ShareControllerError> {
    return Signal { subscriber in
        let done = Atomic<Bool>(value: false)
        return signal.start(next: { status in
            if case .done = status { let _ = done.swap(true) }
            subscriber.putNext(status)
        }, error: subscriber.putError, completed: {
            if done.with({ $0 }) {
                subscriber.putCompletion()
            } else {
                subscriber.putError(.generic)
            }
        })
    }
}

/// Process-local, extension-only authorization. It does not modify global
/// app-lock state, grant Archive unlocks, or reveal hidden accounts.
private final class ShareExtensionAuthorization {
    let primary: AccountRecordId
    private let rootPath: String
    private let accountManager: AccountManager<TelegramAccountManagerTypes>
    private let boundary: SharePresentationBoundary.Observation
    private let admittedAccounts: Set<Int64>
    private let verified = Atomic<(ShareExtensionLockSnapshot, PostboxAccessChallengeData)?>(value: nil)

    init(primary: AccountRecordId, rootPath: String, accountManager: AccountManager<TelegramAccountManagerTypes>, admittedAccounts: Set<Int64>, boundary: SharePresentationBoundary.Observation) {
        self.boundary = boundary
        self.primary = primary
        self.rootPath = rootPath
        self.accountManager = accountManager
        self.admittedAccounts = admittedAccounts
    }

    func recordVerifiedChallenge(original: ShareExtensionLockSnapshot, challenge: PostboxAccessChallengeData) {
        let current = ShareExtensionLockSnapshot.read(rootPath: self.rootPath)
        guard current.matchesVerifiedChallenge(original: original, hasPasscode: challenge.isLockable) else { return }
        let _ = self.verified.swap((original, challenge))
    }

    func visibleAccounts(candidates: Set<Int64>) -> Signal<Set<Int64>, NoError> {
        guard self.boundary.isCurrent else { return .single([]) }
        return shareVisibleAccounts(accountManager: self.accountManager, rootPath: self.rootPath, expectedPrimary: self.primary, candidates: candidates.union([self.primary.int64]).intersection(self.admittedAccounts), permitsLock: { challenge in
            let current = ShareExtensionLockSnapshot.read(rootPath: self.rootPath)
            if current.permitsWithoutChallenge(hasPasscode: challenge.isLockable) { return true }
            return self.verified.with { receipt in
                guard let receipt, receipt.1 == challenge else { return false }
                return current.matchesVerifiedChallenge(original: receipt.0, hasPasscode: challenge.isLockable)
            }
        })
        |> map { self.boundary.isCurrent ? $0 : [] }
    }

    /// The display aliases are input data too: a redacted regular user must not return
    /// through a secret chat avatar or a linked monoforum name. Recheck actual Postbox
    /// peers, not just the peer object delivered by a search provider.
    func candidateIds(account: ShareControllerAccountContext, requested: Set<EnginePeer.Id>, threadIds: [EnginePeer.Id: Int64] = [:]) -> Signal<Set<EnginePeer.Id>?, NoError> {
        let id = account.accountId.int64
        return self.visibleAccounts(candidates: [id])
        |> mapToSignal { visible -> Signal<Set<EnginePeer.Id>?, NoError> in
            guard visible.contains(id) else { return .single(nil) }
            return account.stateManager.postbox.transaction { transaction -> Set<EnginePeer.Id>? in
                guard self.boundary.isCurrent, let policy = shareArchiveCandidatePolicy(transaction: transaction, accountPeerId: account.accountPeerId) else { return nil }
                var aliases: [EnginePeer.Id: Set<EnginePeer.Id>] = [:]
                for id in requested {
                    guard let raw = transaction.getFreshPeer(id) else { continue }
                    var ids: Set<EnginePeer.Id> = [id]
                    switch EnginePeer(raw) {
                    case let .secretChat(chat): ids.insert(chat.regularPeerId)
                    case let .channel(channel) where channel.isMonoForum:
                        if let linked = channel.linkedMonoforumId { ids.insert(linked) }
                        if let thread = threadIds[id] { ids.insert(EnginePeer.Id(thread)) }
                    default: break
                    }
                    aliases[id] = ids
                }
                let visible = shareArchiveCandidateIds(transaction: transaction, accountPeerId: account.accountPeerId, policy: policy, candidates: Set(aliases.values.flatMap { $0 }))
                return Set(aliases.compactMap { id, group in group.isSubset(of: visible) ? id : nil })
            }
            |> mapToSignal { ids -> Signal<Set<EnginePeer.Id>?, NoError> in
                guard let ids else { return .single(nil) }
                return self.visibleAccounts(candidates: [id]) |> map { $0.contains(id) ? ids : nil }
            }
        }
    }

    func permits(account: ShareControllerAccountContext, peerIds: [EnginePeer.Id], threadIds: [EnginePeer.Id: Int64] = [:]) -> Signal<Bool, NoError> {
        let requested = Set(peerIds)
        return self.candidateIds(account: account, requested: requested, threadIds: threadIds)
        |> map { visible in visible.map { requested.isSubset(of: $0) } ?? false }
    }

    var presentationIsCurrent: Bool { return self.boundary.isCurrent }

    /// System navigation that owns its own (non-projectable) recipient picker is available
    /// only for unprotected accounts. Protected accounts still use the normal filtered share.
    func allowsUnfilteredPicker(account: ShareControllerAccountContext) -> Signal<Bool, NoError> {
        return self.permits(account: account, peerIds: [])
        |> mapToSignal { allowed -> Signal<Bool, NoError> in
            guard allowed else { return .single(false) }
            return account.stateManager.postbox.transaction { tx in
                guard self.boundary.isCurrent, let policy = shareArchiveCandidatePolicy(transaction: tx, accountPeerId: account.accountPeerId) else { return false }
                return !policy.isPasswordConfigured
            }
        }
    }
}

private final class ShareControllerExtensionEnvironment: ShareControllerEnvironment {
    private let base: ShareControllerAppEnvironment
    private let accounts: [AccountContext]

    var presentationData: PresentationData {
        return self.base.presentationData
    }
    var updatedPresentationData: Signal<PresentationData, NoError> {
        return self.base.updatedPresentationData
    }
    var isMainApp: Bool {
        return false
    }
    var energyUsageSettings: EnergyUsageSettings {
        return self.base.energyUsageSettings
    }
    var mediaManager: MediaManager? {
        return self.base.mediaManager
    }

    init(sharedContext: SharedAccountContext, accounts: [AccountContext]) {
        self.base = ShareControllerAppEnvironment(sharedContext: sharedContext)
        self.accounts = accounts
    }

    func setAccountUserInterfaceInUse(id: AccountRecordId) -> Disposable {
        guard let account = self.accounts.first(where: { $0.account.id == id })?.account else {
            return EmptyDisposable
        }
        let shouldKeepConnection = account.network.shouldKeepConnection
        shouldKeepConnection.set(.single(true))
        return ActionDisposable {
            shouldKeepConnection.set(.single(false))
        }
    }

    func donateSendMessageIntent(account: ShareControllerAccountContext, peerIds: [EnginePeer.Id]) {
        // The generic coordinator calls this before the external send callback.
        // Donate only once that callback actually succeeds and passes a fresh gate.
    }

    func donateAfterAuthorizedSend(account: ShareControllerAccountContext, peerIds: [EnginePeer.Id], threadIds: [EnginePeer.Id: Int64], authorization: ShareExtensionAuthorization) {
        let _ = (authorization.permits(account: account, peerIds: peerIds, threadIds: threadIds)
        |> deliverOnMainQueue).start(next: { [weak self] allowed in
            guard allowed else { return }
            self?.base.donateSendMessageIntent(account: account, peerIds: peerIds)
        })
    }
}

public struct ShareRootControllerInitializationData {
    public let appBundleId: String
    public let appBuildType: TelegramAppBuildType
    public let appGroupPath: String
    public let apiId: Int32
    public let apiHash: String
    public let languagesCategory: String
    public let encryptionParameters: (Data, Data)
    public let appVersion: String
    public let bundleData: Data?
    public let useBetaFeatures: Bool
    public let makeTempContext: (AccountManager<TelegramAccountManagerTypes>, AppLockContext, TelegramApplicationBindings, InitialPresentationDataAndSettings, NetworkInitializationArguments) -> Signal<AccountContext, NoError>
    
    public init(appBundleId: String, appBuildType: TelegramAppBuildType, appGroupPath: String, apiId: Int32, apiHash: String, languagesCategory: String, encryptionParameters: (Data, Data), appVersion: String, bundleData: Data?, useBetaFeatures: Bool, makeTempContext: @escaping (AccountManager<TelegramAccountManagerTypes>, AppLockContext, TelegramApplicationBindings, InitialPresentationDataAndSettings, NetworkInitializationArguments) -> Signal<AccountContext, NoError>) {
        self.appBundleId = appBundleId
        self.appBuildType = appBuildType
        self.appGroupPath = appGroupPath
        self.apiId = apiId
        self.apiHash = apiHash
        self.languagesCategory = languagesCategory
        self.encryptionParameters = encryptionParameters
        self.appVersion = appVersion
        self.bundleData = bundleData
        self.useBetaFeatures = useBetaFeatures
        self.makeTempContext = makeTempContext
    }
}

private func extractTextFileHeader(path: String) -> String? {
    guard let file = ManagedFile(queue: nil, path: path, mode: .read) else {
        return nil
    }
    guard let size = file.getSize() else {
        return nil
    }
    
    let limit: Int64 = 3000
    
    var data = file.readData(count: Int(min(size, limit)))
    let additionalCapacity = min(10, max(0, Int(size) - data.count))
    
    for alignment in 0 ... additionalCapacity {
        if alignment != 0 {
            data.append(file.readData(count: 1))
        }
        if let text = String(data: data, encoding: .utf8) {
            return text
        } else {
            continue
        }
    }
    return nil
}

public class ShareRootControllerImpl {
    private let initializationData: ShareRootControllerInitializationData
    private let getExtensionContext: () -> NSExtensionContext?
    
    private var mainWindow: Window1?
    private var currentShareController: ShareScreen?
    private var currentPasscodeController: ViewController?
    private var isDismissed = false
    private var privacyObservation: SharePresentationBoundary.Observation?
    
    private let disposable = MetaDisposable()
    private let passcodeDisposable = MetaDisposable()
    private var observer1: AnyObject?
    private var observer2: AnyObject?
    
    private weak var navigationController: NavigationController?
    
    public var openUrl: (String) -> Void = { _ in }
    
    public init(initializationData: ShareRootControllerInitializationData, getExtensionContext: @escaping () -> NSExtensionContext?) {
        self.initializationData = initializationData
        self.getExtensionContext = getExtensionContext
        
        defaultNavigationBarImpl = { presentationData in
            return NavigationBarNode(presentationData: presentationData)
        }
        defaultNavigationBarTransitionRenderer = { bottom, top in
            return makeNavigationBarTransitionRenderer(bottom: bottom, top: top)
        }
        makeContextControllerImpl = { context, presentationData, configuration, recognizer, gesture, workaroundUseLegacyImplementation, disableScreenshots, hideReactionPanelTail in
            return ContextControllerImpl(
                context: context,
                presentationData: presentationData,
                configuration: configuration,
                recognizer: recognizer,
                gesture: gesture,
                workaroundUseLegacyImplementation: workaroundUseLegacyImplementation,
                disableScreenshots: disableScreenshots,
                hideReactionPanelTail: hideReactionPanelTail
            )
        }
    }
    
    deinit {
        self.disposable.dispose()
        self.passcodeDisposable.dispose()
        if let observer = self.observer1 {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = self.observer2 {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    
    public func loadView() {
        telegramUIDeclareEncodables()
    }
    
    public func viewWillAppear() {
    }
    
    public func viewWillDisappear() {
        self.privacyObservation?.revokeLocally()
        self.isDismissed = true
        self.disposable.dispose()
        self.passcodeDisposable.dispose()
        self.currentPasscodeController?.dismiss()
        self.currentPasscodeController = nil
    }
    
    public func viewDidLayoutSubviews(view: UIView, traitCollection: UITraitCollection) {
        if self.mainWindow == nil {
            let mainWindow = Window1(hostView: childWindowHostView(parent: view), statusBarHost: nil)
            mainWindow.hostView.eventView.backgroundColor = UIColor.clear
            mainWindow.hostView.eventView.isHidden = false
            self.mainWindow = mainWindow
            
            let bounds = view.bounds
            
            view.addSubview(mainWindow.hostView.containerView)
            mainWindow.hostView.containerView.frame = bounds
            
            let rootPath = rootPathForBasePath(self.initializationData.appGroupPath)
            performAppGroupUpgrades(appGroupPath: self.initializationData.appGroupPath, rootPath: rootPath)
            
            EngineTempBox.initializeShared(basePath: rootPath, processType: "share", launchSpecificId: Int64.random(in: Int64.min ... Int64.max))
            
            let logsPath = rootPath + "/logs/share-logs"
            let _ = try? FileManager.default.createDirectory(atPath: logsPath, withIntermediateDirectories: true, attributes: nil)
            
            setupSharedLogger(rootPath: rootPath, path: logsPath)
            
            let applicationBindings = TelegramApplicationBindings(isMainApp: false, appBundleId: self.initializationData.appBundleId, appBuildType: self.initializationData.appBuildType, containerPath: self.initializationData.appGroupPath, appSpecificScheme: "tg", openUrl: { [weak self] url in
                self?.openUrl(url)
            }, openUniversalUrl: { _, completion in
                completion.completion(false)
                return
            }, canOpenUrl: { _ in
                return false
            }, getTopWindow: {
                return nil
            }, displayNotification: { _ in
                
            }, applicationInForeground: .single(false), applicationIsActive: .single(false), clearMessageNotifications: { _ in
            }, pushIdleTimerExtension: {
                return EmptyDisposable
            }, openSettings: {
            }, openAppStorePage: {
            }, openSubscriptions: {
            }, registerForNotifications: { _ in }, requestSiriAuthorization: { _ in }, siriAuthorization: { return .notDetermined }, getWindowHost: {
                return nil
            }, presentNativeController: { _ in
            }, dismissNativeController: {
            }, getAvailableAlternateIcons: {
                return []
            }, getAlternateIconName: {
                return nil
            }, requestSetAlternateIconName: { _, f in
                f(false)
            }, forceOrientation: { _ in
            })
            
            let accountManager: AccountManager<TelegramAccountManagerTypes> = setupAccountManager(basePath: rootPath + "/accounts-metadata", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: false)
            initializeAccountManagement()
            
            do {
                let semaphore = DispatchSemaphore(value: 0)
                var loggingSettings = LoggingSettings.defaultSettings
                if self.initializationData.appBuildType == .internal {
                    loggingSettings = LoggingSettings(logToFile: true, logToConsole: false, redactSensitiveData: true)
                }
                let _ = (accountManager.transaction { transaction -> LoggingSettings? in
                    if let value = transaction.getSharedData(SharedDataKeys.loggingSettings)?.get(LoggingSettings.self) {
                        return value
                    } else {
                        return nil
                    }
                }).start(next: { value in
                    if let value {
                        loggingSettings = value
                    }
                    semaphore.signal()
                })
                semaphore.wait()
                
                Logger.shared.logToFile = loggingSettings.logToFile
                Logger.shared.logToConsole = loggingSettings.logToConsole
                Logger.shared.redactSensitiveData = loggingSettings.redactSensitiveData
            }
            
            var initialPresentationDataAndSettings: InitialPresentationDataAndSettings?
            let semaphore = DispatchSemaphore(value: 0)
            let systemUserInterfaceStyle: WindowUserInterfaceStyle
            if #available(iOSApplicationExtension 12.0, iOS 12.0, *) {
                systemUserInterfaceStyle = WindowUserInterfaceStyle(style: traitCollection.userInterfaceStyle)
            } else {
                systemUserInterfaceStyle = .light
            }
            let _ = currentPresentationDataAndSettings(accountManager: accountManager, systemUserInterfaceStyle: systemUserInterfaceStyle).start(next: { value in
                initialPresentationDataAndSettings = value
                semaphore.signal()
            })
            semaphore.wait()
            
            let presentationDataPromise = Promise<PresentationData>()
            
            let appLockContext = AppLockContextImpl(rootPath: rootPath, window: nil, rootController: nil, applicationBindings: applicationBindings, accountManager: accountManager, presentationDataSignal: presentationDataPromise.get(), lockIconInitialFrame: {
                return nil
            })
            let presentationData = initialPresentationDataAndSettings!.presentationData
            presentationDataPromise.set(.single(presentationData))
            
            var immediatePeerId: EnginePeer.Id?
            #if DEBUG
            // Xcode crashes
            immediatePeerId = nil
            #else
            if #available(iOS 13.2, *), let sendMessageIntent = self.getExtensionContext()?.intent as? INSendMessageIntent {
                if let contact = sendMessageIntent.recipients?.first, let handle = contact.customIdentifier, handle.hasPrefix("tg") {
                    let string = handle.suffix(from: handle.index(handle.startIndex, offsetBy: 2))
                    if let peerId = Int64(string) {
                        immediatePeerId = EnginePeer.Id(peerId)
                    }
                }
            }
            #endif
            
            /*let account: Signal<(SharedAccountContextImpl, Account, [AccountWithInfo]), ShareAuthorizationError> = internalContext.sharedContext.accountManager.transaction { transaction -> (SharedAccountContextImpl, LoggingSettings) in
                return (internalContext.sharedContext, transaction.getSharedData(SharedDataKeys.loggingSettings)?.get(LoggingSettings.self) ?? LoggingSettings.defaultSettings)
            }
            |> castError(ShareAuthorizationError.self)
            |> mapToSignal { sharedContext, loggingSettings -> Signal<(SharedAccountContextImpl, Account, [AccountWithInfo]), ShareAuthorizationError> in
                Logger.shared.logToFile = loggingSettings.logToFile
                Logger.shared.logToConsole = loggingSettings.logToConsole
                Logger.shared.redactSensitiveData = loggingSettings.redactSensitiveData
                
                return combineLatest(sharedContext.activeAccountsWithInfo, accountManager.transaction { transaction -> (Set<AccountRecordId>, EnginePeer.Id?) in
                    let accountRecords = Set(transaction.getRecords().map { record in
                        return record.id
                    })
                    let intentsSettings = transaction.getSharedData(ApplicationSpecificSharedDataKeys.intentsSettings)?.get(IntentsSettings.self) ?? IntentsSettings.defaultSettings
                    return (accountRecords, intentsSettings.account)
                })
                |> castError(ShareAuthorizationError.self)
                |> take(1)
                |> mapToSignal { primaryAndAccounts, validAccountIdsAndIntentsAccountId -> Signal<(SharedAccountContextImpl, Account, [AccountWithInfo]), ShareAuthorizationError> in
                    var (maybePrimary, accounts) = primaryAndAccounts
                    let (validAccountIds, intentsAccountId) = validAccountIdsAndIntentsAccountId
                    for i in (0 ..< accounts.count).reversed() {
                        if !validAccountIds.contains(accounts[i].account.id) {
                            accounts.remove(at: i)
                        }
                    }
                    
                    if let _ = immediatePeerId, let intentsAccountId = intentsAccountId {
                        for account in accounts {
                            if account.peer.id == intentsAccountId {
                                maybePrimary = account.account.id
                            }
                        }
                    }
                    
                    guard let primary = maybePrimary, validAccountIds.contains(primary) else {
                        return .fail(.unauthorized)
                    }
                    
                    guard let info = accounts.first(where: { $0.account.id == primary }) else {
                        return .fail(.unauthorized)
                    }
                    
                    return .single((sharedContext, info.account, Array(accounts)))
                }
            }
            |> take(1)*/
            
            let initializationData = self.initializationData
            
            let networkArguments = NetworkInitializationArguments(
                apiId: initializationData.apiId,
                apiHash: initializationData.apiHash,
                languagesCategory: initializationData.languagesCategory,
                appVersion: initializationData.appVersion,
                voipMaxLayer: 0,
                voipVersions: [],
                appData: .single(nil),
                externalRequestVerificationStream: .never(),
                externalRecaptchaRequestVerification: { _, _ in return .never() },
                autolockDeadine: .single(nil),
                encryptionProvider: OpenSSLEncryptionProvider(),
                deviceModelName: nil,
                useBetaFeatures: initializationData.useBetaFeatures,
                isICloudEnabled: false
            )
            
            let accountData: Signal<(ShareControllerEnvironment, ShareControllerAccountContext, [ShareControllerSwitchableAccount]), ShareAuthorizationError> = accountManager.accountRecords()
            |> take(1)
            |> castError(ShareAuthorizationError.self)
            |> mapToSignal { view -> Signal<(ShareControllerEnvironment, ShareControllerAccountContext, [ShareControllerSwitchableAccount]), ShareAuthorizationError> in
                guard let expectedPrimary = view.currentRecord?.id else { return .fail(.unauthorized) }
                return shareVisibleAccounts(accountManager: accountManager, rootPath: rootPath, expectedPrimary: expectedPrimary, candidates: Set(view.records.map { $0.id.int64 }))
                |> castError(ShareAuthorizationError.self)
                |> mapToSignal { visible -> Signal<(ShareControllerEnvironment, ShareControllerAccountContext, [ShareControllerSwitchableAccount]), ShareAuthorizationError> in
                    guard visible.contains(expectedPrimary.int64) else { return .fail(.unauthorized) }
                    return initializationData.makeTempContext(
                        accountManager, appLockContext, applicationBindings, initialPresentationDataAndSettings!, networkArguments
                    )
                    |> castError(ShareAuthorizationError.self)
                    |> mapToSignal { context -> Signal<(ShareControllerEnvironment, ShareControllerAccountContext, [ShareControllerSwitchableAccount]), ShareAuthorizationError> in
                        return context.sharedContext.activeAccountContexts
                        |> filter { $0.primary != nil }
                        |> take(1)
                        |> castError(ShareAuthorizationError.self)
                        |> mapToSignal { accounts -> Signal<(ShareControllerEnvironment, ShareControllerAccountContext, [ShareControllerSwitchableAccount]), ShareAuthorizationError> in
                            guard let primary = accounts.primary, primary.account.id == expectedPrimary else { return .fail(.unauthorized) }
                            let contexts = accounts.accounts.map { $0.1 }.filter { visible.contains($0.account.id.int64) }
                            return combineLatest(contexts.map { accountContext in
                                accountContext.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: accountContext.account.peerId))
                                |> map { peer -> (AccountContext, EnginePeer)? in
                                    return peer.flatMap { (accountContext, $0) }
                                }
                            })
                            |> castError(ShareAuthorizationError.self)
                            |> mapToSignal { candidates -> Signal<(ShareControllerEnvironment, ShareControllerAccountContext, [ShareControllerSwitchableAccount]), ShareAuthorizationError> in
                                return shareVisibleAccounts(accountManager: accountManager, rootPath: rootPath, expectedPrimary: expectedPrimary, candidates: Set(contexts.map { $0.account.id.int64 }))
                                |> castError(ShareAuthorizationError.self)
                                |> mapToSignal { currentVisible -> Signal<(ShareControllerEnvironment, ShareControllerAccountContext, [ShareControllerSwitchableAccount]), ShareAuthorizationError> in
                                    guard currentVisible.contains(expectedPrimary.int64) else { return .fail(.unauthorized) }
                                    let accounts = candidates.compactMap { item -> ShareControllerSwitchableAccount? in
                                        guard let (accountContext, peer) = item, currentVisible.contains(accountContext.account.id.int64) else { return nil }
                                        return ShareControllerSwitchableAccount(account: ShareControllerAppAccountContext(context: accountContext), peer: peer)
                                    }
                                    let environment = ShareControllerExtensionEnvironment(sharedContext: primary.sharedContext,
                                        accounts: contexts.filter { currentVisible.contains($0.account.id.int64) })
                                    return .single((environment, ShareControllerAppAccountContext(context: primary), accounts))
                                }
                            }
                        }
                    }
                }
            }

            let applicationInterface: Signal<(ShareControllerEnvironment, ShareControllerAccountContext, PostboxAccessChallengeData, [ShareControllerSwitchableAccount]), ShareAuthorizationError> = accountData
            |> mapToSignal { data -> Signal<(ShareControllerEnvironment, ShareControllerAccountContext, PostboxAccessChallengeData, [ShareControllerSwitchableAccount]), ShareAuthorizationError> in
                let (environment, context, otherAccounts) = data
                
                let limitsConfigurationAndContentSettings = TelegramEngine.EngineData(accountPeerId: context.stateManager.accountPeerId, postbox: context.stateManager.postbox).get(
                    TelegramEngine.EngineData.Item.Configuration.Limits(),
                    TelegramEngine.EngineData.Item.Configuration.ContentSettings(),
                    TelegramEngine.EngineData.Item.Configuration.App()
                )
                
                return combineLatest(accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.presentationPasscodeSettings]), limitsConfigurationAndContentSettings, accountManager.accessChallengeData())
                |> take(1)
                |> deliverOnMainQueue
                |> castError(ShareAuthorizationError.self)
                |> map { sharedData, limitsConfigurationAndContentSettings, data -> (ShareControllerEnvironment, ShareControllerAccountContext, PostboxAccessChallengeData, [ShareControllerSwitchableAccount]) in
                    updateLegacyLocalization(strings: environment.presentationData.strings)
                    
                    return (environment, context, data.data, otherAccounts)
                }
            }
            |> deliverOnMainQueue
            |> afterNext { [weak self] environment, context, accessChallengeData, otherAccounts in
                
                initializeLegacyComponents(application: nil, currentSizeClassGetter: { return .compact }, currentHorizontalClassGetter: { return .compact }, documentsPath: "", currentApplicationBounds: { return CGRect() }, canOpenUrl: { _ in return false}, openUrl: { _ in })
                setContextMenuControllerProvider { arguments in
                    return ContextMenuControllerImpl(arguments)
                }
                
                let allCandidateIds = Set(otherAccounts.map { $0.account.accountId.int64 }).union([context.accountId.int64])
                let cancelUnauthorized: () -> Void = { [weak self, weak view] in
                    guard let self, !self.isDismissed else { return }
                    // Covers the entire extension host, not just its peer grid: menus, sheets,
                    // selected tokens, snapshots and VoiceOver vanish before dismissal.
                    self.privacyObservation?.revokeLocally()
                    self.isDismissed = true
                    view?.accessibilityElementsHidden = true
                    view?.isUserInteractionEnabled = false
                    view?.isHidden = true
                    self.disposable.dispose()
                    self.passcodeDisposable.dispose()
                    self.getExtensionContext()?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
                }
                guard let boundary = SharePresentationBoundary.Observation(onInvalidation: cancelUnauthorized), boundary.isCurrent else { cancelUnauthorized(); return }
                self?.privacyObservation = boundary
                let authorization = ShareExtensionAuthorization(primary: context.accountId, rootPath: rootPath, accountManager: accountManager, admittedAccounts: allCandidateIds, boundary: boundary)
                let displayAuthorizedShare: () -> Void = {
                    guard boundary.isCurrent else { cancelUnauthorized(); return }
                    self?.observer1 = NotificationCenter.default.addObserver(forName: .NSExtensionHostWillResignActive, object: nil, queue: .main) { _ in cancelUnauthorized() }
                    self?.observer2 = NotificationCenter.default.addObserver(forName: .NSExtensionHostDidEnterBackground, object: nil, queue: .main) { _ in cancelUnauthorized() }
                    let currentLock = ShareExtensionLockSnapshot.read(rootPath: rootPath)
                    if currentLock.permitsWithoutChallenge(hasPasscode: accessChallengeData.isLockable), let delay = currentLock.remainingUntilAutomaticLock {
                        Queue.mainQueue().after(delay, { [weak self] in
                            guard let self, !self.isDismissed else { return }
                            cancelUnauthorized()
                        })
                    }
                    var cancelImpl: (() -> Void)?

                    let beginShareImpl: (Set<Int64>) -> Void = { visibleAccounts in
                        let requestUserInteraction: ([UnpreparedShareItemContent], ShareControllerAccountContext) -> Signal<[PreparedShareItemContent], ShareControllerError> = { content, selectedAccount in
                            return Signal { [weak self] subscriber in
                                guard let first = content.first else { subscriber.putError(.generic); return EmptyDisposable }
                                switch first {
                                    case let .contact(data):
                                        let controller = deviceContactInfoController(context: selectedAccount, environment: environment, subject: .filter(peer: nil, contactId: nil, contactData: data, completion: { peer, contactData in
                                            guard let phone = contactData.basicData.phoneNumbers.first?.value else { subscriber.putError(.generic); return }
                                            guard let vCardData = contactData.serializedVCard() else { subscriber.putError(.generic); return }
                                            subscriber.putNext([.media(.media(.standalone(media: TelegramMediaContact(firstName: contactData.basicData.firstName, lastName: contactData.basicData.lastName, phoneNumber: phone, peerId: nil, vCardData: vCardData))))])
                                            subscriber.putCompletion()
                                        }), completed: nil, cancelled: {
                                            cancelImpl?()
                                        })
                                        
                                        if let strongSelf = self, let window = strongSelf.mainWindow {
                                            controller.presentationArguments = ViewControllerPresentationArguments(presentationAnimation: .modalSheet)
                                            window.present(controller, on: .root)
                                        }
                                        break
                                }
                                return EmptyDisposable
                            } |> runOn(Queue.mainQueue())
                        }
                        
                        let sentItems: ([EnginePeer.Id], [EnginePeer.Id: Int64], [EnginePeer.Id: StarsAmount], [PreparedShareItemContent], ShareControllerAccountContext, Bool, String) -> Signal<ShareControllerExternalStatus, ShareControllerError> = { peerIds, threadIds, requireStars, contents, account, silently, additionalText in
                            guard !peerIds.isEmpty, !contents.isEmpty else { return .fail(.generic) }
                            return authorization.permits(account: account, peerIds: peerIds, threadIds: threadIds)
                            |> castError(ShareControllerError.self)
                            |> mapToSignal { permitted -> Signal<ShareControllerExternalStatus, ShareControllerError> in
                                guard permitted else { return .fail(.generic) }
                                return sentShareItems(accountPeerId: account.accountPeerId, postbox: account.stateManager.postbox, network: account.stateManager.network, stateManager: account.stateManager, auxiliaryMethods: makeTelegramAccountAuxiliaryMethods(uploadInBackground: nil), to: peerIds, threadIds: threadIds, requireStars: requireStars, items: contents, silently: silently, additionalText: additionalText, presentationIsCurrent: { authorization.presentationIsCurrent }, authorizePeer: { peerId in
                                    authorization.permits(account: account, peerIds: [peerId], threadIds: threadIds)
                                })
                                |> mapError { _ -> ShareControllerError in .generic }
                                |> map { value -> ShareControllerExternalStatus in
                                    return .progress(value)
                                }
                                |> then(.single(.done))
                                |> afterNext { status in
                                    if case .done = status, let environment = environment as? ShareControllerExtensionEnvironment {
                                        environment.donateAfterAuthorizedSend(account: account, peerIds: peerIds, threadIds: threadIds, authorization: authorization)
                                    }
                                }
                            }
                        }
                         
                        let extensionItems = self?.getExtensionContext()?.inputItems as? [NSExtensionItem] ?? []
                        let itemCount = max(1, extensionItems.reduce(0) { $0 + ($1.attachments?.count ?? 0) })

                        guard let appContext = context as? ShareControllerAppAccountContext else { return }
                        let shareController = ShareScreen(context: appContext.context, subject: .fromExternal(itemCount, { peerIds, threadIds, requireStars, additionalText, account, silently in
                            if let strongSelf = self, let inputItems = strongSelf.getExtensionContext()?.inputItems, !inputItems.isEmpty, !peerIds.isEmpty {
                                return requireExplicitShareDone(authorization.permits(account: account, peerIds: peerIds, threadIds: threadIds)
                                |> castError(ShareControllerError.self)
                                |> mapToSignal { permitted -> Signal<ShareControllerExternalStatus, ShareControllerError> in
                                    guard permitted else { return .fail(.generic) }
                                    guard let rawSignals = TGItemProviderSignals.itemSignals(forInputItems: inputItems) else { return .fail(.generic) }
                                    let preparationFinished = Atomic<Bool>(value: false)
                                    return preparedShareItems(postbox: account.stateManager.postbox, network: account.stateManager.network, to: peerIds[0], dataItems: rawSignals)
                                    |> filter { state in
                                        // Once preparation selected a terminal path, later item
                                        // emissions must not cancel/restart an already-authorized send.
                                        guard !preparationFinished.with({ $0 }) else { return false }
                                        switch state {
                                        case .done, .userInteractionRequired:
                                            return !preparationFinished.swap(true)
                                        case .preparing, .progress:
                                            return true
                                        }
                                    }
                                    |> map(Optional.init)
                                    |> `catch` { error -> Signal<PreparedShareItems?, ShareControllerError> in
                                        switch error {
                                            case .generic:
                                                return .fail(.generic)
                                            case let .fileTooBig(size):
                                                return .fail(.fileTooBig(size))
                                        }
                                    }
                                    |> mapToSignal { state -> Signal<ShareControllerExternalStatus, ShareControllerError> in
                                        guard let state = state else {
                                            return .fail(.generic)
                                        }
                                        switch state {
                                        case let .preparing(long):
                                            return .single(.preparing(long))
                                        case let .progress(value):
                                            return .single(.progress(value))
                                        case let .userInteractionRequired(value):
                                            return authorization.permits(account: account, peerIds: peerIds)
                                            |> castError(ShareControllerError.self)
                                            |> mapToSignal { permitted -> Signal<ShareControllerExternalStatus, ShareControllerError> in
                                                guard permitted else { return .fail(.generic) }
                                                return requestUserInteraction(value, account)
                                                |> mapToSignal { contents -> Signal<ShareControllerExternalStatus, ShareControllerError> in
                                                    return sentItems(peerIds, threadIds, requireStars, contents, account, silently, additionalText)
                                                }
                                            }
                                        case let .done(contents):
                                            return sentItems(peerIds, threadIds, requireStars, contents, account, silently, additionalText)
                                        }
                                    }
                                })
                            } else {
                                return .fail(.generic)
                            }
                        }), externalShare: false, externalConfiguration: ShareScreenExternalConfiguration(environment: environment, accounts: otherAccounts.compactMap { account in
                            guard visibleAccounts.contains(account.account.accountId.int64),
                                  let context = account.account as? ShareControllerAppAccountContext else { return nil }
                            return (context: context.context, peer: account.peer)
                        }, immediatePeerId: immediatePeerId, primaryAccountId: context.accountId,
                            authorizeAccounts: { authorization.visibleAccounts(candidates: allCandidateIds) },
                            authorizePeers: { context, peerIds in
                                authorization.permits(account: ShareControllerAppAccountContext(context: context), peerIds: peerIds)
                            }, visiblePeerIds: { context, ids in
                                authorization.candidateIds(account: ShareControllerAppAccountContext(context: context), requested: ids) |> map { $0 ?? [] }
                            }, allowsUnfilteredPicker: { context in
                                authorization.allowsUnfilteredPicker(account: ShareControllerAppAccountContext(context: context))
                            }, presentationIsCurrent: {
                                guard boundary.isCurrent else { cancelUnauthorized(); return false }
                                return true
                            }))
                        shareController.presentationArguments = ViewControllerPresentationArguments(presentationAnimation: .modalSheet)
                        shareController.dismissed = {
                            //inForeground.set(false)
                            self?.getExtensionContext()?.completeRequest(returningItems: nil, completionHandler: nil)
                        }
                        
                        var canShareToStory = false
                        var canSendInHighQuality = false
                        if let inputItems = self?.getExtensionContext()?.inputItems, inputItems.count == 1, let item = inputItems[0] as? NSExtensionItem, let attachments = item.attachments {
                            canShareToStory = !attachments.isEmpty
                            for attachment in attachments {
                                if attachment.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                                    canSendInHighQuality = true
                                } else if attachment.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                                } else {
                                    canShareToStory = false
                                }
                            }
                        }
                        
                        if canShareToStory {
                            shareController.canSendInHighQuality = canSendInHighQuality
                            shareController.shareStory = { [weak self] in
                                guard let self else {
                                    return
                                }
                                let _ = (authorization.permits(account: context, peerIds: [])
                                |> deliverOnMainQueue).startStandalone(next: { permitted in
                                guard permitted else { return }
                                if let inputItems = self.getExtensionContext()?.inputItems, inputItems.count == 1, let item = inputItems[0] as? NSExtensionItem, let attachments = item.attachments {
                                    let sessionId = Int64.random(in: 1000000 ..< .max)
                                    
                                    let storiesPath = rootPath + "/share/stories/\(sessionId)"
                                    do {
                                        try FileManager.default.createDirectory(atPath: rootPath + "/share/stories", withIntermediateDirectories: true)
                                        try FileManager.default.createDirectory(atPath: storiesPath, withIntermediateDirectories: false)
                                    } catch { cancelUnauthorized(); return }
                                    let succeeded = Atomic<Int>(value: 0)
                                    let dispatchGroup = DispatchGroup()
                                    for (index, attachment) in attachments.enumerated() {
                                        let image = attachment.hasItemConformingToTypeIdentifier(UTType.image.identifier)
                                        guard image || attachment.hasItemConformingToTypeIdentifier(UTType.movie.identifier) else { continue }
                                        let file = URL(fileURLWithPath: storiesPath).appendingPathComponent("\(index)." + (image ? "jpg" : "mp4"))
                                        dispatchGroup.enter()
                                        attachment.loadFileRepresentation(forTypeIdentifier: image ? UTType.image.identifier : UTType.movie.identifier, completionHandler: { source, error in
                                            defer { dispatchGroup.leave() }
                                            guard error == nil, let source else { return }
                                            do {
                                                try FileManager.default.copyItem(at: source, to: file)
                                                let _ = succeeded.modify { $0 + 1 }
                                            } catch { return }
                                        })
                                    }
                                    dispatchGroup.notify(queue: .main) {
                                        let _ = (authorization.permits(account: context, peerIds: [])
                                        |> deliverOnMainQueue).startStandalone(next: { stillPermitted in
                                            if stillPermitted && !attachments.isEmpty && succeeded.with({ $0 }) == attachments.count {
                                                do {
                                                    guard let epoch = SharePresentationBoundary.storyGeneration(metadataPath: rootPath + "/accounts-metadata", create: true), boundary.isCurrent else {
                                                        throw NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
                                                    }
                                                    try ShareStoryHandoff(account: context.accountId.int64, peer: context.accountPeerId.toInt64(), session: sessionId, epoch: epoch).write(directory: URL(fileURLWithPath: storiesPath))
                                                    guard boundary.isCurrent,
                                                          SharePresentationBoundary.storyGeneration(metadataPath: rootPath + "/accounts-metadata") == epoch,
                                                          boundary.isCurrent else { throw NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError) }
                                                    self.openUrl("tg://shareStory?session=\(sessionId)")
                                                    self.getExtensionContext()?.completeRequest(returningItems: nil, completionHandler: nil)
                                                } catch {
                                                    try? FileManager.default.removeItem(atPath: storiesPath)
                                                    cancelUnauthorized()
                                                }
                                            } else {
                                                // Remove only this extension-created temporary share.
                                                try? FileManager.default.removeItem(atPath: storiesPath)
                                                cancelUnauthorized()
                                            }
                                        })
                                    }
                                }
                                })
                            }
                        }
                        /*shareController.debugAction = {
                            guard let strongSelf = self else {
                                return
                            }
                            let presentationData = environment.presentationData
                            let navigationController = NavigationController(mode: .single, theme: NavigationControllerTheme(presentationTheme: presentationData.theme))
                            strongSelf.navigationController = navigationController
                            navigationController.viewControllers = [debugController(sharedContext: context.sharedContext, context: context)]
                            strongSelf.mainWindow?.present(navigationController, on: .root)
                        }*/
                        
                        cancelImpl = { [weak shareController] in
                            let controller: ViewController? = shareController
                            controller?.dismiss(completion: { [weak self] in
                                //inForeground.set(false)
                                self?.getExtensionContext()?.completeRequest(returningItems: nil, completionHandler: nil)
                            })
                        }
                        
                        if let strongSelf = self {
                            if let currentShareController = strongSelf.currentShareController {
                                currentShareController.dismiss()
                            }
                            if let navigationController = strongSelf.navigationController {
                                navigationController.dismiss(animated: false)
                            }
                            strongSelf.currentShareController = shareController
                            shareController.navigationPresentation = .default
                            let theme = NavigationControllerTheme(presentationTheme: environment.presentationData.theme)
                            let navigation = NavigationController(mode: .single, theme: NavigationControllerTheme(statusBar: theme.statusBar, navigationBar: theme.navigationBar, emptyAreaColor: .clear, separatorColor: theme.separatorColor, opaqueBackgroundColor: theme.opaqueBackgroundColor))
                            navigation.isOpaqueWhenInOverlay = false
                            navigation.keepsRootInPlaceUnderModals = true
                            navigation.setViewControllers([shareController], animated: false)
                            strongSelf.navigationController = navigation
                            strongSelf.mainWindow?.present(navigation, on: .root)
                        }
                    }
                    
                    let beginShare: () -> Void = { [weak self] in
                        let _ = (authorization.visibleAccounts(candidates: allCandidateIds)
                        |> deliverOnMainQueue).startStandalone(next: { visible in
                            guard let self, !self.isDismissed else { return }
                            guard visible.contains(context.accountId.int64) else { cancelUnauthorized(); return }
                            beginShareImpl(visible)
                        })
                    }
                    if let strongSelf = self, let inputItems = strongSelf.getExtensionContext()?.inputItems, inputItems.count == 1, let item = inputItems[0] as? NSExtensionItem, let attachments = item.attachments {
                        for attachment in attachments {
                            if attachment.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                                attachment.loadItem(forTypeIdentifier: UTType.fileURL.identifier, completionHandler: { result, error in
                                    Queue.mainQueue().async {
                                        guard let url = result as? URL, url.isFileURL else {
                                            beginShare()
                                            return
                                        }
                                        guard let fileName = url.pathComponents.last else {
                                            beginShare()
                                            return
                                        }
                                        let fileExtension = (fileName as NSString).pathExtension
                                        
                                        var archivePathValue: String?
                                        let _ = archivePathValue
                                        var otherEntries: [(SSZipEntry, String, TelegramEngine.HistoryImport.MediaType)] = []
                                        var mainFile: EngineTempBoxFile?
                                        
                                        let appConfiguration = context.appConfiguration
                                        
                                        if fileExtension.lowercased() == "zip" {
                                            let archivePath = url.path
                                            archivePathValue = archivePath
                                            
                                            guard let entries = SSZipArchive.getEntriesForFile(atPath: archivePath) else {
                                                beginShare()
                                                return
                                            }
                                            
                                            var mainFileNameExpressions: [String] = [
                                                "_chat\\.txt",
                                                "KakaoTalkChats\\.txt",
                                                "Talk_.*?\\.txt",
                                            ]
                                            
                                            if let data = appConfiguration.data, let dict = data["history_import_filters"] as? [String: Any] {
                                                if let zip = dict["zip"] as? [String: Any] {
                                                    if let patterns = zip["main_file_patterns"] as? [String] {
                                                        mainFileNameExpressions = patterns
                                                    }
                                                }
                                            }
                                            
                                            let mainFileNames: [NSRegularExpression] = mainFileNameExpressions.compactMap { string -> NSRegularExpression? in
                                                return try? NSRegularExpression(pattern: string)
                                            }
                                            
                                            var maybeMainFileName: String?
                                            mainFileLoop: for entry in entries {
                                                let entryFileName = entry.path.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "..", with: "_")
                                                let fullRange = NSRange(entryFileName.startIndex ..< entryFileName.endIndex, in: entryFileName)
                                                for expression in mainFileNames {
                                                    if expression.firstMatch(in: entryFileName, options: [], range: fullRange) != nil {
                                                        maybeMainFileName = entryFileName
                                                        break mainFileLoop
                                                    }
                                                }
                                            }
                                            
                                            guard let mainFileName = maybeMainFileName else {
                                                beginShare()
                                                return
                                            }
                                            
                                            let photoRegex = try! NSRegularExpression(pattern: ".*?\\.jpg")
                                            let videoRegex = try! NSRegularExpression(pattern: "[\\d]+-VIDEO-.*?\\.mp4")
                                            let stickerRegex = try! NSRegularExpression(pattern: "[\\d]+-STICKER-.*?\\.webp")
                                            let voiceRegex = try! NSRegularExpression(pattern: "[\\d]+-AUDIO-.*?\\.opus")
                                            
                                            do {
                                                for entry in entries {
                                                    let entryPath = entry.path.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "..", with: "_")
                                                    if entryPath.isEmpty {
                                                        continue
                                                    }
                                                    let tempFile = EngineTempBox.shared.tempFile(fileName: entryPath)
                                                    if entryPath == mainFileName {
                                                        if SSZipArchive.extractFileFromArchive(atPath: archivePath, filePath: entry.path, toPath: tempFile.path) {
                                                            mainFile = tempFile
                                                        }
                                                    } else {
                                                        let entryFileName = (entryPath as NSString).lastPathComponent
                                                        if !entryFileName.isEmpty {
                                                            let mediaType: TelegramEngine.HistoryImport.MediaType
                                                            let fullRange = NSRange(entryFileName.startIndex ..< entryFileName.endIndex, in: entryFileName)
                                                            if photoRegex.firstMatch(in: entryFileName, options: [], range: fullRange) != nil {
                                                                mediaType = .photo
                                                            } else if videoRegex.firstMatch(in: entryFileName, options: [], range: fullRange) != nil {
                                                                mediaType = .video
                                                            } else if stickerRegex.firstMatch(in: entryFileName, options: [], range: fullRange) != nil {
                                                                mediaType = .sticker
                                                            } else if voiceRegex.firstMatch(in: entryFileName, options: [], range: fullRange) != nil {
                                                                mediaType = .voice
                                                            } else {
                                                                mediaType = .file
                                                            }
                                                            otherEntries.append((entry, entryFileName, mediaType))
                                                        }
                                                    }
                                                }
                                            }
                                        } else if fileExtension.lowercased() == "txt" {
                                            var fileScanExpressions: [String] = [
                                                "^\\[LINE\\]",
                                            ]
                                            
                                            if let data = appConfiguration.data, let dict = data["history_import_filters"] as? [String: Any] {
                                                if let zip = dict["txt"] as? [String: Any] {
                                                    if let patterns = zip["patterns"] as? [String] {
                                                        fileScanExpressions = patterns
                                                    }
                                                }
                                            }
                                            
                                            let filePatterns: [NSRegularExpression] = fileScanExpressions.compactMap { string -> NSRegularExpression? in
                                                return try? NSRegularExpression(pattern: string)
                                            }
                                            
                                            if let mainFileTextHeader = extractTextFileHeader(path: url.path) {
                                                let fullRange = NSRange(mainFileTextHeader.startIndex ..< mainFileTextHeader.endIndex, in: mainFileTextHeader)
                                                var foundMatch = false
                                                for pattern in filePatterns {
                                                    if pattern.firstMatch(in: mainFileTextHeader, options: [], range: fullRange) != nil {
                                                        foundMatch = true
                                                        break
                                                    }
                                                }
                                                if !foundMatch {
                                                    beginShare()
                                                    return
                                                }
                                            } else {
                                                beginShare()
                                                return
                                            }
                                            
                                            let tempFile = EngineTempBox.shared.tempFile(fileName: "History.txt")
                                            if let _ = try? FileManager.default.copyItem(atPath: url.path, toPath: tempFile.path) {
                                                mainFile = tempFile
                                            } else {
                                                beginShare()
                                                return
                                            }
                                        }
                                        
                                        if let mainFile = mainFile, let mainFileHeader = extractTextFileHeader(path: mainFile.path) {
                                            let _ = mainFileHeader
                                            
                                            let presentationData = environment.presentationData
                                            let navigationController = NavigationController(mode: .single, theme: NavigationControllerTheme(presentationTheme: presentationData.theme))
                                            strongSelf.navigationController = navigationController
                                            navigationController.viewControllers = [ChatImportTempController(presentationData: environment.presentationData)]
                                            strongSelf.mainWindow?.present(navigationController, on: .root)
                                            
                                            if let mainWindow = strongSelf.mainWindow {
                                                attemptChatImport(
                                                    context: context,
                                                    getExtensionContext: strongSelf.getExtensionContext,
                                                    accountManager: accountManager,
                                                    appLockContext: appLockContext,
                                                    applicationBindings: applicationBindings,
                                                    initialPresentationDataAndSettings: initialPresentationDataAndSettings!,
                                                    networkInitializationArguments: networkArguments,
                                                    presentationData: environment.presentationData,
                                                    makeTempContext: initializationData.makeTempContext,
                                                    mainWindow: mainWindow,
                                                    navigationController: navigationController,
                                                    archivePathValue: archivePathValue,
                                                    mainFileHeader: mainFileHeader,
                                                    mainFile: mainFile,
                                                    otherEntries: otherEntries,
                                                    authorization: authorization,
                                                    beginShare: beginShare
                                                )
                                            } else {
                                                beginShare()
                                            }
                                        } else {
                                            beginShare()
                                            return
                                        }
                                    }
                                })
                                return
                            }
                        }
                        beginShare()
                    } else {
                        beginShare()
                    }
                }
                
                let displayShare: () -> Void = { [weak self] in
                    let _ = (authorization.visibleAccounts(candidates: allCandidateIds)
                    |> deliverOnMainQueue).startStandalone(next: { visible in
                        guard let self, !self.isDismissed else { return }
                        guard visible.contains(context.accountId.int64) else { cancelUnauthorized(); return }
                        displayAuthorizedShare()
                    })
                }

                guard self?.isDismissed == false else { return }
                let lockSnapshot = ShareExtensionLockSnapshot.read(rootPath: rootPath)
                if lockSnapshot.permitsWithoutChallenge(hasPasscode: accessChallengeData.isLockable) {
                    displayShare()
                    return
                }
                // A real configured challenge, not an automatically completed
                // .none challenge, can create the extension-local receipt.
                guard accessChallengeData.isLockable else { cancelUnauthorized(); return }

                let modalPresentation: Bool
                if #available(iOSApplicationExtension 13.0, iOS 13.0, *) {
                    modalPresentation = true
                } else {
                    modalPresentation = false
                }
                
                self?.passcodeDisposable.set(passcodeEntryController(
                    accountManager: accountManager,
                    applicationBindings: applicationBindings,
                    presentationData: environment.presentationData,
                    updatedPresentationData: .single(environment.presentationData),
                    statusBarHost: nil,
                    appLockContext: appLockContext,
                    animateIn: true,
                    modalPresentation: modalPresentation,
                    completion: { [weak self] value in
                        guard let self, !self.isDismissed else { return }
                        if value {
                            authorization.recordVerifiedChallenge(original: lockSnapshot, challenge: accessChallengeData)
                            displayShare()
                        } else {
                            Queue.mainQueue().after(0.5, { [weak self] in
                                //inForeground.set(false)
                                self?.getExtensionContext()?.completeRequest(returningItems: nil, completionHandler: nil)
                            })
                        }
                    }
                ).start(next: { controller in
                    guard let strongSelf = self, !strongSelf.isDismissed, let controller = controller else {
                        return
                    }
                    
                    if let currentPasscodeController = strongSelf.currentPasscodeController {
                        currentPasscodeController.dismiss()
                    }
                    strongSelf.currentPasscodeController = controller
                    strongSelf.mainWindow?.present(controller, on: .root)
                }))
            }
            
            self.disposable.set(applicationInterface.start(next: { _, _, _, _ in }, error: { [weak self] error in
                guard let strongSelf = self else {
                    return
                }
                let controller = AlertScreen(title: presentationData.strings.Share_AuthTitle, text: presentationData.strings.Share_AuthDescription, actions: [
                    .init(title: presentationData.strings.Common_OK, type: .default, action: {
                        //inForeground.set(false)
                        self?.getExtensionContext()?.completeRequest(returningItems: nil, completionHandler: nil)
                    })
                ], updatedPresentationData: (initial: presentationData, signal: .single(presentationData)))
                strongSelf.mainWindow?.present(controller, on: .root)
            }, completed: {}))
        }
    }
}

private func chatImportErrorAlertScreen(presentationData: PresentationData, text: String) -> AlertScreen {
    return AlertScreen(
        content: [
            AnyComponentWithIdentity(id: "title", component: AnyComponent(AlertTitleComponent(title: text)))
        ],
        actions: [
            .init(title: presentationData.strings.Common_OK, type: .default)
        ],
        updatedPresentationData: (initial: presentationData, signal: .single(presentationData))
    )
}

private func attemptChatImport(
    context: ShareControllerAccountContext,
    getExtensionContext: @escaping () -> NSExtensionContext?,
    accountManager: AccountManager<TelegramAccountManagerTypes>,
    appLockContext: AppLockContext,
    applicationBindings: TelegramApplicationBindings,
    initialPresentationDataAndSettings: InitialPresentationDataAndSettings,
    networkInitializationArguments: NetworkInitializationArguments,
    presentationData: PresentationData,
    makeTempContext: @escaping (AccountManager<TelegramAccountManagerTypes>, AppLockContext, TelegramApplicationBindings, InitialPresentationDataAndSettings, NetworkInitializationArguments) -> Signal<AccountContext, NoError>,
    mainWindow: Window1,
    navigationController: NavigationController,
    archivePathValue: String?,
    mainFileHeader: String,
    mainFile: EngineTempBoxFile,
    otherEntries: [(SSZipEntry, String, TelegramEngine.HistoryImport.MediaType)],
    authorization: ShareExtensionAuthorization,
    beginShare: @escaping () -> Void
) {
    let expectedPrimary = context.accountId
    let _ = (authorization.permits(account: context, peerIds: [])
    |> mapToSignal { permitted -> Signal<AccountContext, NoError> in
        guard permitted else {
            Queue.mainQueue().async { getExtensionContext()?.completeRequest(returningItems: nil, completionHandler: nil) }
            return .complete()
        }
        return makeTempContext(accountManager, appLockContext, applicationBindings, initialPresentationDataAndSettings, networkInitializationArguments)
    }
    |> mapToSignal { newContext -> Signal<AccountContext, NoError> in
        guard newContext.account.id == expectedPrimary else {
            Queue.mainQueue().async { getExtensionContext()?.completeRequest(returningItems: nil, completionHandler: nil) }
            return .complete()
        }
        return authorization.permits(account: ShareControllerAppAccountContext(context: newContext), peerIds: [])
        |> mapToSignal { permitted -> Signal<AccountContext, NoError> in
            guard permitted else {
                Queue.mainQueue().async { getExtensionContext()?.completeRequest(returningItems: nil, completionHandler: nil) }
                return .complete()
            }
            return .single(newContext)
        }
    }
    |> deliverOnMainQueue).start(next: { [mainWindow] context in
        context.account.resetStateManagement()
        context.account.shouldBeServiceTaskMaster.set(.single(.now))
        
        let importAccount = ShareControllerAppAccountContext(context: context)
        func checkedImportPeer(_ peerId: EnginePeer.Id) -> Signal<TelegramEngine.HistoryImport.CheckPeerImportResult, TelegramEngine.HistoryImport.CheckPeerImportError> {
            return authorization.permits(account: importAccount, peerIds: [peerId])
            |> castError(TelegramEngine.HistoryImport.CheckPeerImportError.self)
            |> mapToSignal { permitted -> Signal<TelegramEngine.HistoryImport.CheckPeerImportResult, TelegramEngine.HistoryImport.CheckPeerImportError> in
                guard permitted else { return .fail(.generic) }
                return context.engine.historyImport.checkPeerImport(peerId: peerId)
                |> mapToSignal { result -> Signal<TelegramEngine.HistoryImport.CheckPeerImportResult, TelegramEngine.HistoryImport.CheckPeerImportError> in
                    return authorization.permits(account: importAccount, peerIds: [peerId])
                    |> castError(TelegramEngine.HistoryImport.CheckPeerImportError.self)
                    |> mapToSignal { permitted in permitted ? .single(result) : .fail(.generic) }
                }
            }
        }
        let _ = (TelegramEngine.HistoryImport(postbox: context.account.stateManager.postbox, network: context.account.stateManager.network).getInfo(header: mainFileHeader)
        |> mapToSignal { parseInfo -> Signal<TelegramEngine.HistoryImport.ParsedInfo, TelegramEngine.HistoryImport.GetInfoError> in
            return authorization.permits(account: importAccount, peerIds: [])
            |> castError(TelegramEngine.HistoryImport.GetInfoError.self)
            |> mapToSignal { permitted in permitted ? .single(parseInfo) : .fail(.generic) }
        }
        |> mapToSignal { info in authorization.allowsUnfilteredPicker(account: importAccount) |> map { (info, $0) } }
        |> deliverOnMainQueue).start(next: { [weak mainWindow] parseInfo, normalPicker in
            func importPicker(_ params: PeerSelectionControllerParams, direct: Bool = false) -> PeerSelectionController {
                if normalPicker { return direct ? PeerSelectionControllerImpl(params) : context.sharedContext.makePeerSelectionController(params) }
                let mode: ShareFilteredPeerPicker.Mode = params.filter.contains(.onlyGroups) ? .importGroup : (params.filter.contains(.onlyPrivateChats) ? .importUser : .importEither)
                return ShareFilteredPeerPicker(context: context, mode: mode, title: presentationData.strings.ChatImport_Title, visible: { ids in
                    authorization.candidateIds(account: importAccount, requested: ids) |> map { $0 ?? [] }
                }, current: { authorization.presentationIsCurrent }, create: params.createNewGroup)
            }
            switch parseInfo {
            case let .group(groupTitle):
                var attemptSelectionImpl: ((EnginePeer) -> Void)?
                var createNewGroupImpl: (() -> Void)?
                
                let controller = importPicker(PeerSelectionControllerParams(context: context, filter: [.onlyGroups, .onlyManageable, .excludeDisabled, .doNotSearchMessages], hasContactSelector: false, hasGlobalSearch: false, title: presentationData.strings.ChatImport_Title, attemptSelection: { peer, _, _ in
                    attemptSelectionImpl?(peer)
                }, createNewGroup: {
                    createNewGroupImpl?()
                }, pretendPresentedInModal: true, selectForumThreads: false), direct: true)
                
                controller.customDismiss = {
                    //inForeground.set(false)
                    getExtensionContext()?.completeRequest(returningItems: nil, completionHandler: nil)
                }
                
                controller.peerSelected = { peer, _ in
                    attemptSelectionImpl?(peer)
                }
                
                controller.navigationPresentation = .default
                
                let beginWithPeer: (EnginePeer.Id) -> Void = { peerId in
                    let _ = (authorization.permits(account: ShareControllerAppAccountContext(context: context), peerIds: [peerId])
                    |> deliverOnMainQueue).startStandalone(next: { permitted in
                        guard permitted else { getExtensionContext()?.completeRequest(returningItems: nil, completionHandler: nil); return }
                        navigationController.view.endEditing(true)
                        navigationController.pushViewController(ChatImportActivityScreen(context: context, cancel: {
                            //inForeground.set(false)
                            getExtensionContext()?.completeRequest(returningItems: nil, completionHandler: nil)
                        }, peerId: peerId, archivePath: archivePathValue, mainEntry: mainFile, otherEntries: otherEntries, authorizeImportPeer: { actualId in authorization.permits(account: importAccount, peerIds: [actualId]) }, presentationIsCurrent: { authorization.presentationIsCurrent }))
                    })
                }
                
                attemptSelectionImpl = { peer in
                    var errorText: String?
                    if case let .channel(channel) = peer {
                        if channel.hasPermission(.changeInfo), (channel.flags.contains(.isCreator) || channel.adminRights != nil) {
                        } else {
                            errorText = presentationData.strings.ChatImport_SelectionErrorNotAdmin
                        }
                    } else if case let .legacyGroup(group) = peer {
                        switch group.role {
                        case .creator:
                            break
                        default:
                            errorText = presentationData.strings.ChatImport_SelectionErrorNotAdmin
                        }
                    } else {
                        errorText = presentationData.strings.ChatImport_SelectionErrorGroupGeneric
                    }
                    
                    if let errorText = errorText {
                        let controller = chatImportErrorAlertScreen(presentationData: presentationData, text: errorText)
                        mainWindow?.present(controller, on: .root)
                    } else {
                        controller.inProgress = true
                        let _ = (checkedImportPeer(peer.id)
                                 |> deliverOnMainQueue).start(next: { result in
                            controller.inProgress = false
                            
                            var errorText: String?
                            if case let .channel(channel) = peer {
                                if channel.hasPermission(.changeInfo), (channel.flags.contains(.isCreator) || channel.adminRights != nil) {
                                } else {
                                    errorText = presentationData.strings.ChatImport_SelectionErrorNotAdmin
                                }
                            } else if case let .legacyGroup(group) = peer {
                                switch group.role {
                                case .creator:
                                    break
                                default:
                                    errorText = presentationData.strings.ChatImport_SelectionErrorNotAdmin
                                }
                            } else if case .user = peer {
                            } else {
                                errorText = presentationData.strings.ChatImport_SelectionErrorGroupGeneric
                            }
                            
                            if let errorText = errorText {
                                let controller = chatImportErrorAlertScreen(presentationData: presentationData, text: errorText)
                                mainWindow?.present(controller, on: .root)
                            } else {
                                let text: String
                                switch result {
                                case .allowed:
                                    if let groupTitle = groupTitle {
                                        text = presentationData.strings.ChatImport_SelectionConfirmationGroupWithTitle(groupTitle, peer.debugDisplayTitle).string
                                    } else {
                                        text = presentationData.strings.ChatImport_SelectionConfirmationGroupWithoutTitle(peer.debugDisplayTitle).string
                                    }
                                case let .alert(textValue):
                                    text = textValue
                                }
                                let controller = AlertScreen(title: presentationData.strings.ChatImport_SelectionConfirmationAlertTitle, text: text, actions: [
                                    .init(title: presentationData.strings.Common_Cancel),
                                    .init(title: presentationData.strings.ChatImport_SelectionConfirmationAlertImportAction, type: .default, action: {
                                        beginWithPeer(peer.id)
                                    })
                                ], updatedPresentationData: (initial: presentationData, signal: .single(presentationData)))
                                mainWindow?.present(controller, on: .root)
                            }
                        }, error: { error in
                            controller.inProgress = false
                            
                            let errorText: String
                            switch error {
                            case .generic:
                                errorText = presentationData.strings.Login_UnknownError
                            case .chatAdminRequired:
                                errorText = presentationData.strings.ChatImportActivity_ErrorNotAdmin
                            case .invalidChatType:
                                errorText = presentationData.strings.ChatImportActivity_ErrorInvalidChatType
                            case .userBlocked:
                                errorText = presentationData.strings.ChatImportActivity_ErrorUserBlocked
                            case .limitExceeded:
                                errorText = presentationData.strings.ChatImportActivity_ErrorLimitExceeded
                            case .notMutualContact:
                                errorText = presentationData.strings.ChatImport_UserErrorNotMutual
                            }
                            let controller = chatImportErrorAlertScreen(presentationData: presentationData, text: errorText)
                            mainWindow?.present(controller, on: .root)
                        })
                    }
                }
                
                createNewGroupImpl = {
                    let resolvedGroupTitle: String
                    if let groupTitle = groupTitle {
                        resolvedGroupTitle = groupTitle
                    } else {
                        resolvedGroupTitle = "Group"
                    }
                    let controller = AlertScreen(configuration: AlertScreen.Configuration(actionAlignment: .vertical), title: presentationData.strings.ChatImport_CreateGroupAlertTitle, text: presentationData.strings.ChatImport_CreateGroupAlertText(resolvedGroupTitle).string, actions: [.init(title: presentationData.strings.ChatImport_CreateGroupAlertImportAction, type: .default, action: {
                        var signal: Signal<EnginePeer.Id?, NoError> = authorization.permits(account: importAccount, peerIds: [])
                        |> mapToSignal { permitted -> Signal<EnginePeer.Id?, NoError> in
                            guard permitted else { return .single(nil) }
                            return _internal_createSupergroup(postbox: context.account.stateManager.postbox, network: context.account.stateManager.network, stateManager: context.account.stateManager, title: resolvedGroupTitle, description: nil, username: nil, isForum: false, isForHistoryImport: true)
                            |> map(Optional.init)
                            |> `catch` { _ -> Signal<EnginePeer.Id?, NoError> in
                                return .single(nil)
                            }
                        }
                        
                        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                        let progressSignal = Signal<Never, NoError> { subscriber in
                            let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                            mainWindow?.present(controller, on: .root)
                            return ActionDisposable { [weak controller] in
                                Queue.mainQueue().async() {
                                    controller?.dismiss()
                                }
                            }
                        }
                        |> runOn(Queue.mainQueue())
                        |> delay(0.15, queue: Queue.mainQueue())
                        let progressDisposable = progressSignal.start()
                        
                        signal = signal
                        |> afterDisposed {
                            Queue.mainQueue().async {
                                progressDisposable.dispose()
                            }
                        }
                        let _ = (signal
                                 |> deliverOnMainQueue).start(next: { peerId in
                            if let peerId = peerId {
                                beginWithPeer(peerId)
                            } else {
                            }
                        })
                    }), .init(title: presentationData.strings.Common_Cancel)], updatedPresentationData: (initial: presentationData, signal: .single(presentationData)))
                    mainWindow?.present(controller, on: .root)
                }
                
                navigationController.viewControllers = [controller]
            case let .privateChat(title):
                var attemptSelectionImpl: ((EnginePeer) -> Void)?
                let controller = importPicker(PeerSelectionControllerParams(context: context, filter: [.onlyPrivateChats, .excludeDisabled, .doNotSearchMessages, .excludeSecretChats], hasChatListSelector: false, hasContactSelector: true, hasGlobalSearch: false, title: presentationData.strings.ChatImport_Title, attemptSelection: { peer, _, _ in
                    attemptSelectionImpl?(peer)
                }, pretendPresentedInModal: true, selectForumThreads: true))
                
                controller.customDismiss = {
                    //inForeground.set(false)
                    getExtensionContext()?.completeRequest(returningItems: nil, completionHandler: nil)
                }
                
                controller.peerSelected = { peer, _ in
                    attemptSelectionImpl?(peer)
                }
                
                controller.navigationPresentation = .default
                
                let beginWithPeer: (EnginePeer.Id) -> Void = { peerId in
                    let _ = (authorization.permits(account: ShareControllerAppAccountContext(context: context), peerIds: [peerId])
                    |> deliverOnMainQueue).startStandalone(next: { permitted in
                        guard permitted else { getExtensionContext()?.completeRequest(returningItems: nil, completionHandler: nil); return }
                        navigationController.view.endEditing(true)
                        navigationController.pushViewController(ChatImportActivityScreen(context: context, cancel: {
                            //inForeground.set(false)
                            getExtensionContext()?.completeRequest(returningItems: nil, completionHandler: nil)
                        }, peerId: peerId, archivePath: archivePathValue, mainEntry: mainFile, otherEntries: otherEntries, authorizeImportPeer: { actualId in authorization.permits(account: importAccount, peerIds: [actualId]) }, presentationIsCurrent: { authorization.presentationIsCurrent }))
                    })
                }
                
                attemptSelectionImpl = { [weak controller] peer in
                    controller?.inProgress = true
                    let _ = (checkedImportPeer(peer.id)
                             |> deliverOnMainQueue).start(next: { result in
                        controller?.inProgress = false
                        
                        let text: String
                        switch result {
                        case .allowed:
                            if let title = title {
                                text = presentationData.strings.ChatImport_SelectionConfirmationUserWithTitle(title, peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)).string
                            } else {
                                text = presentationData.strings.ChatImport_SelectionConfirmationUserWithoutTitle(peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)).string
                            }
                        case let .alert(textValue):
                            text = textValue
                        }
                        let controller = AlertScreen(title: presentationData.strings.ChatImport_SelectionConfirmationAlertTitle, text: text, actions: [
                            .init(title: presentationData.strings.Common_Cancel),
                            .init(title: presentationData.strings.ChatImport_SelectionConfirmationAlertImportAction, type: .default, action: {
                                beginWithPeer(peer.id)
                            })
                        ], updatedPresentationData: (initial: presentationData, signal: .single(presentationData)))
                        mainWindow?.present(controller, on: .root)
                    }, error: { error in
                        controller?.inProgress = false
                        
                        let errorText: String
                        switch error {
                        case .generic:
                            errorText = presentationData.strings.Login_UnknownError
                        case .chatAdminRequired:
                            errorText = presentationData.strings.ChatImportActivity_ErrorNotAdmin
                        case .invalidChatType:
                            errorText = presentationData.strings.ChatImportActivity_ErrorInvalidChatType
                        case .userBlocked:
                            errorText = presentationData.strings.ChatImportActivity_ErrorUserBlocked
                        case .limitExceeded:
                            errorText = presentationData.strings.ChatImportActivity_ErrorLimitExceeded
                        case .notMutualContact:
                            errorText = presentationData.strings.ChatImport_UserErrorNotMutual
                        }
                        let controller = chatImportErrorAlertScreen(presentationData: presentationData, text: errorText)
                        mainWindow?.present(controller, on: .root)
                    })
                }
                
                navigationController.viewControllers = [controller]
            case let .unknown(peerTitle):
                var attemptSelectionImpl: ((EnginePeer) -> Void)?
                var createNewGroupImpl: (() -> Void)?
                let controller = importPicker(PeerSelectionControllerParams(context: context, filter: [.excludeDisabled, .doNotSearchMessages], hasContactSelector: true, hasGlobalSearch: false, title: presentationData.strings.ChatImport_Title, attemptSelection: { peer, _, _ in
                    attemptSelectionImpl?(peer)
                }, createNewGroup: {
                    createNewGroupImpl?()
                }, pretendPresentedInModal: true, selectForumThreads: true))
                
                controller.customDismiss = {
                    //inForeground.set(false)
                    getExtensionContext()?.completeRequest(returningItems: nil, completionHandler: nil)
                }
                
                controller.peerSelected = { peer, _ in
                    attemptSelectionImpl?(peer)
                }
                
                controller.navigationPresentation = .default
                
                let beginWithPeer: (EnginePeer.Id) -> Void = { peerId in
                    let _ = (authorization.permits(account: ShareControllerAppAccountContext(context: context), peerIds: [peerId])
                    |> deliverOnMainQueue).startStandalone(next: { permitted in
                        guard permitted else { getExtensionContext()?.completeRequest(returningItems: nil, completionHandler: nil); return }
                        navigationController.view.endEditing(true)
                        navigationController.pushViewController(ChatImportActivityScreen(context: context, cancel: {
                            //inForeground.set(false)
                            getExtensionContext()?.completeRequest(returningItems: nil, completionHandler: nil)
                        }, peerId: peerId, archivePath: archivePathValue, mainEntry: mainFile, otherEntries: otherEntries, authorizeImportPeer: { actualId in authorization.permits(account: importAccount, peerIds: [actualId]) }, presentationIsCurrent: { authorization.presentationIsCurrent }))
                    })
                }
                
                attemptSelectionImpl = { [weak controller] peer in
                    controller?.inProgress = true
                    let _ = (checkedImportPeer(peer.id)
                             |> deliverOnMainQueue).start(next: { result in
                        controller?.inProgress = false
                        
                        var errorText: String?
                        if case let .channel(channel) = peer {
                            if channel.hasPermission(.changeInfo), (channel.flags.contains(.isCreator) || channel.adminRights != nil) {
                            } else {
                                errorText = presentationData.strings.ChatImport_SelectionErrorNotAdmin
                            }
                        } else if case let .legacyGroup(group) = peer {
                            switch group.role {
                            case .creator:
                                break
                            default:
                                errorText = presentationData.strings.ChatImport_SelectionErrorNotAdmin
                            }
                        } else if case .user = peer {
                        } else {
                            errorText = presentationData.strings.ChatImport_SelectionErrorGroupGeneric
                        }
                        
                        if let errorText = errorText {
                            let controller = chatImportErrorAlertScreen(presentationData: presentationData, text: errorText)
                            mainWindow?.present(controller, on: .root)
                        } else {
                            if case .user = peer {
                                let text: String
                                switch result {
                                case .allowed:
                                    if let title = peerTitle {
                                        text = presentationData.strings.ChatImport_SelectionConfirmationUserWithTitle(title, peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)).string
                                    } else {
                                        text = presentationData.strings.ChatImport_SelectionConfirmationUserWithoutTitle(peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)).string
                                    }
                                case let .alert(textValue):
                                    text = textValue
                                }
                                let controller = AlertScreen(title: presentationData.strings.ChatImport_SelectionConfirmationAlertTitle, text: text, actions: [
                                    .init(title: presentationData.strings.Common_Cancel),
                                    .init(title: presentationData.strings.ChatImport_SelectionConfirmationAlertImportAction, type: .default, action: {
                                        beginWithPeer(peer.id)
                                    })
                                ], updatedPresentationData: (initial: presentationData, signal: .single(presentationData)))
                                mainWindow?.present(controller, on: .root)
                            } else {
                                let text: String
                                switch result {
                                case .allowed:
                                    if let groupTitle = peerTitle {
                                        text = presentationData.strings.ChatImport_SelectionConfirmationGroupWithTitle(groupTitle, peer.debugDisplayTitle).string
                                    } else {
                                        text = presentationData.strings.ChatImport_SelectionConfirmationGroupWithoutTitle(peer.debugDisplayTitle).string
                                    }
                                case let .alert(textValue):
                                    text = textValue
                                }
                                let controller = AlertScreen(title: presentationData.strings.ChatImport_SelectionConfirmationAlertTitle, text: text, actions: [
                                    .init(title: presentationData.strings.Common_Cancel),
                                    .init(title: presentationData.strings.ChatImport_SelectionConfirmationAlertImportAction, type: .default, action: {
                                        beginWithPeer(peer.id)
                                    })
                                ], updatedPresentationData: (initial: presentationData, signal: .single(presentationData)))
                                mainWindow?.present(controller, on: .root)
                            }
                        }
                    }, error: { error in
                        controller?.inProgress = false
                        
                        let errorText: String
                        switch error {
                        case .generic:
                            errorText = presentationData.strings.Login_UnknownError
                        case .chatAdminRequired:
                            errorText = presentationData.strings.ChatImportActivity_ErrorNotAdmin
                        case .invalidChatType:
                            errorText = presentationData.strings.ChatImportActivity_ErrorInvalidChatType
                        case .userBlocked:
                            errorText = presentationData.strings.ChatImportActivity_ErrorUserBlocked
                        case .limitExceeded:
                            errorText = presentationData.strings.ChatImportActivity_ErrorLimitExceeded
                        case .notMutualContact:
                            errorText = presentationData.strings.ChatImport_UserErrorNotMutual
                        }
                        let controller = chatImportErrorAlertScreen(presentationData: presentationData, text: errorText)
                        mainWindow?.present(controller, on: .root)
                    })
                }
                
                createNewGroupImpl = {
                    let resolvedGroupTitle: String
                    if let groupTitle = peerTitle {
                        resolvedGroupTitle = groupTitle
                    } else {
                        resolvedGroupTitle = "Group"
                    }
                    let controller = AlertScreen(configuration: AlertScreen.Configuration(actionAlignment: .vertical), title: presentationData.strings.ChatImport_CreateGroupAlertTitle, text: presentationData.strings.ChatImport_CreateGroupAlertText(resolvedGroupTitle).string, actions: [.init(title: presentationData.strings.ChatImport_CreateGroupAlertImportAction, type: .default, action: {
                        var signal: Signal<EnginePeer.Id?, NoError> = authorization.permits(account: importAccount, peerIds: [])
                        |> mapToSignal { permitted -> Signal<EnginePeer.Id?, NoError> in
                            guard permitted else { return .single(nil) }
                            return _internal_createSupergroup(postbox: context.account.postbox, network: context.account.network, stateManager: context.account.stateManager, title: resolvedGroupTitle, description: nil, username: nil, isForum: false, isForHistoryImport: true)
                            |> map(Optional.init)
                            |> `catch` { _ -> Signal<EnginePeer.Id?, NoError> in
                                return .single(nil)
                            }
                        }
                        
                        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                        let progressSignal = Signal<Never, NoError> { subscriber in
                            let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                            mainWindow?.present(controller, on: .root)
                            return ActionDisposable { [weak controller] in
                                Queue.mainQueue().async() {
                                    controller?.dismiss()
                                }
                            }
                        }
                        |> runOn(Queue.mainQueue())
                        |> delay(0.15, queue: Queue.mainQueue())
                        let progressDisposable = progressSignal.start()
                        
                        signal = signal
                        |> afterDisposed {
                            Queue.mainQueue().async {
                                progressDisposable.dispose()
                            }
                        }
                        let _ = (signal
                                 |> deliverOnMainQueue).start(next: { peerId in
                            if let peerId = peerId {
                                beginWithPeer(peerId)
                            } else {
                            }
                        })
                    }), .init(title: presentationData.strings.Common_Cancel)], updatedPresentationData: (initial: presentationData, signal: .single(presentationData)))
                    mainWindow?.present(controller, on: .root)
                }
                
                navigationController.viewControllers = [controller]
            }
        }, error: { _ in
            beginShare()
        })
    })
}

private final class ShareControllerSwitchableAccount: Equatable {
    let account: ShareControllerAccountContext
    let peer: EnginePeer

    init(account: ShareControllerAccountContext, peer: EnginePeer) {
        self.account = account
        self.peer = peer
    }

    static func ==(lhs: ShareControllerSwitchableAccount, rhs: ShareControllerSwitchableAccount) -> Bool {
        if lhs.account !== rhs.account {
            return false
        }
        if lhs.peer != rhs.peer {
            return false
        }
        return true
    }
}
