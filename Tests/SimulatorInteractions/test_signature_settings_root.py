"""Host policy tests only: synthetic observations are never native QA."""
import copy
import hashlib
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest
from unittest.mock import Mock,patch
import zlib
from tools import signature_settings_root as ready
from tools import simulator_interactions as qa


def row(label,y,width=343,x=16,identifier=None,role="AXButton",kind="Button"):
    return dict(type=kind,role=role,AXLabel=label,AXUniqueId=identifier or label,
                enabled=True,frame=dict(x=x,y=y,width=width,height=53))


def tree(*,tablet=False,page="root"):
    width,height=(1032,1376) if tablet else (375,667)
    x,w=(16,320) if tablet else (16,343)
    if page=="root":
        title,first,second="Settings","General","Accessibility"
        y=355
    else:
        title,first,second="Accessibility","Display & Text Size","Motion"
        y=423
        if tablet:x,w=360,656
    heading=dict(type="Heading",role="AXHeading",AXLabel=title,enabled=True,
                 frame=dict(x=x+20,y=32,width=120,height=28))
    navbar=dict(type="Group",role="AXGroup",role_description="Nav bar",AXUniqueId=title,
                enabled=True,children=[heading])
    scroll=dict(type="ScrollArea",role="AXScrollArea",enabled=True,frame=dict(x=x,y=74,width=w,height=height-74),
                children=[row(first,y,w,x),row(second,y+54,w,x)])
    return [dict(type="Application",role="AXApplication",AXLabel="Settings",enabled=True,
                 frame=dict(x=0,y=0,width=width,height=height),children=[navbar,scroll])]


def parts(sample):
    return sample[0]["children"][0]["children"][0],sample[0]["children"][1],sample[0]["children"][1]["children"]


def frame_for(tablet,page):
    _,_,rows=parts(tree(tablet=tablet,page=page))
    f=rows[1]["frame"]
    return tuple(f[k] for k in ("x","y","width","height"))


def observations(*,tablet=False,page="root"):
    # Independently specified synthetic text bounds, not computed by _page().
    w,h=(1032,1376) if tablet else (375,667)
    x=360 if tablet and page=="accessibility" else 16
    y=355 if page=="root" else 423
    labels=("Settings","General","Accessibility") if page=="root" else ("Accessibility","Display & Text Size","Motion")
    rects=[(x+24,38,84,16),(x+56,y+18,110,16),(x+56,y+72,96,16)]
    return [dict(text=label,box=[a/w,b/h,c/w,d/h]) for label,(a,b,c,d) in zip(labels,rects)]


