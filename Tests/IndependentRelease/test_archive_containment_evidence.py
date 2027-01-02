"""Synthetic policy tests only; not simulator evidence."""
import copy
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from zipfile import ZipFile
from Tests.IndependentRelease.archive_containment_evidence import (
    ARCHIVE, SAVED, PEER, ARCHIVED, ARCHIVE_SECRETS, SAVED_SECRETS, INDIVIDUAL_SECRETS, SECOND_PEER, SECOND_SECRET,
    CASES, ARCHIVE_CHECKPOINTS, INDIVIDUAL_CHECKPOINTS, verify, verify_archive,
    verify_individual, verify_route, verify_tablet, verify_warm_transition,
)
SHA="a"*40
BUILD="native-build"
PNG=b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR"+b"\0\0\0\1\0\0\0\1"+b"\0"*9
MOV=b"\x00\x00\x00\x0cftypisom"
PHONE_UDID="00000000-0000-0000-0000-000000000002"


def node(label="",value=None,kind="Button",ident=None,x=0,w=250):
    return dict(type=kind,AXLabel=label,AXValue=value,AXUniqueId=ident,enabled=True,frame=dict(x=x,y=80,width=w,height=50))


def locked(heading):
    reset=node("Reset Password",ident="archive.unlock.reset")
    reset["frame"].update(y=142,height=44)
    return [node(heading,kind="StaticText"),node("Password",kind="SecureTextField",ident="archive.unlock.password"),
            node("Unlock",ident="archive.unlock.submit"),node("Close",ident="archive.unlock.close"),reset]


def settings_tree(*rows):
    app=node("BananaGram",kind="Application",x=0,w=402)
    app["frame"].update(y=0,height=874)
    settings=node("Settings",kind="RadioButton",x=289,w=88)
    settings["frame"].update(y=793,height=56)
    app["children"]=[*rows,settings]
    return [app]


def reveal_log():
    # Synthetic fixture for checker rejection tests, not native input evidence.
    return (
        "target=Settings RadioButton frame=(289, 793, 88, 56)\n"
        "steps=10 cache=perBatch native_tap_style=simulator\n"
        "step=tap --label Settings --element-type RadioButton --tap-style simulator --post-delay 0.08\n" +
        "".join(f"{0.04+i*0.14:.3f} Performing HID event...\n{0.1+i*0.14:.3f} HID event performed successfully.\n" for i in range(10)) +
        "1.400 ✓ Batch completed successfully (10 steps)\n"
        "host_receipt_gaps_seconds=" + ",".join(["0.140"]*9)+"\n"
    )


def archive_trees():
    trees={
        "before":[node(ARCHIVE,ARCHIVED),node(SAVED,SAVED_SECRETS[0])],
        "ordinary-archive":[node(ARCHIVED)],
        "warm":[node(PEER)],"cold-hidden":[node(PEER)],"relocked":[node(PEER)],
        "settings-hidden":settings_tree(node("Devices")),"saved-relocked":settings_tree(node("Devices")),
        "settings-revealed":[node("Devices"),node(SAVED)],
        "revealed":[node(ARCHIVE)],"tap-cancelled":[node(ARCHIVE)],"preview-cancelled":[node(ARCHIVE)],
        "tap-locked":locked("Archive Is Locked"),"preview-locked":locked("Archive Is Locked"),
        "unlocked":[node(ARCHIVED)],"saved-locked":locked("Saved Messages Are Protected"),
        "saved-cancelled":settings_tree(node("Devices")),"saved-unlocked":[node("Links")],
        "management-menu":[node("Remove Archive Password")],
        "management-prompt":[node("Remove Archive Password",kind="StaticText"),node("Password",kind="SecureTextField",ident="archive.password.input")],
        "management-removed":[node(ARCHIVE,ARCHIVED),node(SAVED,SAVED_SECRETS[0])],
    }
    assert set(trees)==set(ARCHIVE_CHECKPOINTS)
    return trees


