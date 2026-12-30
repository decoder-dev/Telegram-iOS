"""Synthetic archive tests for verification policy, never an actual native result."""
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

from round_gallery_evidence import APP_BUNDLE, FIXTURE, ID, LAYOUTS, SYNTHETIC_PRIVATE_TAGS, verify
from shard_evidence import sha256
from test_evidence import SHA, PNG, MOV

SOURCE=b"synthetic verifier source bytes"
OUTPUT=b"synthetic verifier output bytes"
SOURCE_HASH=hashlib.sha256(SOURCE).hexdigest()
OUT_HASH=hashlib.sha256(OUTPUT).hexdigest()


def fake_probe(raw):
    # Test the verifier's policy in isolation from external FFprobe dependency;
    # production CLI does not allow injecting or bypassing the actual probe.
    if raw==SOURCE:
        return dict(width=320,height=240,duration=4,audio=True,size=len(raw),videoCodec="h264",audioCodec="aac",formatTags=dict(SYNTHETIC_PRIVATE_TAGS),tags=list(SYNTHETIC_PRIVATE_TAGS.items()))
    if raw==OUTPUT:
        return dict(width=240,height=240,duration=1.9,audio=True,size=len(raw),videoCodec="h264",audioCodec="aac",formatTags={},tags=[])
    raise ValueError("Unexpected synthetic test bytes")


def fixture():
    files,static={},{}
    udids={"mobile":"00000000-0000-4000-8000-000000000001","narrow":"00000000-0000-4000-8000-000000000002","tablet":"00000000-0000-4000-8000-000000000003"}
    env=(SHA+"\nXcode 26.6\nBuild version 17F113\niOS 26.5\n"+"".join("round-gallery "+layout+" synthetic-device "+udid+"\n" for layout,udid in udids.items())).encode()
    p=dict(commit=SHA,phase="round-gallery",buildId="round-build",ipaSha256="a"*64)
    files.update({"commit.txt":SHA.encode(),"phase.txt":b"round-gallery","status.txt":b"stage=complete\nstatus=0\n",
                  "shard-provenance.json":json.dumps(p).encode(),"environment.txt":env,"interaction-status.txt":b"0",
                  "simulator-build.log":b"native build","preflight.log":b"Running Tests/Camera/round_video_gallery.py\n"})
    static.update({"commit.txt":SHA.encode(),"shard-provenance.json":json.dumps({**p,"phase":"static","buildId":"static-build"}).encode(),"environment.txt":env})
    def node(id,label="",val=None,y=100,w=44,h=44):
        return dict(AXIdentifier=id,AXLabel=label,AXValue=val,frame=dict(x=20,y=y,width=w,height=h))
    def cap(stem,nodes):
        files[stem+".png"]=PNG
        files[stem+".json"]=json.dumps(nodes).encode()
    for layout,theme,lang,root in LAYOUTS:
        prefix=root+"interactions/"
        stem=prefix+theme+"-round-gallery-conversion"
        files[root+"interaction-scope.txt"]=b"--round-gallery"
        files[prefix+"photo-permission-grant.json"]=json.dumps(dict(udid=udids[layout],bundleId=APP_BUNDLE,service="photos",operation="grant",afterKeychainReset=True,sourceSha256=SOURCE_HASH)).encode()
        cases=[theme+"-round-gallery-conversion"]+([theme+"-round-gallery-menu-cancel"] if layout=="mobile" else [])
        files[prefix+"results.json"]=json.dumps([dict(scenario=case,passed=True,failure=None,seconds=3) for case in cases]).encode()
        player=node(ID+"player","Предпросмотр кружка" if lang=="ru" else "Circular video preview",w=280,h=280)
        sep="," if lang=="ru" else "."
        start=node(ID+"start",val="0:01"+sep+"3",y=400,w=250)
        end=node(ID+"end",val="0:03"+sep+"2",y=470,w=250)
        play=node(ID+"play","Пауза" if lang=="ru" else "Pause",y=530,w=250)
        initial=[player,node(ID+"cancel",y=10),node(ID+"send",y=710,w=250)]
        cap(stem,[node("chat.title")]);files[stem+".mp4"]=MOV
        for stage in ("cancel","export"):
            case=stem+"-"+stage
            files[case+"-fixture.json"]=json.dumps(FIXTURE).encode()
            files[case+"-traits.json"]=json.dumps(dict(screen="round-video-gallery",tablet=layout=="tablet",largestText=layout!="mobile",highContrast=layout!="mobile",width={"mobile":402,"narrow":390,"tablet":1024}[layout],height=844)).encode()
            cap(case+"-preview",initial);cap(case+"-initial-end",[{**end,"AXValue":"0:04"+sep+"0"}]);cap(case+"-start",[start]);cap(case+"-end",[end]);cap(case+"-trimmed-preview",[player])
        files[prefix+"round-gallery-cancelled"]=b"cancelled"
        files[prefix+"cancel-observation.json"]=json.dumps(dict(encodedAbsent=True,resultAbsent=True)).encode()
        cap(stem+"-cancel-dismissed",[node("chat.title")])
        cap(stem+"-export-playing",[play]);files[stem+"-play-observation.json"]=json.dumps(play).encode()
        files[prefix+"round-gallery-source.mp4"]=SOURCE;files[prefix+"round-gallery-encoded.mp4"]=OUTPUT
        files[prefix+"raw-media-sha256.json"]=json.dumps(dict(source=SOURCE_HASH,encoded=OUT_HASH)).encode()
        files[prefix+"round-gallery-result.json"]=json.dumps(dict(round=True,audio=True,enqueued=False,privateMetadata=False,width=240,height=240,duration=1.9,size=len(OUTPUT))).encode()
        if layout=="mobile":
            menu=prefix+theme+"-round-gallery-menu-cancel"
            selected=node("attachments.selected","1 Selected")
            cap(menu,[selected]);files[menu+".mp4"]=MOV
            cap(menu+"-selected",[selected]);cap(menu+"-menu",[node("round","Send as Video Message")])
            cap(menu+"-asset",[node("","Video","0:04, Dec 30, 2026",w=100,h=100),node("","Photo","Dec 30, 2026",w=100,h=100)])
            files[menu+"-asset-selection.json"]=json.dumps({"route":"modern-video-cell"}).encode()
            cap(menu+"-initial-end",[{**end,"AXValue":"0:04"+sep+"0"}]);cap(menu+"-preview",[player]);cap(menu+"-returned",[selected])
    return files,static


