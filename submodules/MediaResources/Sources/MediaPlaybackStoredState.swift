import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences

public final class MediaPlaybackStoredState: Codable {
    public let timestamp: Double
    public let playbackRate: AudioPlaybackRate
    
    public init(timestamp: Double, playbackRate: AudioPlaybackRate) {
        self.timestamp = timestamp
        self.playbackRate = playbackRate
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.timestamp = try container.decode(Double.self, forKey: "timestamp")
        self.playbackRate = AudioPlaybackRate(rawValue: try container.decode(Int32.self, forKey: "playbackRate"))
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(self.timestamp, forKey: "timestamp")
        try container.encode(self.playbackRate.rawValue, forKey: "playbackRate")
    }
}

/// The exact first effective playable file used by the message media playlist,
/// only for ordinary cloud voice/circle messages. Check raw protection flags;
/// a display/copy preference must not relax local checkpoint privacy.
public func bananaVoiceCheckpointFile(_ message: EngineRawMessage) -> TelegramMediaFile? {
    guard message.id.namespace == Namespaces.Message.Cloud,
          message.id.peerId.namespace != Namespaces.Peer.SecretChat,
          message.minAutoremoveOrClearTimeout == nil, !message.containsSecretMedia,
          !message.flags.contains(.CopyProtected) else { return nil }
    if let group = message.peers[message.id.peerId] as? TelegramGroup, group.flags.contains(.copyProtectionEnabled) { return nil }
    if let channel = message.peers[message.id.peerId] as? TelegramChannel, channel.flags.contains(.copyProtectionEnabled) { return nil }
    var firstFile: TelegramMediaFile?
    for media in message.effectiveMedia {
        if let file = media as? TelegramMediaFile {
            firstFile = file
            break
        } else if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content, let file = content.file {
            firstFile = file
            break
        } else if let poll = media as? TelegramMediaPoll, let file = poll.attachedMedia as? TelegramMediaFile {
            firstFile = file
            break
        }
    }
    guard let firstFile else { return nil }
    // Match the player's first audio/video attribute rather than accepting a
    // later unrelated media item or ambiguous mixed attributes.
    for attribute in firstFile.attributes {
        switch attribute {
        case let .Audio(isVoice, _, _, _, _):
            return isVoice ? firstFile : nil
        case let .Video(_, _, flags, _, _, _, _):
            return flags.contains(.instantRoundVideo) ? firstFile : nil
        default: break
        }
    }
    return nil
}

public func mediaPlaybackStoredState(engine: TelegramEngine, messageId: EngineMessage.Id, voiceCheckpointOnly: Bool = false) -> Signal<MediaPlaybackStoredState?, NoError> {
    return engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId))
    |> map { message -> MediaPlaybackStoredState? in
        guard let message else {
            return nil
        }
        // The message was already fetched by this helper; no extra query is
        // necessary to reject a protected/expired legacy voice checkpoint.
        let voiceFile = voiceCheckpointOnly ? bananaVoiceCheckpointFile(message._asMessage()) : nil
        if voiceCheckpointOnly, voiceFile == nil { return nil }
        for attribute in message.attributes {
            if let attribute = attribute as? DerivedDataMessageAttribute {
                guard let state = attribute.data["mps"]?.get(MediaPlaybackStoredState.self) else { return nil }
                if voiceCheckpointOnly,
                   !BananaVoiceResumePolicy.isValidStoredCheckpoint(duration: voiceFile?.duration, timestamp: state.timestamp, rate: state.playbackRate.doubleValue) { return nil }
                return state
            }
        }
        return nil
    }
}

public func updateMediaPlaybackStoredStateInteractively(engine: TelegramEngine, messageId: EngineMessage.Id, state: MediaPlaybackStoredState?) -> Signal<Never, NoError> {
    return engine.messages.updateLocallyDerivedData(messageId: messageId, update: { data in
        var data = data
        if let state, let entry = EngineCodableEntry(state) {
            data["mps"] = entry
        } else {
            data.removeValue(forKey: "mps")
        }
        return data
    })
}
