"""Exercise fixed bilingual Settings search aliases; no remote lookup."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[3]
source_root = ROOT / "submodules/SettingsUI/Sources"
# Discover the named production model on the actual Settings module, without
# relying on its file name. No production bytes exist for this seam on baseline.
sources = []
for p in source_root.rglob("*.swift"):
    text = p.read_text()
    if "enum BananaUXSearchAliases" in text:
        i = text.index("enum BananaUXSearchAliases")
        j = text.index("\n}", i) + 2
        sources.append(text[i:j])
assert len(sources) == 1, "expected exactly one production BananaUXSearchAliases model"
cases = """
import Foundation
let checks: [(Int32, [String], [String])] = [
    (50, ["compact", "density", "chat"], ["компакт", "плотн", "чат"]),
    (61, ["folder", "remember"], ["папк", "запомин"]),
    (1773, ["stor"], ["истор", "сторис"]),
    (2304, ["translat"], ["перевод", "перевест"])
]
for (id, english, russian) in checks {
    let terms = BananaUXSearchAliases.terms(settingId:id)
    precondition(!terms.isEmpty && terms.count <= 32, "Missing or unbounded alias list")
    let joined = terms.joined(separator:" ").lowercased()
    precondition(english.contains(where: { joined.contains($0) }), "Missing useful English alias")
    precondition(russian.contains(where: { joined.contains($0) }), "Missing useful Russian alias")
    precondition(terms.allSatisfy { !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.count <= 100 })
    precondition(BananaUXSearchAliases.terms(settingId:id) == terms, "Alias lookup is nondeterministic")
}
precondition(BananaUXSearchAliases.terms(settingId:Int32.max).isEmpty)
precondition(BananaUXSearchAliases.terms(settingId:-1).isEmpty)
print("Settings aliases: stable relevant EN/RU terms, finite lists, no invented unknown settings")
"""
with tempfile.TemporaryDirectory() as tmp:
    path=Path(tmp)/"main.swift"
    path.write_text("import Foundation\n"+sources[0]+"\n"+cases)
    exe=path.with_name("aliases")
    subprocess.run(["swiftc","-warnings-as-errors",str(path),"-o",str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
