"""Synthetic policy controls only. Actual native screenshots are still required."""
import hashlib
import copy
import struct
import unittest
import zlib
from system_settings_toggle import (visual_target,valued_target,switch_pixels,
                                    verify_toggle_evidence)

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
        first=visual_target(first_tree,before,label,fixture_ocr(label,before))
        last=visual_target(after_tree,after,label,fixture_ocr(label,after))
    else:
        first_tree=fixture_tree(label,uid,"On" if before_state else "Off")
        after_tree=fixture_tree(label,uid,"On")
        first=valued_target(first_tree,label)
        last=valued_target(after_tree,label)
    first["screenshot_sha256"]=hashlib.sha256(before).hexdigest()
    last["screenshot_sha256"]=hashlib.sha256(after).hexdigest()
    return first_tree,before,after_tree,after,dict(before=first,after=last,taps=int(not before_state))

class SystemSettingsToggleTests(unittest.TestCase):
    def test_known_motion_and_ocr_discovered_transparency(self):
        for label,uid in (("Reduce Motion","REDUCE_MOTION"),("Reduce Transparency","native-ios-id-discovered-by-ocr")):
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

    def test_no_fake_final_state_target_or_repeated_taps(self):
        label="Reduce Transparency"
        original=fixture_receipt(label,"real-discovered-row")
        for defect in ("repeat","false-after","other-target","wrong-screenshot","fake-ocr"):
            before,raw,after,after_raw,receipt=copy.deepcopy(original)
            if defect=="repeat":receipt["taps"]=2
            elif defect=="false-after":receipt["after"]["state"]=False
            elif defect=="other-target":after[0]["children"][-1]["AXUniqueId"]="other"
            elif defect=="wrong-screenshot":after_raw=fixture_png(False)
            elif defect=="fake-ocr":receipt["after"]["ocr"]["observations"][0]["box"][0]=.8
            with self.subTest(defect=defect),self.assertRaises(ValueError):
                verify_toggle_evidence(label,before,raw,after,after_raw,receipt)
