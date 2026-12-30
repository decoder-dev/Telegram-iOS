"""Synthetic sRGB pixel tests exercise the measurement policy, never native results."""
from functools import lru_cache
import json
from pathlib import Path
import struct
import tempfile
import unittest
import zipfile
import zlib

from profile_photo_contrast import PNG_SIG, measure, inspect_profile_contrast

VIEW=(402,874);BACK=(16,64,44,44);EDIT=(331,64,55,44)


def chunk(kind,data):
    return struct.pack(">I",len(data))+kind+data+struct.pack(">I",zlib.crc32(kind+data)&0xffffffff)


@lru_cache(maxsize=8)
def screenshot(bg=(75,75,75),ink=(255,255,255),glyph=True,profile=True):
    # Deliberately simple test geometry, not a real app screenshot.
    w,h=804,1748
    rows=[]
    for y in range(h):
        row=bytearray((40,50,60)*w)
        for x0,y0,cw,ch in (BACK,EDIT):
            if y0*2<=y<(y0+ch)*2:
                row[x0*6:(x0+cw)*6]=bytes(bg)*int(cw*2)
                if glyph and (y0+13)*2<=y<(y0+31)*2:
                    # Small synthetic solid glyph plus antialias edges.
                    x1=int((x0+cw*.36)*2);x2=int((x0+cw*.59)*2)
                    row[(x1-1)*3:x1*3]=bytes(tuple((a+b)//2 for a,b in zip(bg,ink)))
                    row[x1*3:x2*3]=bytes(ink)*(x2-x1)
        rows.append(b"\x00"+row)
    raw=PNG_SIG+chunk(b"IHDR",struct.pack(">IIBBBBB",w,h,8,2,0,0,0))
    if profile:raw+=chunk(b"sRGB",b"\x00")
    return raw+chunk(b"IDAT",zlib.compress(b"".join(rows)))+chunk(b"IEND",b"")


def ax():
    def n(label,frame,type,id=None):
        return dict(AXLabel=label,type=type,AXIdentifier=id,frame=dict(zip(("x","y","width","height"),frame)))
    return json.dumps([n("BananaGram",(0,0,*VIEW),"Application"),n("Back",BACK,"Button"),n("Edit",EDIT,"Button"),
                       n("Profile track",(10,350,200,44),"Button","PeerInfo.ProfileMusic.Expanded")]).encode()


class PhotoContrastTests(unittest.TestCase):
    def test_dark_backing_passes_and_middle_gray_text_fails(self):
        good=measure(screenshot(),VIEW,BACK,EDIT)
        self.assertTrue(good["edit"]["passed"])
        bad=measure(screenshot(bg=(130,130,130)),VIEW,BACK,EDIT)
        self.assertTrue(bad["back"]["passed"])
        self.assertFalse(bad["edit"]["passed"])
        self.assertGreater(bad["edit"]["ratio"],3)
        self.assertLess(bad["edit"]["ratio"],4.5)

    def test_black_ink_light_backing_and_missing_glyph_fail_closed(self):
        good=measure(screenshot(bg=(220,220,220),ink=(0,0,0)),VIEW,BACK,EDIT)
        self.assertTrue(good["edit"]["passed"])
        self.assertEqual(good["edit"]["solidInkRGB"],[0,0,0])
        with self.assertRaises(ValueError):measure(screenshot(glyph=False),VIEW,BACK,EDIT)
        with self.assertRaises(ValueError):measure(screenshot(profile=False),VIEW,BACK,EDIT)
        with self.assertRaises(ValueError):measure(screenshot(),(390,844),BACK,EDIT)

    def test_six_exact_paths_required_and_actual_pixel_failure_propagates(self):
        with tempfile.TemporaryDirectory() as td:
            paths={k:Path(td)/(k+".zip") for k in ("static","light","dark")}
            def route(requested,controller,expanded):
                return json.dumps(dict(screen="chat:user:1001:profile",requested=requested,controller=controller,viewAttached=True,expandedRequested=expanded))
            def build(bad=False,missing=False,wrong_route=False):
                for key,path in paths.items():
                    with zipfile.ZipFile(path,"w") as z:
                        z.writestr("commit.txt","synthetic")
                        if key=="static":
                            for appearance in ("light","dark"):
                                stem=appearance+"-chat-user-1001-profile"
                                z.writestr("screens/"+stem+".png",screenshot(bg=(130,130,130)) if bad and appearance=="light" else screenshot())
                                z.writestr("traits/"+stem+".json",json.dumps(dict(width=VIEW[0],height=VIEW[1],screen="chat:user:1001:profile")))
                                z.writestr("traits/"+stem+"-route.json",route("legacy","ProfileScreen" if wrong_route and appearance=="light" else "PeerInfoScreenImpl",False))
                        else:
                            stem="interactions/"+key+"-profile-music-expanded-target"
                            z.writestr(stem+".png",screenshot());z.writestr(stem+".json",ax())
                            z.writestr(stem+"-route.json",route("v2","ProfileScreen",True))
                            if not (missing and key=="light"):
                                stem="interactions/"+key+"-profile-music-expanded-xl-contrast"
                                z.writestr(stem+".png",screenshot());z.writestr(stem+".json",ax())
                                z.writestr(stem+"-route.json",route("v2","ProfileScreen",True))
                                z.writestr(stem+"-traits.json",json.dumps(dict(width=VIEW[0],height=VIEW[1],screen="chat:user:1001:profile",largestText=True,highContrast=True)))
            build()
            issues,results=inspect_profile_contrast(paths)
            self.assertEqual(len(results),6);self.assertFalse(issues)
            build(bad=True)
            issues,_=inspect_profile_contrast(paths)
            self.assertTrue(any("light-legacy-expanded edit" in i for i in issues))
            build(missing=True)
            issues,_=inspect_profile_contrast(paths)
            self.assertTrue(issues)
            build(wrong_route=True)
            issues,_=inspect_profile_contrast(paths)
            self.assertTrue(any("route provenance mismatch" in issue for issue in issues))
