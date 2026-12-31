import Foundation
import Postbox
import SwiftSignalKit

/// Simulator QA (`--ui-test --ui-test-fixture`): a signed-in account that exists only on the device.
///
/// Telegram's test servers no longer provision accounts for random `99966XYYYY` numbers (every code is
/// PHONE_CODE_INVALID), so the QA run cannot sign in anywhere. Instead this writes, into the `--ui-test` data
/// directory only, what a sign-in leaves behind: an `AuthorizedAccountState` for a made-up user, the account record
/// made current, and a few chats with messages, read states and one archived chat. The real app then opens it like
/// any account and draws its real screens from it.
///
/// It must never reach a server: the made-up account has no authorization, and a server's 401 would log it out. The
/// proxy settings are a SOCKS5 proxy on a closed loopback port (as `Tests/ComposerHarness` does), with the WebSocket
/// transport and its direct fallback off, so every connection is refused on the machine itself.
public func test_createOfflineFixtureAccount(
    rootPath: String,
    accountManager: AccountManager<TelegramAccountManagerTypes>,
    networkArguments: NetworkInitializationArguments,
    encryptionParameters: ValueBoxEncryptionParameters
) -> Signal<Never, NoError> {
    let hermeticProxy = accountManager.transaction { transaction -> AccountRecordId? in
        let _ = updateProxySettingsInteractively(transaction: transaction) { _ in
            let loopback = ProxyServerSettings(host: "127.0.0.1", port: 1, connection: .socks5(username: nil, password: nil))
            return ProxySettings(enabled: true, servers: [loopback], activeServer: loopback, useForCalls: false, webSocketTransportEnabled: false, webSocketFallbackToDirect: false)
        }
        let record = transaction.createAuth([.environment(AccountEnvironmentAttribute(environment: .production))])
        return record?.id
    }

    return hermeticProxy
    |> mapToSignal { recordId -> Signal<AccountResult, NoError> in
        guard let recordId else {
            return .complete()
        }
        return accountWithId(
            accountManager: accountManager,
            networkArguments: networkArguments,
            id: recordId,
            encryptionParameters: encryptionParameters,
            supplementary: true,
            isSupportUser: false,
            rootPath: rootPath,
            beginWithTestingEnvironment: false,
            backupData: nil,
            auxiliaryMethods: AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in
                return nil
            }, fetchResourceMediaReferenceHash: { _ in
                return .single(nil)
            }, prepareSecretThumbnailData: { _ in
                return nil
            }, backgroundUpload: { _, _, _ in
                return .single(nil)
            }),
            shouldKeepAutoConnection: false
        )
    }
    |> take(1)
    |> mapToSignal { result -> Signal<Never, NoError> in
        guard case let .unauthorized(account) = result else {
            return .complete()
        }
        return account.postbox.transaction { transaction -> Void in
            test_seedOfflineFixture(transaction: transaction, seedConfiguration: account.postbox.seedConfiguration, mediaBox: account.postbox.mediaBox, appVersion: networkArguments.appVersion)
            test_seedOfflineStickerPacks(transaction: transaction, mediaBox: account.postbox.mediaBox)
        }
        |> mapToSignal { _ -> Signal<Never, NoError> in
            return accountManager.transaction { transaction -> Void in
                switchToAuthorizedAccount(transaction: transaction, account: account, isSupportUser: false)
            }
            |> ignoreValues
        }
    }
}

private let fixtureSelfPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(777001))

