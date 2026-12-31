"""Synthetic policy controls only. Actual native screenshots are still required."""
import hashlib
import copy
import struct
import unittest
import zlib
from system_settings_toggle import (visual_target,known_visual_target,valued_target,switch_pixels,
                                    verify_toggle_evidence,verify_original_capture,KNOWN_IDS,off_touch_point,physical_step,verify_dispatch)

def fixture_tree(label,uid,state=None,heading=None,w=375,h=667):
    page=heading or ("Motion" if label=="Reduce Motion" else "Display & Text Size")
    def item(kind,label,rect,**extra):
        x,y,rw,rh=rect
        return dict(type=kind,AXLabel=label,enabled=True,frame=dict(x=x,y=y,width=rw,height=rh),**extra)
    row=item("Group",None if state is None else label,(16,91.5,343,53),AXUniqueId=uid,AXValue=state)
    return [item("Application","Settings",(0,0,w,h),children=[
        item("Heading",page,(155,31.5,70,21)),
        item("Group",None,(0,20,w,54),AXUniqueId=page),row])]

def fixture_png(state,ambiguous=False,dark=False):
    w,h=375,667
    # 1x synthetic non-interlaced RGB screenshot for pixel-policy tests.
    rows=[]
    for y in range(h):
        row=bytearray((b"\x1c\x1c\x1e" if dark else b"\xff\xff\xff")*w)
        if 108<=y<128:
            for x in range(280,345):
                rgb=((48,209,88) if dark else (52,199,89)) if state and x<315 else (((99,99,102) if dark else (197,197,199)) if not state and x>=315 else (255,255,255))
                if ambiguous:
                    rgb=(200,60,50)
                row[x*3:x*3+3]=bytes(rgb)
        rows.append(b"\0"+row)
    def chunk(kind,data):
        return struct.pack(">I",len(data))+kind+data+struct.pack(">I",zlib.crc32(kind+data)&0xffffffff)
    return b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",w,h,8,2,0,0,0))+chunk(b"sRGB",b"\0")+chunk(b"IDAT",zlib.compress(b"".join(rows)))+chunk(b"IEND",b"")

def fixture_ocr(label,raw):
    return dict(sha256=hashlib.sha256(raw).hexdigest(),
                observations=[dict(text=label,box=[32/375,110/667,130/375,18/667])])

def fixture_receipt(label,uid,before_state=False,mode="visual"):
    before=fixture_png(before_state)
    after=fixture_png(True)
    if mode=="visual":
        first_tree=fixture_tree(label,uid)
        after_tree=fixture_tree(label,uid)
        resolver=known_visual_target if label in KNOWN_IDS else visual_target
        first=resolver(first_tree,before,label,fixture_ocr(label,before))
        last=resolver(after_tree,after,label,fixture_ocr(label,after))
    else:
        first_tree=fixture_tree(label,uid,"On" if before_state else "Off")
        after_tree=fixture_tree(label,uid,"On")
        first=valued_target(first_tree,label)
        last=valued_target(after_tree,label)
    first["screenshot_sha256"]=hashlib.sha256(before).hexdigest()
    last["screenshot_sha256"]=hashlib.sha256(after).hexdigest()
    prefix="native-settings-"+label.lower().replace(" ","-")+"-capture-"
    first["capture_prefix"]=prefix+"002"
    last["capture_prefix"]=prefix+"004"
    prior={**first,"capture_prefix":prefix+"001"}
    return first_tree,before,after_tree,after,dict(preceding=prior,before=first,after=last,taps=int(not before_state))

