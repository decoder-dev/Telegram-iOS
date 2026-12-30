"""Freeze exact resume/rate decisions without playback, timers or new sensor access."""
from pathlib import Path
import subprocess
import tempfile

ROOT=Path(__file__).resolve().parents[3]
model=(ROOT/"submodules/TelegramUIPreferences/Sources/BananaVoiceResumePolicy.swift").read_text()
cases="""
import Foundation
func d(_ duration:Double,_ time:Double,_ rate:Double=1.5,_ minimum:Double=90)->BananaVoiceResumeDecision {
    BananaVoiceResumePolicy.decision(duration:duration,timestamp:time,rate:rate,minimumDuration:minimum)
}
for input in [(Double.nan,40.0,1.0,90.0),(Double.infinity,40,1,90),(90,-1,1,90),
              (90,91,1,90),(90,Double.nan,1,90),(90,Double.infinity,1,90),
              (90,40,Double.nan,90),(90,40,Double.infinity,90),(90,40,0,90),
              (90,40,0.49,90),(90,40,16.01,90),(89.99,40,1,90)] {
    precondition(d(input.0,input.1,input.2,input.3) == .ignore,"Invalid or below minimum media must not persist a checkpoint")
}
for t in [0.0, 1.0, 5.0, 85.0, 90.0] {
    precondition(d(90,t) == .clear,"Start/end within five seconds must clear stale checkpoint")
}
for rate in [0.5,1.0,1.25,1.5,2.0,2.5,16.0] {
    for time in [5.01,40.0,84.99] {
        precondition(d(90,time,rate) == .checkpoint(timestamp:time,rate:rate),"Retain actual speed and position, not x1/x2 coercion")
    }
}
precondition(d(599,40,1.25,600) == .ignore)
precondition(d(600,40,1.25,600) == .checkpoint(timestamp:40,rate:1.25))
precondition(d(299,40,2,300) == .ignore)
precondition(d(300,40,2,300) == .checkpoint(timestamp:40,rate:2))
print("Voice resume: pause min90, periodic configurable min, safe edge clear, precise rate, invalid input ignored")
"""
with tempfile.TemporaryDirectory() as tmp:
    path=Path(tmp)/"main.swift"
    path.write_text(model+"\n"+cases)
    exe=path.with_name("voice-resume")
    subprocess.run(["swiftc","-warnings-as-errors",str(path),"-o",str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
