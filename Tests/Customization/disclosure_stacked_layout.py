"""Exercise the production detail geometry with stacked and side labels."""
import pathlib
import tempfile
import subprocess
root = pathlib.Path(__file__).resolve().parents[2]
source = root / "submodules/ItemListUI/Sources/Items/ItemListDisclosureLabelWidth.swift"
with tempfile.TemporaryDirectory() as tmp:
    path = pathlib.Path(tmp) / "main.swift"
    path.write_text(r"""
import Foundation
for titleHeight in [20.0, 40, 74] {
    let title = CGRect(x: 16, y: 12, width: 160, height: titleHeight)
    for labelHeight in [17.0, 32, 90] {
        let stacked = CGRect(x: 16, y: title.maxY + 1, width: 180, height: labelHeight)
        precondition(itemListDisclosureDetailTop(titleFrame: title, labelFrame: stacked, stacksLabel: true, spacing: 1) == stacked.maxY + 1)
        let side = CGRect(x: 200, y: 14, width: 90, height: labelHeight)
        precondition(itemListDisclosureDetailTop(titleFrame: title, labelFrame: side, stacksLabel: false, spacing: 1) == title.maxY + 1)
    }
}
print("Stacked disclosure detail follows the label at standard and accessibility sizes.")
""")
    binary = pathlib.Path(tmp) / "test"
    # Linux Foundation exports CGRect/CGFloat; CoreGraphics is a separate Apple SDK module.
    production = pathlib.Path(tmp) / "production.swift"
    production.write_text(source.read_text().replace("import CoreGraphics\n", "#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif\n"))
    subprocess.run(["swiftc", str(production), str(path), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