class RoundGalleryEvidenceTest(unittest.TestCase):
    def inspect(self,files,static,probe=fake_probe):
        with tempfile.TemporaryDirectory() as d:
            z1,z2=Path(d)/"round.zip",Path(d)/"static.zip"
            for path,data in ((z1,files),(z2,static)):
                with zipfile.ZipFile(path,"w") as z:
                    for name,value in data.items():z.writestr(name,value)
            with patch("round_gallery_evidence.SOURCE_SHA",SOURCE_HASH),patch("round_gallery_evidence.probe_media",probe):
                return verify(z1,SHA,sha256(z1),"round-build",z2,sha256(z2),"static-build")

    def test_exact_four_cases_fixture_only(self):
        files,static=fixture()
        result=self.inspect(files,static)
        self.assertEqual(len(result["conversion_cases"]),3)
        self.assertTrue(result["original_gallery_menu_cancel_verified"])
        self.assertFalse(result["real_network_send_verified"])

    def test_native_video_identity_not_generic_stock_photo(self):
        files,static=fixture()
        key="interactions/cream-round-gallery-menu-cancel-asset.json"
        changed=json.loads(files[key]);changed[0]["AXLabel"]="Photo"
        files[key]=json.dumps(changed).encode()
        with self.assertRaises(ValueError):self.inspect(files,static)
        files,static=fixture()
        changed=json.loads(files[key]);changed.append(changed[0])
        files[key]=json.dumps(changed).encode()
        with self.assertRaises(ValueError):self.inspect(files,static)

    def test_grant_receipt_exact_native_scope(self):
        files,static=fixture()
        key="interactions/photo-permission-grant.json"
        changed=json.loads(files[key]);changed["udid"]="00000000-0000-4000-8000-000000000099"
        files[key]=json.dumps(changed).encode()
        with self.assertRaises(ValueError):self.inspect(files,static)
        files,static=fixture()
        del files[key]
        with self.assertRaises((ValueError,KeyError)):self.inspect(files,static)

    def test_native_flag_cancel_trim_and_menu_fail_closed(self):
        for name in ("round-gallery-result.json","cancel-observation.json","cream-round-gallery-conversion-export-start.json","cream-round-gallery-menu-cancel-menu.json"):
            files,static=fixture()
            del files["interactions/"+name]
            with self.assertRaises((ValueError,KeyError)):self.inspect(files,static)
        files,static=fixture()
        key="interactions/round-gallery-result.json"
        changed=json.loads(files[key]);changed["enqueued"]=True;files[key]=json.dumps(changed).encode()
        with self.assertRaises(ValueError):self.inspect(files,static)

    def test_fake_marker_cannot_override_probe(self):
        files,static=fixture()
        def incorrect(raw):
            data=fake_probe(raw)
            if raw==OUTPUT:data["width"]=320
            return data
        with self.assertRaises(ValueError):self.inspect(files,static,incorrect)
        files,static=fixture()
        key="layouts/narrow/interactions/graphite-round-gallery-conversion-export-fixture.json"
        marker=json.loads(files[key]);marker["noNetworkEnqueue"]=False;files[key]=json.dumps(marker).encode()
        with self.assertRaises(ValueError):self.inspect(files,static)

    def test_private_metadata_and_precise_trim_not_overridable(self):
        files,static=fixture()
        def leak(raw):
            data=fake_probe(raw)
            if raw==OUTPUT:data["tags"]=[("com.apple.quicktime.location.ISO6709","+00.0000+000.0000/")]
            return data
        with self.assertRaises(ValueError):self.inspect(files,static,leak)
        def missing_source_tag(raw):
            data=fake_probe(raw)
            if raw==SOURCE:data["formatTags"].pop("model")
            return data
        with self.assertRaises(ValueError):self.inspect(files,static,missing_source_tag)
        files,static=fixture()
        key="interactions/round-gallery-result.json"
        native=json.loads(files[key]);native["privateMetadata"]=True;files[key]=json.dumps(native).encode()
        with self.assertRaises(ValueError):self.inspect(files,static)
        files,static=fixture()
        key="layouts/narrow/interactions/graphite-round-gallery-conversion-export-start.json"
        nodes=json.loads(files[key]);nodes[0]["AXValue"]="0:01.8";files[key]=json.dumps(nodes).encode()
        with self.assertRaises(ValueError):self.inspect(files,static)
        files,static=fixture()
        key="interactions/cream-round-gallery-conversion-export-end.json"
        nodes=json.loads(files[key]);nodes[0]["AXValue"]="0:03.8";files[key]=json.dumps(nodes).encode()
        with self.assertRaises(ValueError):self.inspect(files,static)
