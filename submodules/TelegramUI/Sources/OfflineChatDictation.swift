import Foundation
import AVFoundation
import Speech
import Display
import SwiftSignalKit
import TelegramAudio

/// Captures microphone buffers only for Apple's explicit on-device recognition path.
final class OfflineChatDictation {
    private let engine = AVAudioEngine()
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private let recognizer: SFSpeechRecognizer
    private let completion: (String?) -> Void
    private let audioSession = MetaDisposable()
    private var recognitionTask: SFSpeechRecognitionTask?
    private var hasTap = false
    private var isFinishing = false
    private var isComplete = false
    private var latestText = ""
    weak var prompt: ViewController?

    init(recognizer: SFSpeechRecognizer, completion: @escaping (String?) -> Void) {
        self.recognizer = recognizer
        self.completion = completion
        self.request.requiresOnDeviceRecognition = true
        self.request.shouldReportPartialResults = true
    }

    func start(audioSession: ManagedAudioSession, listening: @escaping () -> Void) {
        self.audioSession.set(audioSession.push(audioSessionType: .voiceMessageRecording(beginWithTone: false, pauseMusicOnRecording: true), activate: { [weak self] _ in
            Queue.mainQueue().async {
                guard let self, !self.isComplete, !self.hasTap else {
                    return
                }
                let input = self.engine.inputNode
                let format = input.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0 else {
                    self.complete(nil)
                    return
                }
                let request = self.request
                input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                    request.append(buffer)
                }
                self.hasTap = true
                do {
                    try self.engine.start()
                } catch {
                    self.complete(nil)
                    return
                }
                self.recognitionTask = self.recognizer.recognitionTask(with: request) { [weak self] result, error in
                    Queue.mainQueue().async {
                        guard let self, !self.isComplete else {
                            return
                        }
                        if let result {
                            self.latestText = result.bestTranscription.formattedString
                        }
                        if result?.isFinal == true || error != nil {
                            self.complete(self.latestText)
                        }
                    }
                }
                listening()
                Queue.mainQueue().after(50.0) { [weak self] in
                    self?.finish()
                }
            }
        }, deactivate: { [weak self] _ in
            return Signal { subscriber in
                Queue.mainQueue().async {
                    if let self, !self.isFinishing {
                        self.cancel()
                    }
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        }))
    }

    func finish() {
        guard !self.isComplete, !self.isFinishing else {
            return
        }
        self.isFinishing = true
        self.stopMicrophone()
        self.request.endAudio()
        Queue.mainQueue().after(2.0) { [weak self] in
            guard let self else {
                return
            }
            self.complete(self.latestText)
        }
    }

    func cancel() {
        guard !self.isComplete else {
            return
        }
        self.isComplete = true
        self.cleanUp()
    }

    private func stopMicrophone() {
        if self.hasTap {
            self.engine.stop()
            self.engine.inputNode.removeTap(onBus: 0)
            self.hasTap = false
        }
    }

    private func cleanUp() {
        self.stopMicrophone()
        self.recognitionTask?.cancel()
        self.recognitionTask = nil
        self.audioSession.dispose()
        self.prompt?.dismiss()
    }

    private func complete(_ text: String?) {
        guard !self.isComplete else {
            return
        }
        self.isComplete = true
        self.cleanUp()
        self.completion(text)
    }

    deinit {
        self.stopMicrophone()
        self.recognitionTask?.cancel()
        self.audioSession.dispose()
    }
}
