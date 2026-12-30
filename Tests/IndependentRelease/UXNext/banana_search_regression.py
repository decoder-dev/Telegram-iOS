"""Compile the real local Banana Search parser; pin deterministic bounded interpretation."""
from pathlib import Path
import subprocess
import tempfile

ROOT=Path(__file__).resolve().parents[3]
model=(ROOT/"submodules/TelegramUIPreferences/Sources/BananaSearchParser.swift").read_text()
cases="""
func require(_ spoken:String, _ category:BananaSearchCategory, _ query:String) {
    guard let first = BananaSearchParser.parse(spoken) else {
        fatalError("Explicit supported query not recognized: " + spoken)
    }
    precondition(first.category == category && first.query == query, "Incorrect category/query: " + spoken)
    for _ in 0..<50 {
        let again=BananaSearchParser.parse(spoken)
        precondition(again?.category==category && again?.query==query, "Parser nondeterministic")
    }
}
require("find photos beach", .media, "beach")
require("show files report", .files, "report")
require("find music song", .music, "song")
require("find voice messages meeting", .voice, "meeting")
require("show round videos trip", .instantVideo, "trip")
require("type:files report", .files, "report")
require("find files", .files, "")
require("find files Q4.report.pdf", .files, "Q4.report.pdf")
require("show links example.org", .links, "example.org")
require("найди файлы отчёт", .files, "отчёт")
for literal in ["", "  ", "unicorns and spaces", "notes show files report", "find unknown banana",
                "Мария ищет файлы", "findfile report", "fileshare report"] {
    precondition(BananaSearchParser.parse(literal)==nil, "Implicit/unknown phrase should remain ordinary search")
}
let long = "find files " + String(repeating:"x",count:256)
precondition(BananaSearchParser.parse(long)==nil, "Unbounded text input")
let excessiveBytes = "find files a" + String(repeating:"\\u{0301}",count:1100)
precondition(excessiveBytes.count < 256 && excessiveBytes.utf8.count > 2048)
precondition(BananaSearchParser.parse(excessiveBytes)==nil, "UTF-8 cap protects combining-mark input")
print("Banana Search anchored explicit phrases, deterministic exact residual query and character/byte bounds passed")
"""
with tempfile.TemporaryDirectory() as tmp:
    path=Path(tmp)/"main.swift"
    path.write_text(model+"\n"+cases)
    out=path.with_name("local-search")
    subprocess.run(["swiftc","-warnings-as-errors",str(path),"-o",str(out)],check=True)
    subprocess.run([str(out)],check=True)