def png(w,h,blank=False):
    def chunk(kind,data):
        return struct.pack(">I",len(data))+kind+data+struct.pack(">I",zlib.crc32(kind+data))
    scan=bytes(w) if blank else (b"\x20\xe9"*((w+1)//2))[:w]
    return (b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",w,h,8,0,0,0,0))
            +chunk(b"IDAT",zlib.compress((b"\0"+scan)*h))+chunk(b"IEND",b""))


TRANSLATION=b"Error: No translation object returned for simulator. This means you have likely specified a point onscreen that is invalid or invisible due to a fullscreen dialog\n"


class SignatureSettingsRootTests(unittest.TestCase):
    def test_native_root_and_destination_only_complete_unique_sidebar_rows(self):
        for tablet in (False,True):
            for page in ready.PAGES:
                sample=tree(tablet=tablet,page=page)
                self.assertEqual(ready._page(sample,page)[-1][-1],frame_for(tablet,page))
                other="accessibility" if page=="root" else "root"
                self.assertIsNone(ready._page(sample,other))
        def rejects(change):
            sample=tree()
            heading,scroll,rows=parts(sample)
            change(sample[0],heading,scroll,rows)
            self.assertIsNone(ready._page(sample))
        rejects(lambda app,h,s,r:app.update(AXLabel="SpringBoard"))
        rejects(lambda app,h,s,r:r.pop(0))
        rejects(lambda app,h,s,r:r.append(copy.deepcopy(r[1])))
        rejects(lambda app,h,s,r:r[1].update(AXUniqueId="BackButton"))
        rejects(lambda app,h,s,r:r[1].update(AXIdentifier="other"))
        rejects(lambda app,h,s,r:r[1].update(enabled=False))
        rejects(lambda app,h,s,r:s.update(enabled=False))
        rejects(lambda app,h,s,r:r[1]["frame"].update(y=650))
        rejects(lambda app,h,s,r:r[1]["frame"].update(height=20))
        rejects(lambda app,h,s,r:r[1]["frame"].update(x=100,width=200))
        rejects(lambda app,h,s,r:r[1]["frame"].update(x=float("nan")))
        rejects(lambda app,h,s,r:h.update(AXLabel="Search"))
        rejects(lambda app,h,s,r:app["children"].append(dict(type="Alert",role="AXAlert",enabled=True)))
        rejects(lambda app,h,s,r:app["children"].append(dict(type="Group",role="AXGroup",role_description="sheet")))
        rejects(lambda app,h,s,r:app["children"].append(dict(type="Group",role="AXGroup",AXModal=True)))
        rejects(lambda app,h,s,r:app["children"].append(dict(type="Keyboard",role="AXKeyboard")))
        rejects(lambda app,h,s,r:s.update(type="Group",role="AXGroup"))
        for kind,role in (("GenericElement","AXGenericElement"),("StaticText","AXStaticText"),
                          ("Slider","AXSlider"),("Heading","AXHeading"),("Group","AXGroup"),
                          ("Button","AXGenericElement")):
            rejects(lambda app,h,s,r:r[1].update(type=kind,role=role))
        # Same geometric bounds in two distinct native scroll ancestors are not the same pane.
        def separate(app,h,s,r):
            other=copy.deepcopy(s)
            other["children"]=[r.pop()]
            app["children"].append(other)
        rejects(separate)
        # Group with a nonempty actual id *and* explicit button traits qualifies.
        sample=tree()
        parts(sample)[2][1].update(type="Group",role="AXGroup",traits=["Button"])
        self.assertIsNotNone(ready._page(sample))
        parts(sample)[2][1].update(AXUniqueId=None)
        self.assertIsNone(ready._page(sample))
        # Native explanatory card title and sidebar duplicates cannot replace the nav heading.
        sample=tree(tablet=True,page="accessibility")
        _,scroll,rows=parts(sample)
        scroll["children"].append(dict(type="Heading",role="AXHeading",AXLabel="Accessibility",
            enabled=True,frame=dict(x=400,y=180,width=140,height=30)))
        self.assertEqual(ready._page(sample,"accessibility")[2][-1][1],32)

    def test_vision_must_bind_exact_actual_label_geometry_and_hash(self):
        for page in ready.PAGES:
            sample=tree(tablet=True,page=page)
            candidate=ready._page(sample,page)
            observed=observations(tablet=True,page=page)
            image={"sha256":"native-image"}
            def match(obs,sha="native-image"):
                return ready._visual_page(candidate,page,image,{"sha256":sha,"observations":obs})
            self.assertIsNotNone(match(observed))
            self.assertIsNone(match([]))  # blank screenshot -> no Vision labels
            self.assertIsNone(match(observed[:-1]))
            self.assertIsNone(match(observed,"stale-image"))
            self.assertIsNone(match(observed+[copy.deepcopy(observed[-1])]))
            shifted=copy.deepcopy(observed);shifted[-1]["box"][0]+=.6
            self.assertIsNone(match(shifted))
            invalid=copy.deepcopy(observed);invalid[-1]["box"][0]=float("nan")
            self.assertIsNone(match(invalid))
            wrong_title=copy.deepcopy(observed);wrong_title[0]["text"]="Not Settings"
            self.assertIsNone(match(wrong_title))
            # A real split-view duplicate heading outside the matched row is disjoint;
            # it is not used as a candidate, nor substituted for the missing target.
            duplicate=copy.deepcopy(observed[-1]);duplicate["box"]=[.01 if page=="accessibility" else .8,.1,.1,.02]
            self.assertIsNotNone(match(observed+[duplicate]))
            self.assertIsNone(match(observed[:-1]+[duplicate]))

    def run_gate(self,responses,*,tablet=False,page="root",expect_success=True,owner="owned",
                 wrong_png=False,ocr_responses=None,deadline_env=None,actual_driver=False,
                 fail_navigation=False):
        with tempfile.TemporaryDirectory() as td:
            sim=Mock(udid="owned",axe="pinned-axe",output=Path(td))
            sim.simctl.return_value="com.apple.Preferences: 123"
            calls=[]
            w,h=(1032,1376) if tablet else (375,667)
            raw=png(w if not wrong_png else w+19,h)
            ax=iter(responses)
            ocr=iter(ocr_responses) if ocr_responses is not None else None
            active_page="root" if actual_driver else page
            root_path=Path(td)/"native-settings-root-readiness"
            def command(argv,**kwargs):
                self.assertGreater(kwargs["timeout"],0)
                self.assertLessEqual(kwargs["timeout"],25)
                if argv[0]=="pinned-axe":
                    calls.append("ax")
                    self.assertEqual(argv,["pinned-axe","describe-ui","--minimal-keys","--udid","owned"])
                    response=next(ax)
                    if isinstance(response,BaseException):
                        raise response
                    if isinstance(response,tuple):
                        code,stdout,stderr=response
                    else:
                        code,stdout,stderr=0,json.dumps(response).encode(),b""
                    return subprocess.CompletedProcess(argv,code,stdout,stderr)
                if argv[:2]==["xcrun","swiftc"]:
                    calls.append("compile")
                    self.assertEqual(Path(argv[2]).name,"signature_settings_ocr.swift")
                    Path(argv[-1]).write_bytes(b"synthetic executable")
                    return subprocess.CompletedProcess(argv,0,b"compile success",b"")
                if Path(argv[0]).name=="settings-ocr":
                    calls.append("vision")
                    self.assertTrue(Path(argv[1]).is_file())
                    response=next(ocr) if ocr is not None else observations(tablet=tablet,page=active_page)
                    if response=="mutate":
                        Path(argv[1]).write_bytes(png(w,h,blank=True))
                        response=observations(tablet=tablet,page=active_page)
                    return subprocess.CompletedProcess(argv,0,json.dumps(response).encode(),b"")
                calls.append("screen")
                self.assertEqual(argv[:5],["xcrun","simctl","io","owned","screenshot"])
                # Distinct actual capture paths must be used, never an old PNG.
                self.assertFalse(Path(argv[-1]).exists())
                Path(argv[-1]).write_bytes(raw if ocr_responses is None else png(w,h,blank=ocr_responses==[[]]*20))
                return subprocess.CompletedProcess(argv,0,b"Image saved\n",b"")
            def navigation(argv,**kwargs):
                nonlocal active_page
                calls.append("tap")
                self.assertEqual(argv,["pinned-axe","tap","-x",str(round(frame_for(tablet,"root")[0]+frame_for(tablet,"root")[2]/2)),
                                       "-y",str(round(frame_for(tablet,"root")[1]+frame_for(tablet,"root")[3]/2)),
                                       "--tap-style","simulator","--udid","owned"])
                statuses=[json.loads(p.read_bytes()) for p in root_path.glob("root-*.status.json")]
                self.assertEqual(len([s for s in statuses if s["result"]=="settled"]),1)
                self.assertTrue(any(s["result"]=="first-positive" for s in statuses))
                active_page="accessibility"
                if fail_navigation:raise RuntimeError("Input stopped. Some input may have been sent")
                return "one navigation command completed"
            sim.run.side_effect=navigation
            env={"BANANA_QA_CREATED_UDID":owner}
            if deadline_env is not None:env["BANANA_QA_DEADLINE_EPOCH"]=deadline_env
            with patch.dict(os.environ,env,clear=True),patch.object(ready.time,"sleep"),patch.object(ready.subprocess,"run",side_effect=command),patch.object(qa,"signature_tap_scroll") as scroll,patch.object(qa,"signature_system_toggle") as toggle:
                def invoke():
                    if actual_driver:
                        qa.signature_enable_reduced_traits(sim)
                    else:
                        with ready.settings_readiness(sim,"com.apple.Preferences: 123") as gate:
                            self.assertEqual(gate.wait(page),frame_for(tablet,page))
                if expect_success:
                    invoke()
                else:
                    with self.assertRaises((AssertionError,RuntimeError)):invoke()
                if actual_driver and expect_success:
                    self.assertEqual([c.args[1] for c in scroll.call_args_list],["system Motion","system Display & Text Size"])
                    self.assertEqual([c.args[1] for c in toggle.call_args_list],["Reduce Motion","Reduce Transparency"])
                    self.assertEqual([c.args for c in sim.simctl.call_args_list],[("launch","com.apple.Preferences"),("terminate","com.apple.Preferences")])
                elif actual_driver:
                    scroll.assert_not_called();toggle.assert_not_called();sim.tap.assert_not_called()
                    sim.simctl.assert_called_once_with("launch","com.apple.Preferences")
                else:
                    sim.run.assert_not_called();sim.simctl.assert_not_called();scroll.assert_not_called();toggle.assert_not_called()
            sim.tap_at.assert_not_called();sim.input.assert_not_called()
            files={f.name:f.read_bytes() for f in root_path.glob("*")}
            return calls,files

    def test_actual_translation_error_waits_read_only_and_requires_two_fresh_visual_positives(self):
        t=tree(tablet=True)
        calls,files=self.run_gate([(1,b"partial stdout\n",TRANSLATION)]+[t]*5,tablet=True)
        self.assertEqual(calls,["ax","screen","ax","screen","compile","ax","screen","vision","ax","ax","screen","vision","ax"])
        self.assertEqual(files["root-attempt-001.ax-before.stdout"],b"partial stdout\n")
        self.assertEqual(files["root-attempt-001.ax-before.stderr"],TRANSLATION)
        self.assertTrue(files["root-attempt-001.screen.png"].startswith(b"\x89PNG"))
        self.assertEqual(json.loads(files["root-attempt-003.status.json"])["result"],"first-positive")
        final=json.loads(files["root-attempt-004.status.json"])
        self.assertEqual(final["result"],"settled")
        self.assertEqual(final["previousPositive"],"root-attempt-003")
        for n in (3,4):
            prefix=f"root-attempt-{n:03d}"
            receipt=json.loads(files[prefix+".vision.receipt.json"])
            self.assertEqual(receipt["sha256"],hashlib.sha256(files[prefix+".screen.png"]).hexdigest())
            self.assertEqual(receipt["observations"],json.loads(files[prefix+".vision.stdout"]))

    def test_changed_trailing_and_visual_geometry_require_fresh_two_pairs(self):
        shifted=tree()
        for r in parts(shifted)[2]:r["frame"]["y"]+=8
        t=tree()
        calls,files=self.run_gate([t,t,shifted]+[t]*4)
        self.assertIn("root-attempt-002.after-failure.png",files)
        self.assertEqual(json.loads(files["root-attempt-004.status.json"])["result"],"settled")
        observed=observations()
        jitter=copy.deepcopy(observed);jitter[-1]["box"][1]+=.01
        calls,files=self.run_gate([t]*9,ocr_responses=[observed,jitter,observed,observed])
        self.assertEqual(json.loads(files["root-attempt-005.status.json"])["previousPositive"],"root-attempt-004")

    def test_blank_wrong_geometry_stale_or_unknown_vision_does_not_authorize_input(self):
        t=tree()
        calls,files=self.run_gate([t]*39,expect_success=False,ocr_responses=[[]]*20)
        self.assertEqual(calls.count("vision"),19)
        self.assertTrue(all(json.loads(v)["result"]!="settled" for k,v in files.items() if k.endswith(".status.json")))
        # Simulated overwrite between PNG capture and Vision receipt: identical AX
        # and exact text alone are insufficient when the capture digest changed.
        calls,files=self.run_gate([t]+[t]*38,expect_success=False,ocr_responses=["mutate"]+[[]]*18)
        first=json.loads(files["root-attempt-002.status.json"])
        self.assertIsNone(first["ocrMatches"])
        self.assertNotEqual(first["screen"]["sha256"],json.loads(files["root-attempt-002.vision.receipt.json"])["sha256"])

    def test_unknown_stopped_or_malformed_ax_is_terminal_and_retained(self):
        for reason in (b"unexpected AX transport error",b"current state: shutdown",b"invalid UTF-8\xff"):
            calls,files=self.run_gate([(1,b"",reason)],expect_success=False)
            self.assertEqual(calls,["ax","screen"])
            self.assertEqual(json.loads(files["root-attempt-001.status.json"])["result"],"terminal")
            self.assertEqual(files["root-attempt-001.ax-before.stderr"],reason)
        calls,files=self.run_gate([(0,b"not JSON",b"")],expect_success=False)
        self.assertEqual(calls,["ax","screen"])
        self.assertEqual(json.loads(files["root-attempt-001.status.json"])["result"],"terminal")

    def test_timeout_raw_diagnostics_wrong_png_owner_and_deadline(self):
        t=tree()
        timeout=subprocess.TimeoutExpired("pinned-axe",12,output=b"partial AX",stderr=b"partial error")
        calls,files=self.run_gate([timeout]+[t]*5)
        self.assertEqual(files["root-attempt-001.ax-before.stdout"],b"partial AX")
        self.assertEqual(files["root-attempt-001.ax-before.stderr"],b"partial error")
        self.assertTrue(json.loads(files["root-attempt-001.ax-before.json"])["timeout"])
        calls,files=self.run_gate([t]*20,expect_success=False,wrong_png=True)
        self.assertEqual(calls,["ax","screen"]*20)
        self.assertTrue(all(json.loads(v)["screenReason"]=="native screenshot extent/integrity mismatch"
                            for k,v in files.items() if k.endswith(".status.json")))
        calls,files=self.run_gate([(1,b"",TRANSLATION)]*20,expect_success=False)
        self.assertEqual(calls,["ax","screen"]*20)
        calls,files=self.run_gate([],expect_success=False,owner="wrong")
        self.assertEqual(calls,[]);self.assertEqual(files,{})
        calls,files=self.run_gate([],expect_success=False,deadline_env="1")
        self.assertEqual(calls,[])

    def test_one_navigation_then_native_destination_required_before_later_inputs(self):
        root=tree()
        dest=tree(page="accessibility")
        calls,files=self.run_gate([root]*5+[dest]*4,actual_driver=True)
        self.assertEqual(calls.count("tap"),1)
        self.assertEqual(calls.count("compile"),1)
        self.assertEqual(calls.count("vision"),4)
        self.assertEqual(json.loads(files["accessibility-attempt-002.status.json"])["result"],"settled")
        self.assertEqual(json.loads(files["accessibility-navigation.json"])["response"],"one navigation command completed")
        # Native command may report success yet stay on root; no scroll/toggle follows.
        calls,files=self.run_gate([root]*25,actual_driver=True,expect_success=False)
        self.assertEqual(calls.count("tap"),1)
        self.assertTrue(all(json.loads(v)["result"]!="settled" for k,v in files.items()
                            if k.startswith("accessibility-attempt") and k.endswith(".status.json")))
        calls,files=self.run_gate([root]*5,actual_driver=True,expect_success=False,fail_navigation=True)
        self.assertEqual(calls.count("tap"),1)
        self.assertIn("Some input may have been sent",json.loads(files["accessibility-navigation.json"])["error"])
        self.assertFalse(any(k.startswith("accessibility-attempt") for k in files))
        calls,files=self.run_gate([(1,b"",TRANSLATION)]*20,actual_driver=True,expect_success=False)
        self.assertNotIn("tap",calls)

    def test_shared_monotonic_budget_cannot_be_reset_for_destination(self):
        with tempfile.TemporaryDirectory() as td:
            sim=Mock(udid="owned",axe="pinned-axe",output=Path(td))
            with patch.dict(os.environ,{"BANANA_QA_CREATED_UDID":"owned"},clear=True),patch.object(ready.time,"monotonic",side_effect=[100.,159.,160.,180.]),patch.object(ready.subprocess,"run") as command:
                with ready.settings_readiness(sim,"launch") as gate:
                    self.assertEqual(gate.remaining(30),1.)
                    with self.assertRaises(AssertionError):gate.wait("accessibility")
                    command.assert_not_called()
                with self.assertRaisesRegex(AssertionError,"Prior native Settings readiness evidence"):
                    with ready.settings_readiness(sim,"launch"):
                        self.fail("Existing evidence must never be overwritten")


if __name__=="__main__":
    unittest.main()