private func test_seedOfflineStickerPacks(transaction: Transaction, mediaBox: MediaBox) {
    // The contrasting outlines make a cropped edge visible in simulator captures.
    let thumbnails: [(Int32, Int32, String)] = [
        (24, 24, "UklGRlAAAABXRUJQVlA4TEMAAAAvF8AFABcgEEhkcpt5M7FgAjf/I44kxIKJP8So+mOZ/9g7AkoiSXIGHz9f6d/f4xP6WUBE/yegpgVgbLHe9ScACzUNAA=="),
        (16, 32, "UklGRkwAAABXRUJQVlA4TD8AAAAvD8AHABcgEEhkcpt5M7FgAjf/I44kxIKJP8So+mOZ/9g7AmoaSYGuxt/5gxafPwiI6P8EeCiANpH2AKA1DwEA"),
        (32, 16, "UklGRkwAAABXRUJQVlA4TD8AAAAvH8ADABcgEEhkcpt5M7FgAjf/I44kxIKJP8So+mOZ/9g7AmoiSWGgxd/7o0ZnDgIi+j8BVhZyNQMA/IKrVgYA")
    ]
    let namespace = Namespaces.ItemCollection.CloudStickerPacks
    var collections: [(ItemCollectionId, ItemCollectionInfo, [ItemCollectionItem])] = []
    for index in 0 ..< 20 {
        let (width, height, encodedThumbnail) = thumbnails[index % thumbnails.count]
        guard let thumbnail = Data(base64Encoded: encodedThumbnail) else {
            continue
        }
        let packId = ItemCollectionId(namespace: namespace, id: 777100 + Int64(index))
        let fileId = 777200 + Int64(index)
        let resource = LocalFileMediaResource(fileId: fileId)
        mediaBox.storeResourceData(resource.id, data: thumbnail, synchronous: true)
        let file = TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: fileId),
            partialReference: nil,
            resource: resource,
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: "image/webp",
            size: Int64(thumbnail.count),
            attributes: [
                .Sticker(displayText: "⭐", packReference: .id(id: packId.id, accessHash: 0), maskData: nil),
                .ImageSize(size: PixelDimensions(width: width, height: height))
            ],
            alternativeRepresentations: []
        )
        let info = StickerPackCollectionInfo(id: packId, flags: [], accessHash: 0, title: "QA Pack \(index + 1)", shortName: "qa_pack_\(index + 1)", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 0, count: 1)
        let item = StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: fileId), file: file, indexKeys: [])
        collections.append((packId, info, [item]))
    }
    transaction.replaceItemCollections(namespace: namespace, itemCollections: collections)
}

#if targetEnvironment(simulator)
func test_usesOfflineAIComposer(account: Account) -> Bool {
    return account.peerId == fixtureSelfPeerId
        && CommandLine.arguments.contains("--ui-test")
        && CommandLine.arguments.contains("--ui-test-ai-composer")
}
#endif

public func test_showOfflineFixtureBirthday(account: Account) {
    guard CommandLine.arguments.contains("--ui-test"), account.peerId == fixtureSelfPeerId else {
        return
    }
    let calendar = Calendar.current
    let now = Date()
    let birthday = TelegramBirthday(day: Int32(calendar.component(.day, from: now)), month: Int32(calendar.component(.month, from: now)), year: nil)
    let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1001))
    account.stateManager.modifyContactBirthdays { _ in
        return [peerId: birthday]
    }
}

private func fixtureUser(_ id: Int64, _ firstName: String, _ lastName: String?, phone: String? = nil, profileColor: PeerNameColor? = nil, photo: [TelegramMediaImageRepresentation] = []) -> TelegramUser {
    // Postbox decodes zero as a missing hash. Keep the synthetic photo peer usable
    // by apiInputPeer after relaunch (offline AI style persistence and avatar gallery).
    let accessHash: TelegramPeerAccessHash? = photo.isEmpty ? nil : .personal(id)
    return TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)), accessHash: accessHash, firstName: firstName, lastName: lastName, username: nil, phone: phone, photo: photo, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: profileColor, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

private func fixtureChannel(_ id: Int64, _ title: String) -> TelegramChannel {
    return TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)), accessHash: nil, title: title, username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
}

