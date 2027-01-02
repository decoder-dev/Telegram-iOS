import copy
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile
from signature_evidence import CASES, CHECKPOINTS, inspect_signature, verify_shelf_redaction, verify_important_off
from shard_evidence import sha256
from test_shard_evidence import bundle_parts
from test_evidence import SHA, PNG, MOV
from test_system_settings_toggle import fixture_receipt,fixture_dispatch


def profile_target(label, *, identifier=None, x=16, y=64, w=44, h=44, kind="Button", value=None):
    # Synthetic validator-only fixture; never used as native screenshot/AX evidence.
    return dict(type=kind, role="AX"+kind, enabled=True, AXUniqueId=identifier, AXLabel=label,
                AXValue=value, frame=dict(x=x,y=y,width=w,height=h))


def profile_tree(*, expanded=False, gallery=False):
    if gallery:
        children=[profile_target("Back",identifier="gallery.back"),
                  profile_target("Share",x=26,y=802)]
    else:
        offset=170 if expanded else 0
        children=[profile_target("Back"),profile_target("Edit",x=331,w=55),
                  profile_target("Profile Photo",identifier="profile.photo.expanded" if expanded else "profile.avatar",
                                 x=0 if expanded else 141,y=0 if expanded else 76,
                                 w=402 if expanded else 120,h=522 if expanded else 120),
                  profile_target("Simulator Profile Track QA Artist",identifier="PeerInfo.ProfileMusic.Expanded" if expanded else "PeerInfo.ProfileMusic",
                                 x=80,y=278+offset,w=242)]
        for i, label in enumerate(("Call","Video","Mute","Search","More")):
            children.append(profile_target(label,x=14+i*75,y=338+offset,w=74,h=73))
        children.extend(profile_target(label,x=126+i*75,y=424+offset,w=75,h=44,kind="RadioButton",value=1-i)
                        for i,label in enumerate(("Media","Saved")))
    return [dict(type="Application",role="AXApplication",frame=dict(x=0,y=0,width=402,height=874),children=children)]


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
    def buttons(ids):
        # Synthetic validator fixture, not runtime evidence.
        nodes=json.loads(ax(ids))
        for n in nodes:
            ident=n["AXIdentifier"]
            if ident in ("chat.pinned","chat.pinned.dismiss","search.open","banana.shelf.important","banana.shelf.drafts","banana.shelf.replyLater"):
                n.update(type="Button",AXLabel=ident)
                n["frame"]["x"]=60 if ident=="chat.pinned.dismiss" else 0
                n["frame"]["y"]=170 if ident.startswith("banana.shelf.") else 115
        return json.dumps(nodes).encode()
    for a in ("light","dark"):
        for name in CASES:
            case=a+"-"+name
            cases.append(dict(scenario=case,passed=True,failure=None,seconds=1))
            stem="interactions/"+case
            out.update({stem+".png":PNG,stem+".mp4":MOV,stem+".json":ax(["actual-content"])})
        for stage in ("initial","enabled","cold","disabled","privacy-enabled","restored-off"):
            out[f"interactions/{a}-signature-shelf-{stage}-route.json"]=json.dumps(dict(screen="chats",accountId=777001,controller="ChatListV2Screen",viewAttached=True,rootTabSelected=True,width=402,height=874)).encode()
        for name,ids in CHECKPOINTS.items():
            stem="interactions/"+a+"-"+name
            out.update({stem+".png":PNG,stem+".json":buttons(ids)})
            if name in ("signature-chat-photo","signature-profile-photo"):
                out[stem+".json"]=json.dumps(profile_tree(gallery=True)).encode()
            elif name in ("signature-profile-open","signature-profile-expanded","signature-profile-dismissed"):
                out[stem+".json"]=json.dumps(profile_tree(expanded=name!="signature-profile-open")).encode()
            if name in ("signature-shelf-drafts", "signature-shelf-protected"):
                nodes = json.loads(out[stem+".json"])
                nodes.append(dict(type="Button", enabled=True, AXLabel="Мария Козлова",
                                  AXValue="Draft\nsignature shelf draft" if name.endswith("drafts") else None,
                                  frame=dict(x=0,y=298,width=402,height=74)))
                out[stem+".json"] = json.dumps(nodes).encode()
            if name in ("signature-nav-expanded","signature-nav-compact","signature-nav-restored"):
                nodes=[dict(AXIdentifier="chat.title",frame=dict(x=100,y=56,width=166 if name.endswith("compact") else 174,height=60)),
                       dict(AXIdentifier="chat.input",role="AXTextArea",frame=dict(x=86,y=802,width=230,height=44)),
                       dict(AXIdentifier="chat.attachment",frame=dict(x=26,y=802,width=44,height=44))]
                if not name.endswith("compact"):
                    nodes.append(dict(AXUniqueId="message.1001.0.28",AXValue="Жду фотографий с поездки 🙂",frame=dict(x=8,y=744,width=314,height=41)))
                out[stem+".json"]=json.dumps(nodes).encode()
    out["interactions/results.json"]=json.dumps(cases).encode()
    out["settings-preflight/source-commit.txt"]=SHA.encode()
    out["settings-preflight/axe-archive.sha256"]=b"456772eeec29cc3a4bcdf7f8fa46dfea39aa5e21350feea027e7e7c2f1c76922"
    out["settings-preflight.log"]=b"synthetic policy fixture only"
    for layout,a in (("narrow","light"),("tablet","dark")):
        udid="00000000-0000-0000-0000-000000000001" if layout=="narrow" else "00000000-0000-0000-0000-000000000002"
        model="iPhone-SE" if layout=="narrow" else "iPad-Air"
        out["environment.txt"]+=f"signature {layout} com.apple.CoreSimulator.SimDeviceType.{model} {udid}\n".encode()
        out["environment.txt"]+=f"signature-settings {layout} com.apple.CoreSimulator.SimRuntime.iOS-26-5 com.apple.CoreSimulator.SimDeviceType.{model} {udid}\n".encode()
        prefix=f"layouts/{layout}/"
        case=a+"-signature-layout"
        stem=prefix+"interactions/"+case
        out[prefix+"interaction-scope.txt"]=b"--signature-layout"
        out[prefix+"interactions/results.json"]=json.dumps([dict(scenario=case,passed=True,failure=None,seconds=4)]).encode()
        out.update({stem+".png":PNG,stem+".mp4":MOV,stem+".json":ax(["content"]),stem+"-preview.png":PNG,stem+"-preview.json":ax(["content"])})
        for label,uid in (("Reduce Motion","REDUCE_MOTION"),("Reduce Transparency","REDUCE_TRANSPARENCY")):
            setting=prefix+"interactions/native-settings-"+label.lower().replace(" ","-")
            before,before_png,after,after_png,receipt=fixture_receipt(label,uid,mode="AX")
            out[setting+"-before.png"]=before_png
            out[setting+"-before.json"]=json.dumps(before).encode()
            out[setting+".png"]=after_png
            out[setting+".json"]=json.dumps(after).encode()
            out[setting+".state.json"]=json.dumps(receipt).encode()
            dispatch,log=fixture_dispatch(label,receipt["before"],before_png,udid)
            out[setting+".dispatch.json"]=json.dumps(dispatch).encode()
            out[setting+".dispatch.log"]=log.encode()
            for stage,tree,raw in (("preceding",before,before_png),("before",before,before_png),("after",after,after_png)):
                record=receipt[stage]
                capture=prefix+"interactions/"+record["capture_prefix"]
                out[capture+".png"]=raw
                out[capture+".ax-before.json"]=json.dumps(tree).encode()
                out[capture+".ax-after.json"]=json.dumps(tree).encode()
                target={k:v for k,v in record.items() if k not in ("capture_prefix","screenshot_sha256")}
                out[capture+".status.json"]=json.dumps(dict(result="matched",target=target)).encode()
        prebase=f"settings-preflight/{layout}/"
        preudid="00000000-0000-0000-0000-000000000003" if layout=="narrow" else "00000000-0000-0000-0000-000000000004"
        fullmodel="com.apple.CoreSimulator.SimDeviceType."+model
        out[prebase+"result.json"]=json.dumps(dict(scope="settings-only",layout=layout,appearance=a,
            udid=preudid,model=fullmodel,runtime="com.apple.CoreSimulator.SimRuntime.iOS-26-5",
            commit=SHA,buildId="build-signature",passed=True)).encode()
        out[prebase+"device.json"]=json.dumps(dict(runtime="com.apple.CoreSimulator.SimRuntime.iOS-26-5",
            device=dict(udid=preudid,deviceTypeIdentifier=fullmodel,state="Booted"))).encode()
        out[prebase+"cleanup.json"]=json.dumps(dict(udid=preudid,absent=True)).encode()
        out[prebase+"settings-preflight.mp4"]=MOV
        for name,data in list(out.items()):
            if name.startswith(prefix+"interactions/native-settings-"):
                out[prebase+name.removeprefix(prefix+"interactions/")]=data
        for label,uid in (("Reduce Motion","REDUCE_MOTION"),("Reduce Transparency","REDUCE_TRANSPARENCY")):
            setting=prebase+"native-settings-"+label.lower().replace(" ","-")
            _,before_png,_,_,receipt=fixture_receipt(label,uid,mode="AX")
            dispatch,log=fixture_dispatch(label,receipt["before"],before_png,preudid)
            out[setting+".dispatch.json"]=json.dumps(dispatch).encode()
            out[setting+".dispatch.log"]=log.encode()
        out[prefix+"interactions/layout-traits.json"]=json.dumps(dict(screen="customization",largestText=True,highContrast=True,reduceMotion=True,reduceTransparency=True,width=390 if layout=="narrow" else 1024,height=844,tablet=layout=="tablet")).encode()
        out[prefix+"interactions/dialogue-traits.json"]=json.dumps(dict(screen="chat:user:1002",largestText=True,highContrast=True,reduceMotion=True,reduceTransparency=True,width=390 if layout=="narrow" else 1024,height=844,tablet=layout=="tablet")).encode()
        out[stem+"-dialogue.png"]=PNG;out[stem+"-dialogue.json"]=buttons(["chat.title","chat.pinned","chat.pinned.dismiss","chat.input"])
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

    def test_native_header_rejects_phantom_search_and_overlapping_pin_actions(self):
        for case,ident,field,value,reason in (
            ("signature-shelf-important","search.open","y",150,"Search is not above"),
            ("signature-dialogue-pinned","chat.pinned.dismiss","x",0,"Overlapping native pinned"),
            ("signature-dialogue-pinned","chat.pinned.dismiss","width",43,"Invalid real button geometry")):
            parts=fixture();key="interactions/light-"+case+".json"
            nodes=json.loads(parts["signature"][key])
            next(n for n in nodes if n["AXIdentifier"]==ident)["frame"][field]=value
            parts["signature"][key]=json.dumps(nodes).encode()
            issues,_=self.inspect(parts)
            self.assertTrue(any(reason in issue for issue in issues),issues)

    def test_shelf_rejects_old_and_unidentified_protected_rows(self):
        parts = fixture()["signature"]
        before = json.loads(parts["interactions/light-signature-shelf-drafts.json"])
        after = json.loads(parts["interactions/light-signature-shelf-protected.json"])
        verify_shelf_redaction(before, after)
        for corrupt in (before, [], after + after, after + [dict(AXHint="signature shelf draft")]):
            with self.assertRaises(ValueError):
                verify_shelf_redaction(before, corrupt)
        with self.assertRaises(ValueError):
            verify_shelf_redaction(after, after)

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

    def test_adaptive_native_geometry_and_anchor_required(self):
        for field in ("title","editor","anchor","ai"):
            parts=fixture()
            key="interactions/light-signature-nav-restored.json" if field=="anchor" else "interactions/light-signature-nav-compact.json"
            nodes=json.loads(parts["signature"][key])
            if field=="title":nodes[0]["frame"]["width"]=174
            elif field=="editor":nodes[1]["role"]="AXGroup"
            elif field=="anchor":nodes[-1]["AXUniqueId"]="message.1001.0.99"
            else:nodes.append(dict(nodes[2],AXIdentifier="chat.ai-editor"))
            parts["signature"][key]=json.dumps(nodes).encode()
            self.assertTrue(self.inspect(parts)[0])

    def test_actual_profile_gallery_scope_tabs_and_restore_required(self):
        for variant in ("duplicate-back","covered-avatar","covered-call","covered-edit",
                        "covered-chat","missing-share","small-tab","duplicate-tab","overlap-tab",
                        "bad-selection","missing-dismissed","stale-gallery-after-dismiss"):
            with self.subTest(variant=variant):
                parts=fixture()
                if variant=="missing-dismissed":
                    del parts["signature"]["interactions/light-signature-profile-dismissed.png"]
                else:
                    stage=("profile-open" if variant in ("small-tab","duplicate-tab","overlap-tab","bad-selection") else
                           "profile-dismissed" if variant=="stale-gallery-after-dismiss" else "profile-photo")
                    key=f"interactions/light-signature-{stage}.json"
                    tree=json.loads(parts["signature"][key])
                    children=tree[0]["children"]
                    if variant=="duplicate-back":
                        children.append(profile_target("Back"))
                    elif variant=="covered-avatar":
                        children.append(profile_target("Profile Photo",identifier="profile.photo.expanded"))
                    elif variant=="covered-call":
                        children.append(profile_target("Call",y=508))
                    elif variant=="covered-edit":
                        children.append(profile_target("Edit",x=331,w=55))
                    elif variant=="covered-chat":
                        children.append(profile_target("Chat",identifier="chat.title"))
                    elif variant=="missing-share":
                        children.pop()
                    elif variant=="small-tab":
                        children[-2]["frame"]["height"]=40
                    elif variant=="duplicate-tab":
                        children.append(copy.deepcopy(children[-1]))
                    elif variant=="overlap-tab":
                        children[-1]["frame"]["x"]-=8
                    elif variant=="bad-selection":
                        children[-1]["AXValue"]=1
                    elif variant=="stale-gallery-after-dismiss":
                        children.append(profile_target("Back",identifier="gallery.back"))
                    parts["signature"][key]=json.dumps(tree).encode()
                issues,_=self.inspect(parts)
                self.assertTrue(any("profile" in issue.lower() for issue in issues),issues)

    def test_shelf_real_mounted_v2_required(self):
        parts=fixture()
        key="interactions/light-signature-shelf-initial-route.json"
        route=json.loads(parts["signature"][key]);route["controller"]="ChatListControllerImpl"
        parts["signature"][key]=json.dumps(route).encode()
        self.assertTrue(self.inspect(parts)[0])

    def test_missing_visible_ax_checkpoint(self):
        parts=fixture();parts["signature"]["interactions/light-signature-shelf-drafts.json"]=b"[]"
        self.assertTrue(self.inspect(parts)[0])

    def test_no_duplicate_external_build_id(self):
        parts=fixture();ids={p:"build-"+p for p in parts};ids["signature"]=ids["static"]
        self.assertTrue(self.inspect(parts,ids=ids)[0])

    def test_native_system_toggle_own_receipt_required(self):
        key="layouts/narrow/interactions/native-settings-reduce-motion"
        for fault in ("missing","missing_before","fake_taps","fake_after","missing_original","different_original",
                      "preceding_unsettled","preceding_gap","preceding_wrong_ax"):
            parts=fixture()
            native=parts["signature"]
            if fault=="missing":
                del native[key+".state.json"]
            elif fault=="missing_before":
                del native[key+"-before.png"]
            elif fault=="missing_original":
                del native[key+"-capture-001.ax-before.json"]
            elif fault=="different_original":
                native[key+"-capture-001.png"]=native[key+"-capture-004.png"]
            elif fault=="preceding_unsettled":
                native[key+"-capture-001.status.json"]=json.dumps({"result":"unsettled"}).encode()
            elif fault=="preceding_gap":
                receipt=json.loads(native[key+".state.json"])
                receipt["preceding"]["capture_prefix"]=receipt["preceding"]["capture_prefix"].replace("001","000")
                native[key+".state.json"]=json.dumps(receipt).encode()
            elif fault=="preceding_wrong_ax":
                tree=json.loads(native[key+"-capture-001.ax-before.json"])
                tree[0]["children"][-1]["frame"]["x"]+=1
                native[key+"-capture-001.ax-before.json"]=json.dumps(tree).encode()
            elif fault=="fake_taps":
                receipt=json.loads(native[key+".state.json"])
                receipt["taps"]=2
                native[key+".state.json"]=json.dumps(receipt).encode()
            else:
                receipt=json.loads(native[key+".state.json"])
                receipt["after"]["state"]=False
                native[key+".state.json"]=json.dumps(receipt).encode()
            issues,_=self.inspect(parts)
            self.assertTrue(issues)

    def test_settings_only_preflight_cannot_substitute_or_reuse_final_device(self):
        pre="settings-preflight/narrow/"
        for defect in ("missing","same_device","cleanup","wrong_commit","wrong_runtime","no_app_traits"):
            parts=fixture();native=parts["signature"]
            if defect=="missing":
                del native[pre+"native-settings-reduce-motion.dispatch.log"]
            elif defect=="cleanup":
                native[pre+"cleanup.json"]=b'{"absent":false}'
            elif defect=="no_app_traits":
                del native["layouts/narrow/interactions/layout-traits.json"]
            else:
                result=json.loads(native[pre+"result.json"])
                if defect=="same_device":
                    result["udid"]="00000000-0000-0000-0000-000000000001"
                elif defect=="wrong_runtime":
                    result["runtime"]="com.apple.CoreSimulator.SimRuntime.iOS-25-0"
                else:
                    result["commit"]="0"*40
                native[pre+"result.json"]=json.dumps(result).encode()
            issues,_=self.inspect(parts)
            self.assertTrue(issues)

    def test_actual_native_physical_settings_receipt_required(self):
        key="layouts/narrow/interactions/native-settings-reduce-transparency"
        for fault in ("missing","wrong_device","wrong_point","wrong_contact"):
            parts=fixture()
            native=parts["signature"]
            if fault=="missing":
                del native[key+".dispatch.log"]
            else:
                receipt=json.loads(native[key+".dispatch.json"])
                if fault=="wrong_device":
                    receipt["udid"]="00000000-0000-0000-0000-000000000002"
                elif fault=="wrong_point":
                    receipt["point"][0]+=15
                else:
                    log=native[key+".dispatch.log"].replace(b"Delay 0.25s",b"Delay 0.01s")
                    native[key+".dispatch.log"]=log
                    receipt["transcript_sha256"]=__import__("hashlib").sha256(log).hexdigest()
                native[key+".dispatch.json"]=json.dumps(receipt).encode()
            issues,_=self.inspect(parts)
            self.assertTrue(issues)

    def test_layout_wrong_traits_rejected(self):
        parts=fixture()
        parts["signature"]["layouts/narrow/interactions/layout-traits.json"]=json.dumps(dict(screen="customization",largestText=False,highContrast=True,width=390,height=844,tablet=False)).encode()
        self.assertTrue(self.inspect(parts)[0])

    def test_important_off_requires_absent_native_target_and_preserved_other_actions(self):
        def button(identifier, y):
            return dict(type="Button", AXIdentifier=identifier, AXLabel=identifier,
                        frame=dict(x=0, y=y, width=120, height=44))
        search=button("search.open", 115)
        drafts=button("banana.shelf.drafts", 160)
        later=button("banana.shelf.replyLater", 160)
        important=button("banana.shelf.important", 160)
        verify_important_off([search])
        verify_important_off([search,drafts,later], expect_other=True)
        with self.assertRaisesRegex(ValueError, "Disabled Important"):
            verify_important_off([search,important])
        with self.assertRaises(ValueError):
            verify_important_off([search,drafts], expect_other=True)
        with self.assertRaisesRegex(ValueError, "Search overlaps"):
            verify_important_off([search,drafts,button("banana.shelf.replyLater",130)], expect_other=True)
        parts=fixture()
        key="interactions/light-signature-shelf-privacy-enabled.json"
        before=json.loads(parts["signature"][key])
        parts["signature"][key]=json.dumps([n for n in before if n.get("AXIdentifier") != "banana.shelf.important"]).encode()
        issues,_=self.inspect(parts)
        self.assertTrue(any("banana.shelf.important" in issue for issue in issues),issues)
