import copy
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile
from signature_evidence import CASES, CHECKPOINTS, inspect_signature
from shard_evidence import sha256
from test_shard_evidence import bundle_parts
from test_evidence import SHA, PNG, MOV


def fixture():
    parts=bundle_parts()
    phase="signature"
    out=parts[phase]={k:v for k,v in parts["light"].items() if not k.startswith("interactions/")}
    out["phase.txt"]=b"signature"
    out["interaction-scope.txt"]=b"--signature"
    out["shard-provenance.json"]=json.dumps(dict(commit=SHA,phase=phase,buildId="build-signature",ipaSha256="2"*64)).encode()
    cases=[]
    def ax(ids):
        return json.dumps([dict(AXIdentifier=ident,frame=dict(x=0,y=0,width=44,height=44)) for ident in (ids or ("actual-content",))]).encode()
    for a in ("light","dark"):
        for name in CASES:
            case=a+"-"+name
            cases.append(dict(scenario=case,passed=True,failure=None,seconds=1))
            stem="interactions/"+case
            out.update({stem+".png":PNG,stem+".mp4":MOV,stem+".json":ax(["actual-content"])})
        for name,ids in CHECKPOINTS.items():
            stem="interactions/"+a+"-"+name
            out.update({stem+".png":PNG,stem+".json":ax(ids)})
    out["interactions/results.json"]=json.dumps(cases).encode()
    for layout,a in (("narrow","light"),("tablet","dark")):
        prefix=f"layouts/{layout}/"
        case=a+"-signature-layout"
        stem=prefix+"interactions/"+case
        out[prefix+"interaction-scope.txt"]=b"--signature-layout"
        out[prefix+"interactions/results.json"]=json.dumps([dict(scenario=case,passed=True,failure=None,seconds=4)]).encode()
        out.update({stem+".png":PNG,stem+".mp4":MOV,stem+".json":ax(["content"]),stem+"-preview.png":PNG,stem+"-preview.json":ax(["content"])})
        for name in ("native-settings-reduce-motion","native-settings-reduce-transparency"):
            out[prefix+"interactions/"+name+".png"]=PNG;out[prefix+"interactions/"+name+".json"]=ax(["live-system-settings"])
        out[prefix+"interactions/layout-traits.json"]=json.dumps(dict(screen="customization",largestText=True,highContrast=True,reduceMotion=True,reduceTransparency=True,width=390 if layout=="narrow" else 1024,height=844,tablet=layout=="tablet")).encode()
        out[prefix+"interactions/dialogue-traits.json"]=json.dumps(dict(screen="chat:user:1002",largestText=True,highContrast=True,reduceMotion=True,reduceTransparency=True,width=390 if layout=="narrow" else 1024,height=844,tablet=layout=="tablet")).encode()
        out[stem+"-dialogue.png"]=PNG;out[stem+"-dialogue.json"]=ax(["chat.title","chat.pinned","chat.input"])
        if layout=="narrow":
            out[prefix+"interactions/constrained-composer.json"]=json.dumps(dict(screen="chat:user:1001:ai-composer",width=844,height=390,status="fallback-menu",directEditorVisible=False)).encode()
            out[stem+"-constrained.png"]=PNG;out[stem+"-constrained.json"]=json.dumps([dict(AXIdentifier="chat.attachment",frame=dict(x=0,y=0,width=44,height=44)),dict(AXLabel="q",frame=dict(x=0,y=200,width=44,height=44))]).encode()
            for stage,label in (("menu","Rewrite with AI"),("editor","Fix")):
                out[stem+"-constrained-"+stage+".png"]=PNG
                out[stem+"-constrained-"+stage+".json"]=json.dumps([dict(AXLabel=label,frame=dict(x=0,y=0,width=44,height=44))]).encode()
    return parts


class SignatureEvidence(unittest.TestCase):
    def inspect(self,parts,ids=None,sums=None):
        with tempfile.TemporaryDirectory() as tmp:
            paths={}
            for phase,members in parts.items():
                p=paths[phase]=Path(tmp)/(phase+".zip")
                with zipfile.ZipFile(p,"w") as z:
                    for name,data in members.items():z.writestr(name,data)
            # Synthetic legacy archive fixtures contain only minimal PNG
            # headers; the actual pixel policy has its own full RGB tests.
            with patch("signature_evidence.inspect_profile_contrast",return_value=([],{"synthetic_policy_only":True})), patch("signature_evidence.inspect_static_guard",return_value=([],{"synthetic_policy_only":True})):
                return inspect_signature(paths,SHA,sums or {p:sha256(f) for p,f in paths.items()},ids or {p:"build-"+p for p in paths})

    def test_full_101_plus_177(self):
        issues,summary=self.inspect(fixture())
        self.assertFalse(issues)
        self.assertEqual(summary["signature"]["passed"],8)
        self.assertEqual(summary["static"]["captures"],177)
        self.assertEqual(summary["light"]["passed"]+summary["dark"]["passed"],91)

    def test_baseline_never_optional(self):
        parts=fixture();del parts["light"]["interactions/light-cold-peer-drafts.png"]
        self.assertTrue(self.inspect(parts)[0])

    def test_signature_exact_provenance_and_scope(self):
        for key,value in (("commit.txt",b"f"*40),("interaction-scope.txt",b"--skip-round-video"),
                          ("environment.txt",(SHA+"\nXcode 25.0\n").encode()),("status.txt",b"stage=complete\nstatus=1")):
            with self.subTest(key=key):
                parts=fixture();parts["signature"][key]=value
                self.assertTrue(self.inspect(parts)[0])

    def test_missing_or_duplicate_case(self):
        for variant in ("missing","duplicate","failure"):
            parts=fixture();rows=json.loads(parts["signature"]["interactions/results.json"])
            if variant=="missing":rows.pop()
            elif variant=="duplicate":rows[-1]=rows[0]
            else:rows[-1]["passed"]=False
            parts["signature"]["interactions/results.json"]=json.dumps(rows).encode()
            self.assertTrue(self.inspect(parts)[0])

    def test_missing_visible_ax_checkpoint(self):
        parts=fixture();parts["signature"]["interactions/light-signature-shelf-drafts.json"]=b"[]"
        self.assertTrue(self.inspect(parts)[0])

    def test_no_duplicate_external_build_id(self):
        parts=fixture();ids={p:"build-"+p for p in parts};ids["signature"]=ids["static"]
        self.assertTrue(self.inspect(parts,ids=ids)[0])

    def test_layout_wrong_traits_rejected(self):
        parts=fixture()
        parts["signature"]["layouts/narrow/interactions/layout-traits.json"]=json.dumps(dict(screen="customization",largestText=False,highContrast=True,width=390,height=844,tablet=False)).encode()
        self.assertTrue(self.inspect(parts)[0])