private func test_seedOfflineFixture(transaction: Transaction, seedConfiguration: SeedConfiguration, mediaBox: MediaBox, appVersion: String) {
    // What a real sign-in does to a fresh postbox (`signUpWithName`): no chat list hole to fill, app settings, state.
    if let hole = seedConfiguration.initializeChatListWithHole.topLevel {
        transaction.replaceChatListHole(groupId: .root, index: hole.index, hole: nil)
    }
    if let hole = seedConfiguration.initializeChatListWithHole.groups {
        transaction.replaceChatListHole(groupId: Namespaces.PeerGroup.archive, index: hole.index, hole: nil)
    }
    initializedAppSettingsAfterLogin(transaction: transaction, appVersion: appVersion, syncContacts: false)

    let seedNews = CommandLine.arguments.contains("--ui-test-seed-news")
    let me = fixtureUser(777001, "Анна", "Смирнова", phone: "79991234567").withUpdatedFlags(seedNews ? [.isPremium] : [])
    // Four high-contrast blocks make the expanded photo's edges visible in recordings.
    let avatarResource = LocalFileMediaResource(fileId: 777301)
    var profilePhoto: [TelegramMediaImageRepresentation] = []
    if let avatarData = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAZ0lEQVR4nO3PMRGAMAwAwPhgRUBNsOIhDqqiUx2ACRyiIUO2v3sDH8c5Ws31tAoBAQEBAQEBAQEBAQEBAQEBAQEBAQEBgXLge3er685WAgICAgICAgICAgICAgICAgICAgICAgJZDfy0gzUe0dzyJgAAAABJRU5ErkJggg==") {
        mediaBox.storeResourceData(avatarResource.id, data: avatarData, synchronous: true)
        profilePhoto = [TelegramMediaImageRepresentation(
            dimensions: PixelDimensions(width: 64, height: 64), resource: avatarResource,
            progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false
        )]
    }
    let maria = fixtureUser(1001, "Мария", "Козлова", profileColor: .violet, photo: profilePhoto)
    let victor = fixtureUser(1002, "Виктор", "Кравцов")
    let alexey = fixtureUser(1003, "Алексей", "Морозов")
    let archivedUser = fixtureUser(1004, "Robin", "Park").withUpdatedUsername("tripfixture")
    let team = fixtureChannel(2001, "Команда BananaGram")
    let design = fixtureChannel(2003, "Дизайн-сообщество")
    let trip = fixtureChannel(2004, "Заметки о поездке")
    let scrollPeers: [TelegramChannel]
    if CommandLine.arguments.contains("--ui-test-seed-archive-gestures") {
        scrollPeers = (0..<15).map { fixtureChannel(Int64(3100 + $0), "QA Scroll Chat \($0 + 1)") }
        updateAppConfiguration(transaction: transaction, { configuration in
            var configuration = configuration
            configuration.data = .dictionary(["stories_posting": .string("enabled")])
            return configuration
        })
    } else {
        scrollPeers = []
    }
    let fixturePeers: [Peer] = [me, maria, victor, alexey, team, design, trip, archivedUser]
    updatePeersCustom(transaction: transaction, peers: fixturePeers + scrollPeers.map { $0 as Peer }, update: { _, updated in updated })
    // What a server would have filled in on first open: the users' cached data, and the three people as contacts, so a
    // private chat opens as one with a contact instead of waiting for data no server will send. A user's chat (Saved
    // Messages included) shows its history only once the business intro is known (`isPossibleIntroLoaded` in
    // ChatHistoryViewForLocation), and `CachedUserData()` leaves it `.unknown`: known-and-absent opens the chat. Empty
    // status settings are a contact's, with no report panel.
    let userIds: Set<PeerId> = [me.id, maria.id, victor.id, alexey.id, archivedUser.id]
    transaction.updatePeerCachedData(peerIds: userIds, update: { _, current in
        let data = (current as? CachedUserData) ?? CachedUserData()
        return data.withUpdatedBusinessIntro(nil).withUpdatedPeerStatusSettings(PeerStatusSettings())
    })
    // Playback scenarios provide local, synthetic media in the disposable simulator only.
    var trackResource: TelegramMediaResource = EmptyMediaResource()
    var trackSize: Int64?
    var roundVideo: TelegramMediaFile?
    #if targetEnvironment(simulator)
    if CommandLine.arguments.contains("--ui-test-media"), let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
        if let bytes = try? Data(contentsOf: documents.appendingPathComponent("profile.m4a")) {
            trackResource = LocalFileMediaResource(fileId: 777300, size: Int64(bytes.count))
            trackSize = Int64(bytes.count)
            mediaBox.storeResourceData(trackResource.id, data: bytes, synchronous: true)
        }
        if let bytes = try? Data(contentsOf: documents.appendingPathComponent("round.mp4")) {
            let resource = LocalFileMediaResource(fileId: 777302, size: Int64(bytes.count))
            mediaBox.storeResourceData(resource.id, data: bytes, synchronous: true)
            roundVideo = TelegramMediaFile(
                fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 777302),
                partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                mimeType: "video/mp4", size: Int64(bytes.count),
                attributes: [.FileName(fileName: "round.mp4"), .Video(duration: 8.0, size: PixelDimensions(width: 128, height: 128), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)],
                alternativeRepresentations: []
            )
        }
    }
    #endif
    let profileTrack = TelegramMediaFile(
        fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 777300),
        partialReference: nil,
        resource: trackResource,
        previewRepresentations: [],
        videoThumbnails: [],
        immediateThumbnailData: nil,
        mimeType: "audio/mp4",
        size: trackSize,
        attributes: [.FileName(fileName: "profile.m4a"), .Audio(isVoice: false, duration: 8, title: "Simulator Profile Track", performer: "QA Artist", waveform: nil)],
        alternativeRepresentations: []
    )
    transaction.updatePeerCachedData(peerIds: [maria.id], update: { _, current in
        return (current as? CachedUserData ?? CachedUserData()).withUpdatedSavedMusic(profileTrack)
    })
    #if targetEnvironment(simulator)
    test_cacheProfileTrack(transaction: transaction, peerId: maria.id, file: profileTrack)
    #endif
    transaction.replaceContactPeerIds([maria.id, victor.id, alexey.id])

    let now = Int32(Date().timeIntervalSince1970)
    let minute: Int32 = 60
    let day: Int32 = 24 * 60 * minute

    // (peer, archived, unread count, messages: (seconds ago, outgoing, text))
    typealias FixtureMessage = (ago: Int32, outgoing: Bool, text: String)
    typealias FixtureChat = (peer: Peer, archived: Bool, unread: Int, messages: [FixtureMessage])
    let baseChats: [FixtureChat] = [
        (maria as Peer, false, 2, [
            (52 * minute, true, "Привет! Как идёт работа над новым дизайном?"),
            (14 * minute, false, "Отлично, почти готово."),
            (3 * minute, false, "Жду фотографий с поездки 🙂")
        ]),
        (team as Peer, false, 4, [
            (3 * 60 * minute, false, "Сегодня созвон в 11:00."),
            (2 * 60 * minute, false, "Новый набор экранов готов."),
            (40 * minute, false, "Посмотрите список чатов и настройки."),
            (20 * minute, false, "Алексей: макеты обновлены")
        ]),
        (alexey as Peer, false, 0, [
            (day + 5 * 60 * minute, false, "Голосовое сообщение · 0:18"),
            (day + 4 * 60 * minute, true, "Спасибо, послушаю вечером")
        ]),
        (design as Peer, false, 1, [
            (day + 2 * 60 * minute, false, "Новые идеи для интерфейса")
        ]),
        (victor as Peer, false, 0, [
            (3 * day, false, "Пришли, пожалуйста, новые макеты"),
            (3 * day - 30 * minute, true, "Спасибо, посмотрю вечером")
        ]),
        (me as Peer, false, 0, [
            (4 * day, true, "Эскиз интерфейса"),
            (4 * day - 10 * minute, true, "Список чатов: системная типографика, компактные строки, единые отступы.")
        ]),
        (trip as Peer, true, 0, [
            (6 * day, false, "Фотографии с поездки — в альбоме.")
        ])
    ]
    var chats = baseChats
    // Explicit signature QA only. Keep the default fixture and its message IDs
    // unchanged. These are real local history records, not a mock view.
    let signatureMotionPhoto: TelegramMediaImage?
    #if targetEnvironment(simulator)
    if CommandLine.arguments.contains("--ui-test-signature-motion") {
        let older: [FixtureMessage] = (0 ..< 24).map { index in
            let texts = [
                "Signature QA: calm conversational rhythm.",
                "Проверяем читаемость текста и отступов в длинной переписке.",
                "A longer reply checks natural wrapping without hiding the composer."
            ]
            return ((Int32(90 + (24 - index) * 5) * minute), index % 2 == 0, texts[index % texts.count])
        }
        chats[0] = (baseChats[0].peer, baseChats[0].archived, baseChats[0].unread, older + [(60 * minute, false, "Signature photo card")] + baseChats[0].messages)
        // A real pin jump must move to a message not already on screen.
        // Keep Victor’s original first (pinned) message and append newer
        // local history only under this explicit simulator fixture.
        if let index = chats.firstIndex(where: { $0.peer.id == victor.id }) {
            let chat = chats[index]
            var later: [FixtureMessage] = []
            let age: Int32 = 3 * day
            for number in 1 ... 30 {
                let elapsedMinutes: Int32 = Int32(30 + number * 5)
                let elapsed: Int32 = elapsedMinutes * minute
                let ago: Int32 = age - elapsed
                let outgoing: Bool = number % 2 == 0
                let text: String = "Signature pin history " + String(number)
                later.append((ago: ago, outgoing: outgoing, text: text))
            }
            chats[index] = (chat.peer, chat.archived, chat.unread, chat.messages + later)
        }
        signatureMotionPhoto = profilePhoto.isEmpty ? nil : TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 777302), representations: profilePhoto, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    } else {
        signatureMotionPhoto = nil
    }
    #else
    signatureMotionPhoto = nil
    #endif
    chats.append((archivedUser as Peer, true, 0, [(8 * day, false, "Offline search fixture")]))
    for (index, peer) in scrollPeers.enumerated() {
        let ageInDays = Int32(index) + 7
        let message: FixtureMessage = (ageInDays * day, false, "Archive gesture fixture")
        let chat: FixtureChat = (peer, false, 0, [message])
        chats.append(chat)
    }

    var readStates: [PeerId: [MessageId.Namespace: PeerReadState]] = [:]
    // Cloud message ids of private chats and basic groups are global to the account (`globalMessageIdsPeerIdNamespaces`),
    // so they are numbered across those chats; a channel numbers its own. Overlapping ids left private chats loading.
    var nextGlobalId: Int32 = 1
    for chat in chats {
        let peerId = chat.peer.id
        let usesGlobalIds = peerId.namespace != Namespaces.Peer.CloudChannel
        // Saved Messages are threads keyed by the saved peer; a note written by the account is its own thread.
        let threadId: Int64? = peerId == fixtureSelfPeerId ? fixtureSelfPeerId.toInt64() : nil
        var storeMessages: [StoreMessage] = []
        var lastId: Int32 = 0
        var firstId: Int32 = 1
        for (index, message) in chat.messages.enumerated() {
            let idValue: Int32
            if usesGlobalIds {
                idValue = nextGlobalId
                nextGlobalId += 1
            } else {
                idValue = Int32(index + 1)
            }
            if index == 0 {
                firstId = idValue
            }
            lastId = idValue
            let id = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: idValue)
            // A channel post's author is the channel; a private chat's incoming message is the other user's.
            let authorId: PeerId = message.outgoing ? fixtureSelfPeerId : peerId
            var flags: StoreMessageFlags = []
            if !message.outgoing {
                flags.insert(.Incoming)
            }
            let video = peerId == alexey.id && index == 0 ? roundVideo : nil
            let photo = peerId == maria.id && message.text == "Signature photo card" ? signatureMotionPhoto : nil
            let tags: MessageTags = photo != nil ? [.photoOrVideo, .photo] : (video != nil ? .voiceOrInstantVideo : (peerId == victor.id && index == 0 ? .pinned : []))
            let media: [Media]
            if let photo {
                media = [photo]
            } else if let video {
                media = [video]
            } else {
                media = []
            }
            let attributes: [MessageAttribute] = peerId == maria.id && index == 0 ? [EditedMessageAttribute(date: now - 60, isHidden: false)] : []
            storeMessages.append(StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: now - message.ago, flags: flags, tags: tags, globalTags: [], localTags: [], forwardInfo: nil, authorId: authorId, text: video == nil ? message.text : "", attributes: attributes, media: media))
            if tags.contains(.pinned) {
                transaction.updatePeerCachedData(peerIds: [peerId], update: { _, current in
                    return (current as? CachedUserData ?? CachedUserData()).withUpdatedPinnedMessageId(id)
                })
            }
        }
        let _ = transaction.addMessages(storeMessages, location: .Random)
        // No history hole: the chat opens on these messages instead of waiting for a server.
        transaction.removeHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
        if let threadId {
            transaction.removeHole(peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
        }
        // The read mark sits `unread` messages before the last one (the ids are not contiguous across chats).
        let unreadFromIndex = max(0, chat.messages.count - chat.unread)
        let maxIncomingReadId: Int32 = unreadFromIndex == 0 ? max(0, firstId - 1) : (usesGlobalIds ? firstId + Int32(unreadFromIndex) - 1 : Int32(unreadFromIndex))
        readStates[peerId] = [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: maxIncomingReadId, maxOutgoingReadId: lastId, maxKnownId: lastId, count: Int32(chat.unread), markedUnread: false)]
        transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: chat.archived ? Namespaces.PeerGroup.archive : .root, pinningIndex: nil, minTimestamp: nil))
    }

    // A real forwarded link gives Saved Messages a second chat and a separate Links tab.
    let savedLink = "https://example.com/design"
    let savedLinkId = MessageId(peerId: me.id, namespace: Namespaces.Message.Cloud, id: nextGlobalId)
    let forwardedLink = StoreMessage(
        id: savedLinkId,
        customStableId: nil,
        globallyUniqueId: nil,
        groupingKey: nil,
        threadId: maria.id.toInt64(),
        timestamp: now - 60,
        flags: [],
        tags: .webPage,
        globalTags: [],
        localTags: [],
        forwardInfo: StoreMessageForwardInfo(authorId: maria.id, sourceId: nil, sourceMessageId: nil, date: now - 120, authorSignature: nil, psaType: nil, flags: []),
        authorId: me.id,
        text: savedLink,
        attributes: [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< savedLink.utf16.count, type: .Url)])],
        media: []
    )
    let _ = transaction.addMessages([forwardedLink], location: .Random)
    // Dedicated profile-scroll fixture, never part of the baseline screenshots.
    // Real Saved Messages history for this contact uses the account's cloud
    // message namespace with the contact's full peer ID as its thread ID.
    if CommandLine.arguments.contains("--ui-test-profile-saved-scroll") {
        var savedHistory: [StoreMessage] = []
        for index in 1 ... 36 {
            let timestamp = now - 600 + Int32(index * 10)
            savedHistory.append(StoreMessage(
                id: MessageId(peerId: me.id, namespace: Namespaces.Message.Cloud, id: nextGlobalId + Int32(index)),
                customStableId: nil,
                globallyUniqueId: nil,
                groupingKey: nil,
                threadId: maria.id.toInt64(),
                timestamp: timestamp,
                flags: [],
                tags: [],
                globalTags: [],
                localTags: [],
                forwardInfo: StoreMessageForwardInfo(authorId: maria.id, sourceId: nil, sourceMessageId: nil, date: timestamp - 60, authorSignature: nil, psaType: nil, flags: []),
                authorId: me.id,
                text: "Saved scroll item \(index)",
                attributes: [],
                media: []
            ))
        }
        let _ = transaction.addMessages(savedHistory, location: .Random)
        // With the existing signature-motion photo fixture, the other tab
        // resolves offline as well, so QA can switch to Media and return.
        if signatureMotionPhoto != nil {
            transaction.removeHole(peerId: maria.id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .tag(.photoOrVideo), range: 1 ... Int32.max)
            transaction.removeHole(peerId: maria.id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .tag(.photo), range: 1 ... Int32.max)
        }
    }
    let savedIndexBoundary = StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 0, messageId: 1)
    if let completeIndex = StoredPeerThreadCombinedState(PeerThreadCombinedState(validIndexBoundary: savedIndexBoundary)) {
        transaction.setPeerThreadCombinedState(peerId: me.id, state: completeIndex)
    }
    transaction.removeHole(peerId: me.id, threadId: maria.id.toInt64(), namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
    transaction.removeHole(peerId: me.id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .tag(.webPage), range: 1 ... Int32.max)
    transaction.removeHole(peerId: victor.id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .tag(.pinned), range: 1 ... Int32.max)
    transaction.resetIncomingReadStates(readStates)

    if let entry = CodableEntry(CachedRecentPeers(enabled: true, ids: [victor.id, alexey.id])) {
        transaction.putItemCacheEntry(id: cachedRecentPeersEntryId(), entry: entry)
    }

    if seedNews || CommandLine.arguments.contains("--ui-test-seed-free-news") {
        updateAppConfiguration(transaction: transaction) { configuration in
            var configuration = configuration
            configuration.data = .dictionary(["news_feed": .string("enabled")])
            return configuration
        }

        func feedEntry(peerId: PeerId) -> EngineFeedEntry? {
            let id = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1)
            guard let message = transaction.getMessage(id) else {
                return nil
            }
            return EngineFeedEntry(position: EngineFeedPosition(date: message.timestamp, peerId: peerId, id: id.id), messageIds: [id], groupingKey: nil)
        }
        if let post = feedEntry(peerId: team.id), let entry = CodableEntry(CachedForYouFeed(items: [.post(post)])) {
            transaction.putItemCacheEntry(id: forYouFeedCacheEntryId(), entry: entry)
        }
        if let post = feedEntry(peerId: design.id), let entry = CodableEntry(CachedAddedFeed(entries: [post], readMaxPosition: nil)) {
            transaction.putItemCacheEntry(id: addedFeedCacheEntryId(filterId: 0), entry: entry)
        }
    }

    transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: fixtureSelfPeerId, state: nil, invalidatedChannels: []))
}
