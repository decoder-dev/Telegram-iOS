"""Execute production scheduler and gate without loading audio models or accessing sensors."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[3]
component = ROOT / "submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/Sources"
scheduler = (component / "MessageTranscriptionScheduler.swift").read_text()
gate = (component / "LocalMessageTranscriptionGate.swift").read_text()
types = """
import Foundation
public struct TinyASRWord {}
public enum MessageServerReason { case unavailable }
public enum MessageTranscriber {
    public enum Outcome {
        case transcribed(language: String, text: String, words: [TinyASRWord])
        case server(MessageServerReason)
        case cancelled
    }
}
"""
cases = """
struct Key: Hashable {
    let account: Int
    let peer: Int64
    let thread: Int64
    let message: Int
}
final class Job {
    var cancelled = false
    let update: (String) -> Void
    let complete: (MessageTranscriber.Outcome) -> Void
    init(_ update: @escaping (String) -> Void, _ complete: @escaping (MessageTranscriber.Outcome) -> Void) {
        self.update = update; self.complete = complete
    }
}
let queue = DispatchQueue(label: "independent-transcription")
var starts: [Key] = []
var jobs: [Key:[Job]] = [:]
var stored: [(Key,String,Bool)] = []
var completed: [(Key, MessageTranscriptionScheduler<Key>.Outcome)] = []
let work = MessageTranscriptionScheduler<Key>(queue: queue, work: { key, partial, done in
    starts.append(key)
    let job = Job(partial, done); jobs[key, default: []].append(job)
    return { job.cancelled = true }
}, store: { key, text, _, final in stored.append((key,text,final)) }, failed: { _, _ in
    preconditionFailure("No automatic server fallback for locally requested transcription")
})
let a = Key(account: 1, peer: 9, thread: 10, message: 11)
let b = Key(account: 2, peer: 9, thread: 10, message: 11)
let c = Key(account: 1, peer: 9, thread: 20, message: 11)
func request(_ key: Key) { work.request(key) { completed.append((key,$0)) } }
queue.sync {
    precondition(starts.isEmpty && work.runningKey == nil, "No model work at startup without explicit request")
    work.setDictationActive(true)
    request(a); request(a); request(b); request(c)
    precondition(starts.isEmpty && work.queuedKeys == [a,b,c])
    work.setDictationActive(false)
    precondition(starts == [a] && work.runningKey == a)
}
let old = jobs[a]![0]
queue.sync {
    work.setDictationActive(true)
    precondition(old.cancelled && work.queuedKeys == [a,b,c])
}
old.update("old account stale partial")
old.complete(.transcribed(language:"en",text:"late",words:[]))
queue.sync {
    precondition(stored.isEmpty && completed.isEmpty && starts == [a])
    work.setDictationActive(false)
    precondition(starts == [a,a])
}
let fresh = jobs[a]![1]
fresh.complete(.transcribed(language:"en",text:"a only",words:[]))
queue.sync {
    precondition(stored.count == 1 && stored[0].0 == a && stored[0].1 == "a only" && stored[0].2)
    precondition(completed.count == 2 && completed.allSatisfy{$0.0 == a && $0.1 == .local})
    precondition(starts == [a,a,b] && work.runningKey == b)
    work.memoryWarning()
    precondition(jobs[b]![0].cancelled && work.runningKey == c)
}
jobs[b]![0].complete(.transcribed(language:"en",text:"cancelled b",words:[]))
jobs[c]![0].complete(.transcribed(language:"en",text:"c only",words:[]))
queue.sync {
    precondition(starts == [a,a,b,c] && work.runningKey == nil)
    precondition(stored.count == 2 && stored[1].0 == c && stored[1].1 == "c only")
    precondition(completed.contains(where: {$0.0 == b && $0.1 == .cancelled}))
    precondition(work.queuedKeys.isEmpty)
}
typealias Gate = LocalMessageTranscriptionGate
precondition(Gate.maximumDuration == 1200, "Do not silently widen model/memory budget")
precondition(!Gate.isEnabled(setting:true,killswitchValue:nil,speechToTextAllows:true,modelsAvailable:false,deviceSupported:true))
precondition(!Gate.isEnabled(setting:true,killswitchValue:nil,speechToTextAllows:true,modelsAvailable:true,deviceSupported:false))
precondition(!Gate.isEnabled(setting:false,killswitchValue:nil,speechToTextAllows:true,modelsAvailable:true,deviceSupported:true))
precondition(!Gate.isEnabled(setting:true,killswitchValue:true,speechToTextAllows:true,modelsAvailable:true,deviceSupported:true))
print("Actual transcription queue: no eager model work, one active job, bounded gate, coalescing, isolated key, preemption and stale callback safety")
"""
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "main.swift"
    path.write_text(types + "\n" + scheduler + "\n" + gate + "\n" + cases)
    out = path.with_name("check-transcription")
    # Match the existing source module language mode; Swift 6.4 reports baseline Sendable warnings.
    subprocess.run(["swiftc", "-swift-version", "5", str(path), "-o", str(out)], check=True)
    subprocess.run([str(out)], check=True)