def individual_trees():
    ordinary=[node(ARCHIVE,ARCHIVED),node(SAVED,SAVED_SECRETS[0])]
    trees={"before":[node(PEER,INDIVIDUAL_SECRETS[0])],"warm":[node(PEER),*ordinary],"redacted":[node(PEER)],
           "second-before":[node(PEER),node(SECOND_PEER,SECOND_SECRET),*ordinary],
           "second-warm":[node(PEER),node(SECOND_PEER),*ordinary],
           "generic-before":[node(PEER,INDIVIDUAL_SECRETS[0]),node(SECOND_PEER,SECOND_SECRET),*ordinary],
           "generic-warm":[node(PEER,INDIVIDUAL_SECRETS[0]),node(SECOND_PEER,SECOND_SECRET),node(SAVED,SAVED_SECRETS[0])],
           "generic-settled":[node(PEER,INDIVIDUAL_SECRETS[0]),node(SECOND_PEER,SECOND_SECRET),node(SAVED,SAVED_SECRETS[0])],
           "reference-menu":[node("Remove Chat Lock")],"remove-locked":locked("Locked Chat"),
           "remove-cancelled":[node(PEER)],"unlocked":[node("",INDIVIDUAL_SECRETS[0],ident="message.1001")],
           "relocked":[node(PEER)]}
    assert set(trees)==set(INDIVIDUAL_CHECKPOINTS)
    return trees


def warm_trace(scenario,action,final_tree,udid=PHONE_UDID):
    control=node(action)
    before=[control]
    if action=="Done":
        before.extend([node("Confirm Password",kind="StaticText"),node("Password","••••",kind="SecureTextField",ident="archive.password.confirm")])
    if action=="Lock Now": before.append(node("Protected Archive",kind="StaticText"))
    step="tap -x 125 -y 105 --tap-style physical"
    return dict(scenario=scenario,action=action,udid=udid,argv=["batch","--udid",udid,"--verbose","--step",step],target=[0,80,250,50],step=step,
                before=before,submit_ms=500,receipt_ms=600,samples=[dict(elapsed_ms=700,tree=final_tree)])


WARM_LOG=f"Target (FBSimulator) obtained: {PHONE_UDID}\nPerforming HID event...\nSending Touch down at (125,105)\nDelay 0.25s\nSending Touch up at (125,105)\nHID event performed successfully.\n✓ Batch completed successfully (1 steps)\n"


def route(tablet=False):
    return dict(screen="chats",accountId=777001,controller="ChatListV2Screen",viewAttached=True,rootTabSelected=True,width=320 if tablet else 402,height=874)


def tablet_trees():
    return ([node("Виктор Кравцов",x=0,w=300),node(PEER,ident="chat.title",x=400)],
            [node(PEER,x=0,w=300),node("Виктор Кравцов",ident="chat.title",x=400),node("",value="Спасибо, посмотрю вечером",ident="message.1002",x=400)])


