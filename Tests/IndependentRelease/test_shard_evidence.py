import json
from pathlib import Path
import tempfile
import unittest
import zipfile

from shard_evidence import inspect_shards, sha256, PHASES, PLAN
from test_evidence import example, SHA, PNG, MOV


def bundle_parts():
    full=example("ux-next")
    rows=json.loads(full["interactions/results.json"])
    out={p:{} for p in PHASES}
    for p in PHASES:
        out[p].update({
            "commit.txt": SHA.encode(),
            "status.txt": b"stage=complete\nstatus=0\n",
            "phase.txt": p.encode(),
            "shard-provenance.json": json.dumps(dict(commit=SHA,phase=p,buildId="build-"+p,ipaSha256="2"*64)).encode(),
            "preflight.log":b"actual preflight", "simulator-build.log":b"actual native build",
            "environment.txt":(SHA+"\nXcode 26.6\nBuild version 17F113\niOS 26.5 runtime\n").encode()
        })
    out["static"].update({"captures.txt":"\n".join(PLAN["captures"]).encode(),"welcome-light.png":PNG,
                          "welcome-dark.png":PNG,"first-launch.mp4":MOV})
    for name,target in PLAN["captures"].items():
        out["static"][f"screens/{name}.png"]=PNG
        out["static"][f"traits/{name}.json"]=json.dumps(dict(
            screen=target,renderedThemeIndex=0,
            width=844 if name.startswith("landscape-") else 390,
            height=390 if name.startswith("landscape-") else 844,
            tablet=name.startswith("tablet-"),
            largestText=name.startswith("xl-"),
            highContrast=name.startswith(("contrast-","xl-contrast-")))).encode()
    for name in PLAN["navigation"]:
        out["static"][f"navigation/{name}.mp4"]=MOV
    for phase in ("light","dark"):
        out[phase].update({"interaction-status.txt": b"0\n", "interaction-scope.txt": b"--skip-round-video\n"})
        out[phase]["interactions/results.json"]=json.dumps([r for r in rows if r["scenario"].startswith(phase+"-")]).encode()
        out[phase].update({k:v for k,v in full.items() if k.startswith("interactions/"+phase+"-")})
    return out


class ShardEvidenceTests(unittest.TestCase):
    def inspect(self, parts, *, checksum_override=None, id_override=None):
        with tempfile.TemporaryDirectory() as tmp:
            paths={}
            for phase in PHASES:
                path=Path(tmp)/f"{phase}.zip"
                with zipfile.ZipFile(path,"w") as z:
                    for k,v in parts[phase].items():z.writestr(k,v)
                paths[phase]=path
            sums={p:sha256(paths[p]) for p in PHASES}
            if checksum_override:sums.update(checksum_override)
            ids={p:"build-"+p for p in PHASES}
            if id_override:ids.update(id_override)
            return inspect_shards(paths,SHA,sums,ids)

    def test_91_scenario_and_177_static_capture_virtual_merge(self):
        issues,summary=self.inspect(bundle_parts())
        self.assertEqual(issues,[])
        self.assertEqual(summary["light"]["passed"],46)
        self.assertEqual(summary["dark"]["passed"],45)
        self.assertEqual(summary["static"]["captures"],177)

    def test_wrong_source_status_phase_runtime_and_external_build(self):
        cases=(("commit.txt",b"0"*40),("status.txt",b"stage=interactions\nstatus=1\n"),
               ("phase.txt",b"full"),("environment.txt",(SHA+"\nXcode 25.0\nBuild version 17F113\niOS 26.5 runtime\n").encode()))
        for name,value in cases:
            with self.subTest(name=name):
                parts=bundle_parts();parts["dark"][name]=value
                self.assertTrue(self.inspect(parts)[0])
        self.assertTrue(self.inspect(bundle_parts(),id_override={"dark":"not-the-actual-build"})[0])
        self.assertTrue(self.inspect(bundle_parts(),checksum_override={"light":"0"*64})[0])

    def test_duplicate_wrong_appearance_and_failed_result(self):
        for action in ("duplicate","wrong-appearance","failed"):
            with self.subTest(action=action):
                parts=bundle_parts()
                rows=json.loads(parts["light"]["interactions/results.json"])
                if action=="duplicate":rows[0]=rows[1].copy()
                if action=="wrong-appearance":rows[0]["scenario"]="dark-chat-list-edit"
                if action=="failed":rows[0].update(passed=False,failure="actual failure")
                parts["light"]["interactions/results.json"]=json.dumps(rows).encode()
                self.assertTrue(self.inspect(parts)[0])

    def test_cannot_substitute_another_shard_missing_data_or_layout(self):
        parts=bundle_parts();name="interactions/light-quick-reply-draft.png"
        parts["dark"][name]=parts["light"].pop(name)
        self.assertTrue(any("light-quick-reply-draft" in x for x in self.inspect(parts)[0]))
        parts=bundle_parts();del parts["static"]["screens/tablet-chats.png"]
        self.assertTrue(any("tablet-chats" in x for x in self.inspect(parts)[0]))
        parts=bundle_parts();p="traits/landscape-chats.json"
        traits=json.loads(parts["static"][p]);traits["width"],traits["height"]=390,844
        parts["static"][p]=json.dumps(traits).encode()
        self.assertTrue(any("landscape-chats" in x for x in self.inspect(parts)[0]))

    def test_invalid_nonpalette_traits_and_interaction_metadata_rejects(self):
        parts=bundle_parts();parts["static"]["traits/narrow-chats.json"]=b"[]"
        self.assertTrue(any("narrow-chats" in x for x in self.inspect(parts)[0]))
        for name,value in (("interaction-status.txt",b"1"),("interaction-scope.txt",b"--scenarios x")):
            parts=bundle_parts();parts["light"][name]=value
            self.assertTrue(self.inspect(parts)[0])

    def test_missing_native_preflight_or_provenance_rejects(self):
        for name in ("preflight.log","simulator-build.log","shard-provenance.json"):
            parts=bundle_parts();del parts["static"][name]
            self.assertTrue(self.inspect(parts)[0])


if __name__=="__main__":
    unittest.main()