def fixture_dispatch(label,before,raw,udid):
    receipt=dict(mode="already-on" if before["state"] else "physical",
                 capture_prefix=before["capture_prefix"],screenshot_sha256=hashlib.sha256(raw).hexdigest(),udid=udid)
    if before["state"]:
        return receipt,""
    point=off_touch_point(label,before,raw)
    transcript=(f"Target (FBSimulator) obtained: {udid}\nPerforming HID event...\n"
                f"Sending Touch down at ({point[0]},{point[1]})\nDelay 0.25s\n"
                f"Sending Touch up at ({point[0]},{point[1]})\nHID event performed successfully.\n"
                "✓ Batch completed successfully (1 steps)\n")
    receipt.update(point=point,step=physical_step(point),returncode=0,
                   transcript_sha256=hashlib.sha256(transcript.encode()).hexdigest())
    return receipt,transcript


class SystemSettingsToggleTests(unittest.TestCase):
    def test_known_motion_and_ocr_discovered_transparency(self):
        for label,uid in (("Reduce Motion","REDUCE_MOTION"),("Reduce Transparency","REDUCE_TRANSPARENCY")):
            for mode in ("AX","visual"):
                for state in (False,True):
                    with self.subTest(label=label,mode=mode,state=state):
                        verify_toggle_evidence(label,*fixture_receipt(label,uid,state,mode))
        self.assertFalse(switch_pixels(fixture_png(False),375,667,(16,91.5,343,53)))
        self.assertTrue(switch_pixels(fixture_png(True),375,667,(16,91.5,343,53)))
        self.assertFalse(switch_pixels(fixture_png(False,dark=True),375,667,(16,91.5,343,53)))
        self.assertTrue(switch_pixels(fixture_png(True,dark=True),375,667,(16,91.5,343,53)))
        with self.assertRaises(ValueError):
            switch_pixels(fixture_png(False,ambiguous=True),375,667,(16,91.5,343,53))

    def test_known_id_never_depends_on_exact_ocr_row_overlap(self):
        label="Reduce Motion"
        tree=fixture_tree(label,"REDUCE_MOTION")
        raw=fixture_png(False)
        ocr=fixture_ocr(label,raw)
        ocr["observations"][0]["box"]=[.1,.12,.27,.015] # exact text valid but no row match
        with self.assertRaises(ValueError):
            visual_target(tree,raw,label,ocr)
        known=known_visual_target(tree,raw,label,ocr)
        self.assertIs(known["state"],False)
        self.assertEqual(known["id"],"REDUCE_MOTION")
        missing=copy.deepcopy(ocr);missing["observations"]=[]
        self.assertIsNone(known_visual_target(tree,raw,label,missing))
        for invalid in (fixture_tree(label,"UNVERIFIED"),):
            self.assertIsNone(known_visual_target(invalid,raw,label,ocr))
        duplicate=copy.deepcopy(tree)
        duplicate[0]["children"].append(copy.deepcopy(duplicate[0]["children"][-1]))
        disabled=copy.deepcopy(tree);disabled[0]["children"][-1]["enabled"]=False
        for invalid in (duplicate,disabled):
            with self.assertRaises(ValueError):
                known_visual_target(invalid,raw,label,ocr)
        with self.assertRaises(ValueError):
            known_visual_target(tree,raw,label,fixture_ocr(label,fixture_png(True)))
        self.assertIsNone(known_visual_target(fixture_tree("Reduce Transparency","guessed"),raw,
                                              "Reduce Transparency",fixture_ocr("Reduce Transparency",raw)))

    def test_known_transparency_keeps_exact_ocr_row_geometry(self):
        label="Reduce Transparency";raw=fixture_png(False)
        tree=fixture_tree(label,"REDUCE_TRANSPARENCY")
        ocr=fixture_ocr(label,raw)
        self.assertFalse(known_visual_target(tree,raw,label,ocr)["state"])
        ocr["observations"][0]["box"]=[.1,.12,.27,.015]
        with self.assertRaises(ValueError):
            known_visual_target(tree,raw,label,ocr)

    def test_known_readable_value_cannot_bypass_exact_full_tree_id(self):
        label="Reduce Motion"
        good=fixture_tree(label,"REDUCE_MOTION","Off")
        self.assertEqual(valued_target(good,label)["id"],"REDUCE_MOTION")
        wrong=fixture_tree(label,"ANOTHER_ID","Off")
        with self.assertRaises(ValueError):
            valued_target(wrong,label)
        with self.assertRaises(ValueError):
            known_visual_target(wrong,fixture_png(False),label,fixture_ocr(label,fixture_png(False)))
        for hidden,enabled in ((True,True),(False,False),(True,False)):
            duplicate=copy.deepcopy(good)
            node=copy.deepcopy(duplicate[0]["children"][-1])
            node["enabled"]=enabled
            # Hidden ancestor, not merely a hidden direct child.
            duplicate[0]["children"].append({"type":"Group","hidden":hidden,"children":[node]})
            for resolver in (lambda:valued_target(duplicate,label),
                             lambda:known_visual_target(duplicate,fixture_png(False),label,fixture_ocr(label,fixture_png(False)))):
                with self.assertRaises(ValueError):
                    resolver()
        hidden=copy.deepcopy(good);hidden[0]["children"][-1]["hidden"]=True
        with self.assertRaises(ValueError):
            valued_target(hidden,label)
        conflict=copy.deepcopy(good);conflict[0]["children"][-1]["AXIdentifier"]="OTHER"
        with self.assertRaises(ValueError):
            valued_target(conflict,label)
        alias_duplicate=copy.deepcopy(good)
        alias_duplicate[0]["children"].append({"type":"Group","hidden":True,
                                              "AXUniqueId":"OTHER","AXIdentifier":"REDUCE_MOTION"})
        with self.assertRaises(ValueError):
            valued_target(alias_duplicate,label)

    def test_no_guess_or_ambiguous_ocr(self):
        label="Reduce Motion";raw=fixture_png(False)
        wrong_app=fixture_tree(label,"REDUCE_MOTION")
        wrong_app[0]["AXLabel"]="BananaGram"
        duplicate=fixture_tree(label,"REDUCE_MOTION")
        duplicate[0]["children"].append(copy.deepcopy(duplicate[0]["children"][-1]))
        for tree,receipt in (
                (wrong_app,fixture_ocr(label,raw)),
                (duplicate,fixture_ocr(label,raw)),
                (fixture_tree(label,"WRONG_ID"),fixture_ocr(label,raw)),
                (fixture_tree(label,"REDUCE_MOTION",heading="Another page"),fixture_ocr(label,raw)),
                (fixture_tree(label,"REDUCE_MOTION"),fixture_ocr(label,fixture_png(True))),
                (fixture_tree(label,"REDUCE_MOTION"),dict(sha256=hashlib.sha256(raw).hexdigest(),
                    observations=fixture_ocr(label,raw)["observations"]*2)),
                (fixture_tree(label,"REDUCE_MOTION"),dict(sha256=hashlib.sha256(raw).hexdigest(),
                    observations=[dict(text=label,box=[.8,.1,.19,.05])]))):
            with self.assertRaises(ValueError):
                visual_target(tree,raw,label,receipt)
        with self.assertRaises(ValueError):
            visual_target(fixture_tree(label,"REDUCE_MOTION"),fixture_png(False,True),label,
                          fixture_ocr(label,fixture_png(False,True)))
        with self.assertRaises(ValueError):
            switch_pixels(raw,390,667,(16,91.5,343,53))

    def test_original_known_id_capture_is_independently_bound(self):
        label="Reduce Motion"
        before,raw,_,_,receipt=fixture_receipt(label,"REDUCE_MOTION")
        record=receipt["before"]
        target={k:v for k,v in record.items() if k not in ("capture_prefix","screenshot_sha256")}
        status={"result":"matched","target":target}
        verify_original_capture(label,before,before,raw,record,status,before,raw,record["ocr"],record["ocr"]["observations"])
        changed=copy.deepcopy(before);changed[0]["children"][-1]["frame"]["y"]+=1
        for first,last,pixels,what,ocr,observations in (
                (changed,before,raw,status,record["ocr"],record["ocr"]["observations"]),
                (before,changed,raw,status,record["ocr"],record["ocr"]["observations"]),
                (before,before,fixture_png(True),status,record["ocr"],record["ocr"]["observations"]),
                (before,before,raw,{"result":"unsettled"},record["ocr"],record["ocr"]["observations"]),
                (before,before,raw,status,record["ocr"],[])):
            with self.assertRaises(ValueError):
                verify_original_capture(label,first,last,pixels,record,what,before,raw,ocr,observations)

    def test_physical_one_touch_measured_off_thumb_and_actual_receipt(self):
        for label,uid in KNOWN_IDS.items():
            _,raw,_,_,state=fixture_receipt(label,uid)
            record=state["before"]
            receipt,transcript=fixture_dispatch(label,record,raw,"test-device")
            self.assertEqual(receipt["point"],[297,118])
            verify_dispatch(label,record,raw,receipt,transcript,"test-device")
            for defect in ("point","step","device","delay","actual_point","duplicate","order","missing","failed"):
                bad=copy.deepcopy(receipt);log=transcript
                if defect=="point":bad["point"][0]+=15
                elif defect=="step":bad["step"]=bad["step"].replace("physical","simulator")
                elif defect=="device":bad["udid"]="another-device"
                elif defect=="delay":log=log.replace("0.25s","0.01s")
                elif defect=="actual_point":log=log.replace("Touch down at (297,118)","Touch down at (300,118)")
                elif defect=="duplicate":log=log.replace("Performing HID event...","Performing HID event...\nPerforming HID event...")
                elif defect=="order":log=log.replace("Delay 0.25s\nSending Touch up at (297,118)","Sending Touch up at (297,118)\nDelay 0.25s")
                elif defect=="missing":log=log.replace("HID event performed successfully.","")
                else:bad["returncode"]=1
                bad["transcript_sha256"]=hashlib.sha256(log.encode()).hexdigest()
                with self.subTest(label=label,defect=defect),self.assertRaises(ValueError):
                    verify_dispatch(label,record,raw,bad,log,"test-device")
            _,on_raw,_,_,on_state=fixture_receipt(label,uid,True)
            skip,empty=fixture_dispatch(label,on_state["before"],on_raw,"test-device")
            verify_dispatch(label,on_state["before"],on_raw,skip,empty,"test-device")
            with self.assertRaises(ValueError):
                verify_dispatch(label,on_state["before"],on_raw,skip,transcript,"test-device")

    def test_preinput_samples_must_be_consecutive_identical_state_and_target(self):
        label="Reduce Motion"
        args=fixture_receipt(label,"REDUCE_MOTION")
        for defect in ("missing","gap","state","target"):
            before,raw,after,after_raw,receipt=copy.deepcopy(args)
            if defect=="missing":
                del receipt["preceding"]
            elif defect=="gap":
                receipt["preceding"]["capture_prefix"]=receipt["preceding"]["capture_prefix"].replace("001","000")
            elif defect=="state":
                receipt["preceding"]["state"]=True
            else:
                receipt["preceding"]["frame"][0]+=0.5
            with self.assertRaises(ValueError):
                verify_toggle_evidence(label,before,raw,after,after_raw,receipt)

    def test_no_fake_final_state_target_or_repeated_taps(self):
        label="Reduce Transparency"
        original=fixture_receipt(label,"REDUCE_TRANSPARENCY")
        for defect in ("repeat","false-after","other-target","wrong-screenshot","fake-ocr"):
            before,raw,after,after_raw,receipt=copy.deepcopy(original)
            if defect=="repeat":receipt["taps"]=2
            elif defect=="false-after":receipt["after"]["state"]=False
            elif defect=="other-target":after[0]["children"][-1]["AXUniqueId"]="other"
            elif defect=="wrong-screenshot":after_raw=fixture_png(False)
            elif defect=="fake-ocr":receipt["after"]["ocr"]["observations"][0]["box"][0]=.8
            with self.subTest(defect=defect),self.assertRaises(ValueError):
                verify_toggle_evidence(label,before,raw,after,after_raw,receipt)