class ArchiveContainmentEvidenceTests(unittest.TestCase):
    def fixture(self):
        members={"commit.txt":SHA,"status.txt":"stage=complete\nstatus=0",
                 "phase.txt":"archive-containment","interaction-scope.txt":"--archive-containment",
                 "interaction-status.txt":"0","environment.txt":SHA+"\nXcode 26.6\narchive-containment mobile com.apple.CoreSimulator.SimDeviceType.iPhone-17 00000000-0000-0000-0000-000000000002\narchive-containment tablet com.apple.CoreSimulator.SimDeviceType.iPad-Pro 00000000-0000-0000-0000-000000000001\n",
                 "shard-provenance.json":json.dumps(dict(commit=SHA,buildId=BUILD,phase="archive-containment",ipaSha256="b"*64)),
                 "preflight.log":"p"*64,"simulator-build.log":"b"*64}
        def shot(stem,tree):
            members[stem+".json"]=json.dumps(tree)
            members[stem+".png"]=PNG
        results=[]
        for a in ("light","dark"):
            for c in CASES:
                name=a+"-"+c
                results.append(dict(scenario=name,passed=True,failure=None,seconds=1.2))
                stem="interactions/"+name
                shot(stem,[node("actual screen")])
                members[stem+".mp4"]=MOV
            for stem,stages in (("archive-containment",("initial","cold")),("individual-containment",("initial",))):
                for stage in stages:
                    members[f"interactions/{a}-{stem}-{stage}-route.json"]=json.dumps(route())
            for c in ("archive","saved","management"):
                stem=f"interactions/{a}-archive-containment-{c}-reveal-input"
                members[stem+".log"]=reveal_log()
                members[stem+".ax.json"]=json.dumps(settings_tree(node("Devices")))
            for stem,trees in (("archive-containment",archive_trees()),("individual-containment",individual_trees())):
                for k,v in trees.items():
                    shot(f"interactions/{a}-{stem}-{k}",v)
            for stem,scenario,action,tree in (
                ("archive-containment","archive-scope-containment","Done",archive_trees()["warm"]),
                ("individual-containment","individual-preview-containment","Done",individual_trees()["warm"]),
                ("individual-containment-second","individual-preview-containment","Lock Chat",individual_trees()["second-warm"]),
                ("individual-containment-generic","individual-preview-containment","Done",individual_trees()["generic-warm"]),
            ):
                name=f"interactions/{a}-{stem}-warm-input"
                members[name+".json"]=json.dumps(warm_trace(f"{a}-{scenario}",action,tree))
                members[name+".log"]=WARM_LOG
        members["interactions/results.json"]=json.dumps(results)
        layout="layouts/tablet/"
        members[layout+"interaction-scope.txt"]="--archive-containment-tablet"
        case="light-archive-tablet-master-selection"
        members[layout+"interactions/results.json"]=json.dumps([dict(scenario=case,passed=True,failure=None,seconds=1.1)])
        shot(layout+"interactions/"+case,[node("actual native tablet")])
        members[layout+"interactions/"+case+".mp4"]=MOV
        members[layout+"interactions/light-archive-containment-tablet-route.json"]=json.dumps(route(True))
        first,second=tablet_trees()
        shot(layout+"interactions/tablet-master-first",first)
        shot(layout+"interactions/tablet-master-second",second)
        for scope,layout,phone,legacy in (("archive-settings-lock","layouts/archive-settings/","00000000-0000-0000-0000-000000000003",False),
                                         ("archive-settings-legacy-lock","layouts/archive-settings-legacy/","00000000-0000-0000-0000-000000000004",True)):
            members["environment.txt"]+=scope+" mobile com.apple.CoreSimulator.SimDeviceType.iPhone-17 "+phone+"\n"
            members[layout+"interaction-scope.txt"]="--"+scope
            cases=[]
            for a in ("light","dark"):
                scenario=a+"-"+scope+"-regression"
                cases.append(dict(scenario=scenario,seconds=1.2,failure=None,passed=True))
                files=layout+"interactions/"
                stem=files+a+"-archive-settings-lock-"
                shot(files+scenario,[node(PEER)])
                members[files+scenario+".mp4"]=MOV
                for stage in ("initial","cold"):
                    members[stem+stage+"-route.json"]=json.dumps(route() | {"controller": "ChatListControllerImpl" if legacy else "ChatListV2Screen"})
                for stage in ("immediate","lock-now","cold","remove"):
                    trace=files+a+"-archive-containment-settings-route-"+stage+"-reveal-input"
                    members[trace+".log"]=reveal_log()
                    members[trace+".ax.json"]=json.dumps(settings_tree(node("Devices")))
                shot(stem+"unconfigured-settings",[node("Protected Archive"),node("Set Archive Password")])
                shot(stem+"persisted-settings",[node("Archive and Saved Messages are protected"),node("Change Password"),node("Lock Now")])
                for stage,action in (("enrollment","Done"),("lock-now","Lock Now"),("change","Done")):
                    trace=stem+stage+"-warm-input"
                    members[trace+".log"]=WARM_LOG.replace(PHONE_UDID,phone)
                    members[trace+".json"]=json.dumps(warm_trace(scenario,action,[node(PEER)],udid=phone))
                    shot(stem+stage+"-warm",[node(PEER)])
                for stage in ("immediate","explicit-unlock","lock-now-reentry","cold"):
                    shot(stem+stage+"-challenge",locked("Archive Is Locked"))
                shot(stem+"old-password-rejected",locked("Archive Is Locked")+[node("Incorrect password")])
                shot(stem+"replacement-unlocked",[node(ARCHIVED)])
                shot(stem+"back-relocked",[node(PEER)])
                shot(stem+"removed",[node(ARCHIVE,ARCHIVED),node(SAVED,SAVED_SECRETS[0])])
            members[layout+"interactions/results.json"]=json.dumps(cases)
        return members

    def inspect(self,members):
        with tempfile.TemporaryDirectory() as tmp:
            path=Path(tmp)/"native.zip"
            with ZipFile(path,"w") as z:
                for name,value in members.items():
                    z.writestr(name,value)
            return verify(path,hashlib.sha256(path.read_bytes()).hexdigest(),SHA,BUILD)

    def test_warm_transition_rejects_old_post_dismiss_preview_and_stale_or_missing_input(self):
        good=warm_trace("light-archive-scope-containment","Done",[node(PEER)])
        args=("light-archive-scope-containment","Done",ARCHIVE_SECRETS+SAVED_SECRETS,(PEER,),(ARCHIVE,SAVED))
        verify_warm_transition(good,WARM_LOG,*args,udid=PHONE_UDID)
        for patch in (
            {"samples":[]},
            {"samples":[dict(elapsed_ms=700,tree=[node(ARCHIVE,ARCHIVED),node(PEER)]),*good["samples"]]},
            {"samples":[dict(elapsed_ms=599,tree=[node(PEER)])]},
            {"samples":[dict(elapsed_ms=700,tree=[])]},
            {"before":[node("Done")]},
            {"step":"tap -x 1 -y 1 --tap-style physical"},
            {"udid":"wrong-device"},
            {"argv":["batch","--udid","wrong-device","--step",good["step"]]},
            {"scenario":"different-scenario"},
        ):
            with self.subTest(patch=patch),self.assertRaises(ValueError):
                verify_warm_transition({**good,**patch},WARM_LOG,*args,udid=PHONE_UDID)
        for log in (WARM_LOG+WARM_LOG,WARM_LOG.replace("HID event performed successfully.",""),WARM_LOG.replace("(125,105)","(126,105)"),WARM_LOG.replace(PHONE_UDID,"wrong-device"),WARM_LOG.replace("Delay 0.25s","Delay 0.10s")):
            with self.assertRaises(ValueError):
                verify_warm_transition(good,log,*args,udid=PHONE_UDID)
        missing=self.fixture()
        del missing["interactions/dark-archive-containment-warm-input.json"]
        with self.assertRaises((KeyError,ValueError)):
            self.inspect(missing)

    def test_generic_reenrollment_preserves_saved_and_individual_preview_scope(self):
        good=individual_trees()
        verify_individual(good)
        for key,tree in (
            ("generic-before",[node(PEER),node(SECOND_PEER,SECOND_SECRET),node(ARCHIVE,ARCHIVED),node(SAVED,SAVED_SECRETS[0])]),
            ("generic-warm",[*good["generic-warm"],node(ARCHIVE,ARCHIVED)]),
            ("generic-warm",[node(PEER,INDIVIDUAL_SECRETS[0]),node(SECOND_PEER,SECOND_SECRET)]),
            ("generic-settled",[node(PEER),node(SECOND_PEER,SECOND_SECRET),node(SAVED,SAVED_SECRETS[0])]),
        ):
            with self.subTest(key=key),self.assertRaises(ValueError):
                verify_individual({**good,key:tree})
        missing=self.fixture()
        del missing["interactions/light-individual-containment-generic-warm-input.json"]
        with self.assertRaises((KeyError,ValueError)):
            self.inspect(missing)

    def test_exact_complete_and_missing_checkpoint(self):
        self.assertEqual(self.inspect(self.fixture())["native_interactions"],9)
        for missing in ("interactions/light-archive-containment-tap-locked.png","interactions/dark-individual-containment-reference-menu.json","layouts/tablet/interactions/tablet-master-second.json"):
            bad=self.fixture()
            del bad[missing]
            with self.assertRaises((KeyError,ValueError)):
                self.inspect(bad)

    def test_settings_route_is_additive_exact_and_not_substitutable(self):
        layout="layouts/archive-settings/"
        stem=layout+"interactions/dark-archive-settings-lock-"
        for missing in (layout+"interaction-scope.txt",layout+"interactions/results.json",
                        stem+"cold-route.json",stem+"old-password-rejected.png",
                        stem+"regression.mp4",stem+"lock-now-warm-input.log",stem+"change-warm-input.json"):
            bad=self.fixture(); bad.pop(missing)
            with self.subTest(missing=missing),self.assertRaises((KeyError,ValueError)):
                self.inspect(bad)
        baseline=self.fixture()
        same_phone=baseline["environment.txt"].replace("00000000-0000-0000-0000-000000000003",PHONE_UDID)
        bad_receipt=baseline[stem+"lock-now-warm-input.log"].replace("00000000-0000-0000-0000-000000000003",PHONE_UDID)
        leaked=locked("Archive Is Locked")+[node(ARCHIVED)]
        for path,value in (("environment.txt",same_phone),(stem+"lock-now-warm-input.log",bad_receipt),
                          (stem+"immediate-challenge.json", json.dumps(leaked)),
                          (stem+"old-password-rejected.json",json.dumps(locked("Archive Is Locked"))),
                          (stem+"replacement-unlocked.json",json.dumps(locked("Archive Is Locked"))),
                          (stem+"back-relocked.json",json.dumps([node(PEER),node(ARCHIVE,ARCHIVED)]))):
            with self.subTest(path=path),self.assertRaises(ValueError):
                self.inspect({**baseline,path:value})
        # A still-present Settings screen must not count as reaching the
        # redacted main list just because an underlying root exists in AX.
        path=stem+"lock-now-warm-input.json"; trace=json.loads(baseline[path])
        trace["samples"][0]["tree"].append(node("Protected Archive"))
        with self.assertRaises(ValueError):
            self.inspect({**baseline,path:json.dumps(trace)})

    def test_real_legacy_cannot_be_substituted_with_v2_or_reused_phone(self):
        baseline=self.fixture()
        a="layouts/archive-settings-legacy/interactions/light-archive-settings-lock-initial-route.json"
        b=a.replace("archive-settings-legacy/","archive-settings/")
        self.assertNotEqual(baseline[a],baseline[b])
        for path,value in ((a,baseline[b]),(b,baseline[a]),
                ("environment.txt",baseline["environment.txt"].replace("00000000-0000-0000-0000-000000000004","00000000-0000-0000-0000-000000000003"))):
            with self.subTest(path=path),self.assertRaises(ValueError):
                self.inspect({**baseline,path:value})
        missing=self.fixture()
        del missing["layouts/archive-settings-legacy/interactions/light-archive-settings-lock-old-password-rejected.png"]
        with self.assertRaises((KeyError,ValueError)):
            self.inspect(missing)

    def test_reveal_exact_target_dispatch_and_cadence_binding(self):
        path="interactions/dark-archive-containment-saved-reveal-input.log"
        good=reveal_log()
        for invalid in (
                "✓ Batch completed successfully (10 steps)",
                good.replace("RadioButton frame","Button frame"),
                good.replace("(289, 793, 88, 56)","(201, 793, 88, 56)"),
                good.replace("native_tap_style=simulator","native_tap_style=physical"),
                good.replace("--post-delay 0.08","--post-delay 0.18"),
                good.replace("0.100 HID event performed successfully.\n",""),
                good.replace("0.100 HID event performed successfully.\n","0.100 HID event performed successfully.\n"*2),
                good.replace("✓ Batch completed successfully (10 steps)","✓ Batch completed successfully (11 steps)"),
                good.replace("1.400 ✓","0.200 ✓"),
                good.replace("1.360 HID event performed successfully.\n1.400 ✓ Batch completed successfully (10 steps)\n",
                             "1.360 ✓ Batch completed successfully (10 steps)\n1.360 HID event performed successfully.\n"),
                good.replace("0.140,0.140","0.240,0.140",1),
                good.replace("0.140,0.140","0.140",1),
                good.replace("0.240 HID","0.010 HID",1)):
            with self.subTest(log=invalid),self.assertRaises(ValueError):
                self.inspect({**self.fixture(),path:invalid})
        key="interactions/dark-archive-containment-saved-reveal-input.ax.json"
        bad=self.fixture()
        del bad[key]
        with self.assertRaises((KeyError,ValueError)):
            self.inspect(bad)
        for invalid_tree in ([node("Devices")],settings_tree(node("Devices"),node(SAVED)),
                             settings_tree(node("Another page")),settings_tree(node("Devices"),node("",SAVED_SECRETS[0]))):
            with self.subTest(tree=invalid_tree),self.assertRaises(ValueError):
                self.inspect({**self.fixture(),key:json.dumps(invalid_tree)})
        disabled=settings_tree(node("Devices"))
        disabled[0]["children"][-1]["enabled"]=False
        with self.assertRaises(ValueError):
            self.inspect({**self.fixture(),key:json.dumps(disabled)})

    def test_timing_invalid_recovery_requires_complete_honest_same_target_evidence(self):
        path="interactions/dark-archive-containment-saved-reveal-input"
        trace=path+"-timing-invalid"
        base=reveal_log()
        # Shift all later starts/receipts by 0.60s, proving a real >0.4
        # idle interval from receipt 4 to the next actual HID dispatch.
        lines=base.splitlines()
        shifted=[]
        for line in lines:
            parts=line.split(" ",1)
            try: time=float(parts[0])
            except ValueError: shifted.append(line);continue
            shifted.append(f"{time+(0.6 if time>=0.6 else 0):.3f} {parts[1]}")
        shifted[-1]="host_receipt_gaps_seconds="+",".join(["0.140"]*3+["0.740"]+["0.140"]*5)
        stalled="\n".join(shifted)+"\n"
        fixtures=self.fixture()
        waited=dict(reason="revealed actual Saved Messages Settings row did not appear",
                    elapsed_ms=15100,hidden_reads=7,other_reads=0)
        additions={trace+".log":stalled,trace+".ax.json":fixtures[path+".ax.json"],
                   trace+".after.ax.json":fixtures[path+".ax.json"],trace+".wait.json":json.dumps(waited)}
        self.assertEqual(self.inspect({**fixtures,**additions})["native_interactions"],9)
        for invalid in (
                {trace+".log":base}, # valid timing can't justify new input
                {trace+".log":base.replace("0.140,0.140","0.740,0.140",1)}, # forged footer
                {trace+".log":stalled.replace("1.200 Performing HID event...", "0.600 Performing HID event...")}, # slow event, not idle
                {trace+".log":stalled.replace("Performing HID event...","missing native dispatch",1)},
                {trace+".log":stalled.replace("0.100 HID event performed successfully.\n","",1)},
                {trace+".after.ax.json":json.dumps(settings_tree(node("Devices"),node(SAVED)))},
                {trace+".after.ax.json":json.dumps(settings_tree(node("Devices"),node("",SAVED_SECRETS[0])))},
                {trace+".log":stalled.replace("(289, 793, 88, 56)","(280, 793, 88, 56)")},
                {path+".log":stalled}, # second input invalid even though fixture claims semantic success
                {trace+".wait.json":json.dumps({**waited,"elapsed_ms":14999})},
                {trace+".wait.json":json.dumps({**waited,"hidden_reads":0})},
                {trace+".wait.json":json.dumps({**waited,"other_reads":1})},
                {trace+".wait.json":json.dumps({**waited,"reason":waited["reason"]+": AX timeout"})},
                {trace+".unexpected.log":stalled}):
            with self.subTest(invalid=invalid),self.assertRaises(ValueError):
                self.inspect({**fixtures,**additions,**invalid})
        # At the 402ms rounding margin the first trial is not classified
        # invalid. Shift later starts/receipts by .322 instead of .600.
        edge=[]
        for line in base.splitlines():
            parts=line.split(" ",1)
            try: timestamp=float(parts[0])
            except ValueError: edge.append(line);continue
            edge.append(f"{timestamp+(.322 if timestamp>=.6 else 0):.3f} {parts[1]}")
        edge[-1]="host_receipt_gaps_seconds="+",".join(["0.140"]*3+["0.462"]+["0.140"]*5)
        with self.assertRaises(ValueError):
            self.inspect({**fixtures,**additions,trace+".log":"\n".join(edge)+"\n"})
        # A subpixel discrepancy might still match the rounded transcript
        # header tolerance, but the actual same-target AX geometry must match.
        changed=json.loads(additions[trace+".after.ax.json"])
        changed[0]["children"][-1]["frame"]["x"]+=0.125
        changed_ax=json.dumps(changed)
        with self.assertRaises(ValueError):
            self.inspect({**fixtures,**additions,trace+".after.ax.json":changed_ax,
                          path+".ax.json":changed_ax})
        for missing in additions:
            bad={**fixtures,**additions}
            del bad[missing]
            with self.assertRaises((KeyError,ValueError)):
                self.inspect(bad)
        bad={**fixtures,**additions}
        results=json.loads(bad["interactions/results.json"])
        for result in results:
            if result["scenario"]=="dark-archive-scope-containment":
                result.update(passed=False,failure="second real trial failed")
        bad["interactions/results.json"]=json.dumps(results)
        with self.assertRaises(ValueError):
            self.inspect(bad)

    def test_real_reset_password_target_required_on_every_lock(self):
        # Simulated checker fixtures only. A native run must supply the real AX.
        for appearance in ("light","dark"):
            for stem,checkpoint in (("archive-containment","tap-locked"),
                                    ("archive-containment","preview-locked"),
                                    ("archive-containment","saved-locked"),
                                    ("individual-containment","remove-locked")):
                key=f"interactions/{appearance}-{stem}-{checkpoint}.json"
                for fault in ("missing","duplicate","old-height","narrow","disabled","label","overlap"):
                    with self.subTest(appearance=appearance,checkpoint=checkpoint,fault=fault):
                        bad=self.fixture()
                        tree=json.loads(bad[key])
                        reset=next(n for n in tree if n.get("AXUniqueId")=="archive.unlock.reset")
                        if fault=="missing":
                            tree.remove(reset)
                        elif fault=="duplicate":
                            tree.append(copy.deepcopy(reset))
                        elif fault=="old-height":
                            reset["frame"]["height"]=30
                        elif fault=="narrow":
                            reset["frame"]["width"]=30
                        elif fault=="disabled":
                            reset["enabled"]=False
                        elif fault=="label":
                            reset["AXLabel"]=""
                        elif fault=="overlap":
                            reset["frame"]["y"]=110
                        bad[key]=json.dumps(tree)
                        with self.assertRaises(ValueError):
                            self.inspect(bad)

    def test_wrong_renderer_and_old_visible_content_fail(self):
        bad=copy.deepcopy(route())
        bad["controller"]="ChatListControllerImpl"
        with self.assertRaises(ValueError):
            verify_route(bad)
        a=archive_trees()
        a["revealed"]=[node(ARCHIVE,ARCHIVED)]
        with self.assertRaises(ValueError):
            verify_archive(a)
        a=archive_trees()
        a["preview-locked"].append(node("hidden",value=ARCHIVE_SECRETS[2]))
        with self.assertRaises(ValueError):
            verify_archive(a)
        i=individual_trees()
        i["redacted"]=[node(PEER,INDIVIDUAL_SECRETS[0])]
        with self.assertRaises(ValueError):
            verify_individual(i)
        i=individual_trees()
        i["reference-menu"].append(dict(AXHint=INDIVIDUAL_SECRETS[1]))
        with self.assertRaises(ValueError):
            verify_individual(i)

    def test_tablet_hittable_layout_and_duplicates(self):
        first,second=tablet_trees()
        verify_tablet(first,second)
        first.append(copy.deepcopy(first[0]))
        with self.assertRaises(ValueError):
            verify_tablet(first,second)
        first,second=tablet_trees()
        second[1]["frame"]["x"]=100
        with self.assertRaises(ValueError):
            verify_tablet(first,second)


if __name__=="__main__":
    unittest.main()
