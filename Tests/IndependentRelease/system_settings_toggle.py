"""Actual Apple Settings toggle evidence from native AX and screenshot pixels.

A non-valued AX Group is admissible through a proven exact native identifier
(Reduce Motion and Reduce Transparency) or, for an unknown identifier, when on-Mac OCR finds the exact
visible label in one enabled native row. Its real AX id is retained, never
synthesized from text. State is bound to the native row's actual switch pixels.
"""
import hashlib
import math
import re
import struct
from statistics import median
from profile_photo_contrast import SRGBPNG

PAGES = {"Reduce Motion": "Motion", "Reduce Transparency": "Display & Text Size"}
KNOWN_IDS = {"Reduce Motion": "REDUCE_MOTION", "Reduce Transparency": "REDUCE_TRANSPARENCY"}


def nodes(tree):
    if isinstance(tree,list):
        for item in tree:
            yield from nodes(item)
    elif isinstance(tree,dict) and tree.get("hidden") is not True:
        yield tree
        yield from nodes(tree.get("children",[]))


def raw_nodes(tree):
    """Identity inventory includes hidden descendants and disabled controls."""
    if isinstance(tree,list):
        for item in tree:
            yield from raw_nodes(item)
    elif isinstance(tree,dict):
        yield tree
        yield from raw_nodes(tree.get("children",[]))


def known_row(tree,label):
    wanted=KNOWN_IDS[label]
    matches=[n for n in raw_nodes(tree) if wanted in (n.get("AXUniqueId"),n.get("AXIdentifier"))]
    if len(matches)>1:
        raise ValueError("Duplicate proven Settings native identifier")
    if not matches:
        if any(n.get("AXLabel")==label and ax_value(n) is not None for n in raw_nodes(tree)):
            raise ValueError("Readable Settings label does not match its proven native identifier")
        return None
    item=matches[0]
    if any(n is not item and n.get("AXLabel")==label and ax_value(n) is not None for n in raw_nodes(tree)):
        raise ValueError("Readable Settings label does not match its proven native identifier")
    if (not any(n is item for n in nodes(tree)) or item.get("enabled") is not True
            or identifier(item)!=wanted
            or any(item.get(key) not in (None,"",wanted) for key in ("AXUniqueId","AXIdentifier"))):
        raise ValueError("Unusable proven Settings native row")
    return item


def box(node):
    f=node.get("frame")
    if not isinstance(f,dict):
        return None
    a=tuple(f.get(k) for k in ("x","y","width","height"))
    if not all(type(v) in (int,float) and math.isfinite(v) for v in a) or min(a[2:])<=0:
        return None
    return a


def identifier(node):
    return node.get("AXUniqueId") or node.get("AXIdentifier")


def context(tree,label):
    if label not in PAGES:
        raise ValueError("Unsupported system setting")
    items=list(nodes(tree))
    apps=[n for n in items if n.get("type")=="Application"]
    headers=[n for n in items if n.get("type")=="Heading" and n.get("AXLabel")==PAGES[label] and box(n)]
    if len(apps)!=1 or apps[0].get("AXLabel")!="Settings" or len(headers)!=1 or box(apps[0]) is None:
        raise ValueError("Not the exact native Settings page for "+label)
    ax,ay,w,h=box(apps[0])
    if ax!=0 or ay!=0:
        raise ValueError("Unexpected Settings viewport origin")
    hx,hy,hw,hh=box(headers[0])
    nav=[box(n) for n in items if n.get("type")=="Group" and identifier(n)==PAGES[label] and box(n)]
    # Settings' bar is device-specific (SE's real bar ends at y=74).
    top=max(hy+hh+8,max((r[1]+r[3] for r in nav),default=0))
    return items,w,h,top


def in_viewport(rect,w,h,top):
    if rect is None:
        return False
    x,y,rw,rh=rect
    return min(rw,rh)>=44 and x>=0 and y>=top and x+rw<=w+.5 and y+rh<=h-4


def ax_value(node):
    value=str(node.get("AXValue")).lower()
    if value in ("1","on","true"):
        return True
    if value in ("0","off","false"):
        return False
    return None


def valued_target(tree,label):
    items,w,h,top=context(tree,label)
    if label in KNOWN_IDS:
        # A readable label must never bypass the proven exact native id,
        # even when an invalid duplicate is hidden or disabled.
        proven=known_row(tree,label)
        readable=[n for n in raw_nodes(tree) if n.get("AXLabel")==label and ax_value(n) is not None]
        if any(n is not proven for n in readable):
            raise ValueError("Readable Settings label does not match its proven native identifier")
        if proven is None or not readable:
            return None
        if proven.get("type") not in ("Group","Switch","Button","CheckBox"):
            raise ValueError("Unusable proven Settings native row")
        matches=[proven]
    else:
        matches=[n for n in items if n.get("AXLabel")==label and ax_value(n) is not None and n.get("enabled") is True]
    if len(matches)>1:
        raise ValueError("Ambiguous valued Settings toggle")
    if len(matches)==1 and in_viewport(box(matches[0]),w,h,top):
        n=matches[0]
        return dict(mode="AX",id=identifier(n),frame=list(box(n)),state=ax_value(n),
                    viewport=[w,h],label=label,page=PAGES[label])
    return None


def group_candidates(tree,label):
    items,w,h,top=context(tree,label)
    found=[n for n in items if n.get("type")=="Group" and isinstance(identifier(n),str)
           and identifier(n) and n.get("enabled") is True and box(n)
           and 100<=box(n)[2] and box(n)[3]<=120
           and (label not in KNOWN_IDS or identifier(n)==KNOWN_IDS[label])]
    return [(identifier(n),box(n)) for n in found],w,h


def png_scale(raw,w,h):
    if len(raw)<29 or raw[:8]!=b"\x89PNG\r\n\x1a\n":
        raise ValueError("Missing native Settings screenshot")
    pw,ph=struct.unpack(">II",raw[16:24])
    scale=pw/w
    if not 1<=scale<=4 or abs(scale-round(scale))>.01 or abs(ph-h*scale)>1:
        raise ValueError("Settings AX and screenshot scales disagree")
    return scale


def switch_pixels(raw,w,h,rect):
    x,y,rw,rh=rect
    scale=png_scale(raw,w,h)
    cy=y+rh/2
    right=x+rw
    image=SRGBPNG(raw,math.ceil((cy+22)*scale)+1)
    def patch(px,py):
        # Six-by-six points strictly inside the observed switch track.
        return image.region(tuple(round(v*scale) for v in (px-3,py-3,px+3,py+3)))
    left,right_values=patch(right-62,cy),patch(right-26,cy)
    def white(rgb):
        return min(rgb)>=225 and max(rgb)-min(rgb)<=24
    def green(rgb):
        r,g,b=rgb
        return g>=115 and g-r>=55 and g-b>=40
    def gray(rgb):
        return 32<=min(rgb)<=225 and max(rgb)-min(rgb)<=24 and max(rgb)<=230
    def ratio(values,predicate):
        return sum(predicate(v) for v in values)/len(values)
    def strong(values,predicate):
        return ratio(values,predicate)>=.85
    if strong(left,green) and strong(right_values,white):
        state=True
        track_x=right-62
    elif strong(left,white) and strong(right_values,gray):
        state=False
        track_x=right-26
    else:
        raise ValueError("Native Settings switch track/thumb state ambiguous")
    # The colored track must be bounded within the middle of the row,
    # not a broad tinted background or an adjacent control.
    track=patch(track_x,cy)
    track_rgb=[median(v[i] for v in track) for i in range(3)]
    for outside in (patch(track_x,cy-18),patch(track_x,cy+18)):
        color=[median(v[i] for v in outside) for i in range(3)]
        if sum(abs(a-b) for a,b in zip(track_rgb,color))<45:
            raise ValueError("Native Settings switch track does not end inside the row")
    return state


def known_visual_target(tree,raw,label,ocr):
    """Use only an exact id already observed in genuine native evidence."""
    if label not in KNOWN_IDS:
        raise ValueError("No proven native identifier for this system setting")
    items,w,h,top=context(tree,label)
    n=known_row(tree,label)
    if n is None:
        return None
    rect=box(n)
    if n.get("type")!="Group" or n.get("enabled") is not True or rect is None or rect[2]<100 or rect[3]>120:
        raise ValueError("Unusable proven Settings native row")
    if not in_viewport(rect,w,h,top):
        return None
    # Exact visible wording corroborates the screenshot but the already
    # proven native id, NOT OCR geometry, identifies the physical row.
    found=ocr_label_box(raw,label,ocr)
    if found is None:
        return None
    if label=="Reduce Transparency":
        # Unlike Motion, its actual stable native OCR already proved exact
        # geometric containment. Keep that original stronger relation.
        a,b,c,d=found
        lx,ly,lw,lh=a*w,b*h,c*w,d*h
        x,y,rw,rh=rect
        if not (x<=lx+.5 and y<=ly+.5 and lx+lw<=x+rw-85 and ly+lh<=y+rh+.5):
            raise ValueError("Exact Settings label did not map to one enabled AX row")
    state=switch_pixels(raw,w,h,rect)
    if ax_value(n) is not None and ax_value(n) is not state:
        raise ValueError("Known native Settings value conflicts with actual switch pixels")
    return dict(mode="identified-visual",id=KNOWN_IDS[label],frame=list(rect),
                state=state,viewport=[w,h],label=label,page=PAGES[label],ocr=ocr)


def ocr_label_box(raw,label,ocr):
    if not isinstance(ocr,dict) or ocr.get("sha256")!=hashlib.sha256(raw).hexdigest():
        raise ValueError("OCR receipt is not bound to the same native screenshot")
    observations=ocr.get("observations")
    if not isinstance(observations,list):
        raise ValueError("Missing native Settings text observations")
    labels=[o for o in observations if isinstance(o,dict) and o.get("text")==label]
    if not labels:
        return None
    if len(labels)!=1:
        raise ValueError("Native target text is ambiguous")
    found=labels[0].get("box")
    if not isinstance(found,list) or len(found)!=4 or not all(type(v) in (float,int) and math.isfinite(v) for v in found):
        raise ValueError("Invalid native OCR text frame")
    a,b,c,d=found
    if min(c,d)<=0 or min(a,b)<0 or a+c>1.001 or b+d>1.001:
        raise ValueError("Invalid normalized native OCR rect")
    return a,b,c,d


def visual_target(tree,raw,label,ocr):
    candidates,w,h=group_candidates(tree,label)
    found=ocr_label_box(raw,label,ocr)
    if found is None:
        return None
    a,b,c,d=found
    lx,ly,lw,lh=a*w,b*h,c*w,d*h
    # Exact visible label must be within one enabled Group, in its text
    # half, never over or to the right of the actual switch track.
    matches=[(uid,r) for uid,r in candidates
             if r[0]<=lx+.5 and r[1]<=ly+.5 and lx+lw<=r[0]+r[2]-85
             and ly+lh<=r[1]+r[3]+.5]
    if len(matches)!=1:
        raise ValueError("Exact Settings label did not map to one enabled AX row")
    uid,rect=matches[0]
    _,_,_,top=context(tree,label)
    if not in_viewport(rect,w,h,top):
        return None
    state=switch_pixels(raw,w,h,rect)
    return dict(mode="visual",id=uid,frame=list(rect),state=state,
                viewport=[w,h],label=label,page=PAGES[label],ocr=ocr)


def same_target(a,b):
    return all(a.get(k)==b.get(k) for k in ("mode","id","frame","viewport","label","page"))


def capture_name(record,label):
    prefix="native-settings-"+label.lower().replace(" ","-")+"-capture-"
    value=record.get("capture_prefix") if isinstance(record,dict) else None
    if (not isinstance(value,str) or re.fullmatch(re.escape(prefix)+r"[0-9]{3}",value) is None
            or int(value[-3:])<1):
        raise ValueError("Invalid native Settings capture identity")
    return value


def reconstruct_record(label,tree,raw,record):
    capture=capture_name(record,label)
    digest=hashlib.sha256(raw).hexdigest()
    if record.get("screenshot_sha256")!=digest:
        raise ValueError("Native toggle receipt screenshot mismatch")
    _,w,h,_=context(tree,label)
    png_scale(raw,w,h)
    SRGBPNG(raw,1)
    if record.get("mode")=="AX":
        actual=valued_target(tree,label)
    elif record.get("mode")=="identified-visual":
        if valued_target(tree,label) is not None:
            raise ValueError("Visual branch cannot replace readable native AX state")
        actual=known_visual_target(tree,raw,label,record.get("ocr"))
    elif record.get("mode")=="visual":
        if valued_target(tree,label) is not None or label in KNOWN_IDS:
            raise ValueError("Unknown-id visual branch cannot replace readable or proven native identity")
        actual=visual_target(tree,raw,label,record.get("ocr"))
    else:
        raise ValueError("Unknown native system toggle evidence kind")
    if actual is None or {**actual,"screenshot_sha256":digest,"capture_prefix":capture}!=record:
        raise ValueError("Native system toggle state/geometry mismatch")
    return actual


def verify_original_capture(label,tree_before,tree_after,raw,record,status,final_tree,final_png,ocr=None,ocr_raw=None):
    # The successful exported checkpoint must be copied from the exact
    # retained native screenshot and the second of its two AX observations.
    if tree_after!=final_tree or raw!=final_png:
        raise ValueError("Native Settings checkpoint differs from its original capture")
    first=reconstruct_record(label,tree_before,raw,record)
    last=reconstruct_record(label,tree_after,raw,record)
    if not same_target(first,last) or first["state"]!=last["state"] or status!={"result":"matched","target":last}:
        raise ValueError("Original native Settings observation was not matched/settled")
    if record.get("mode")!="AX":
        if ocr!=record.get("ocr") or ocr_raw!=ocr["observations"]:
            raise ValueError("Native Settings original OCR observations mismatch")


def verify_toggle_evidence(label,before_tree,before_png,after_tree,after_png,receipt):
    if not isinstance(receipt,dict) or set(receipt)!={"preceding","before","after","taps"} or type(receipt["taps"]) is not int:
        raise ValueError("Missing Native Settings state/tap receipt")
    before=reconstruct_record(label,before_tree,before_png,receipt["before"])
    after=reconstruct_record(label,after_tree,after_png,receipt["after"])
    prior=receipt["preceding"]
    preceding_id=capture_name(prior,label)
    before_id=capture_name(receipt["before"],label)
    if (not same_target(prior,before) or prior.get("state") is not before["state"]
            or int(preceding_id[-3:])+1!=int(before_id[-3:])):
        raise ValueError("Missing consecutive native Settings pre-input settled observations")
    if (not same_target(before,after) or after["state"] is not True or receipt["taps"]!=int(not before["state"])
            or before_id>=capture_name(receipt["after"],label)):
        raise ValueError("Native system toggle not enabled by one conditional physical tap")

def off_touch_point(label,record,raw):
    if record.get("label")!=label or record.get("id")!=KNOWN_IDS.get(label) or record.get("state") is not False:
        raise ValueError("Physical touch requires the exact native OFF control")
    x,y,w,h=record["frame"]
    width,height=record["viewport"]
    if w>=100:
        # switch_pixels already classifies the exact observed white OFF
        # thumb patch (right-62). Touch its interior, not the track boundary.
        if switch_pixels(raw,width,height,(x,y,w,h)) is not False:
            raise ValueError("Physical touch lacks actual OFF thumb evidence")
        point=(round(x+w-62),round(y+h/2))
    else:
        if record.get("mode")!="AX":
            raise ValueError("Small physical switch lacks exact readable AX identity")
        point=(round(x+w/2),round(y+h/2))
    return list(point)


def physical_step(point):
    return f"tap -x {point[0]} -y {point[1]} --tap-style physical"


def physical_transcript(text,udid,point):
    lines=text.splitlines()
    start=[i for i,line in enumerate(lines) if "Performing HID event..." in line]
    # Pinned AXe v2.2.0 flattens the direct physical composite, with details
    # enabled for this one synthetic Settings touch. Require actual down/up
    # coordinates, rather than trusting the requested coordinate alone.
    down=[i for i,line in enumerate(lines) if "Sending Touch down at (" in line]
    up=[i for i,line in enumerate(lines) if "Sending Touch up at (" in line]
    delays=[i for i,line in enumerate(lines) if "Delay 0.25s" in line]
    receipt=[i for i,line in enumerate(lines) if "HID event performed successfully." in line]
    completion=[i for i,line in enumerate(lines) if line.strip()=="✓ Batch completed successfully (1 steps)"]
    target=[line for line in lines if "Target (FBSimulator) obtained: " in line]
    coordinate=f"({point[0]},{point[1]})"
    if (len(start)!=1 or len(down)!=1 or len(up)!=1 or len(delays)!=1 or len(receipt)!=1 or len(completion)!=1
            or not start[0]<down[0]<delays[0]<up[0]<receipt[0]<completion[0]
            or not lines[down[0]].rstrip().endswith("Sending Touch down at "+coordinate)
            or not lines[up[0]].rstrip().endswith("Sending Touch up at "+coordinate)
            or lines[start[0]].count("Performing HID event...")!=1
            or lines[receipt[0]].count("HID event performed successfully.")!=1
            or len(target)!=1 or not target[0].rstrip().endswith("Target (FBSimulator) obtained: "+udid)):
        raise ValueError("Missing exact single native physical HID start/receipt/summary")


def verify_dispatch(label,record,raw,dispatch,transcript,udid):
    if not isinstance(dispatch,dict) or dispatch.get("capture_prefix")!=capture_name(record,label) or dispatch.get("screenshot_sha256")!=hashlib.sha256(raw).hexdigest() or dispatch.get("udid")!=udid:
        raise ValueError("Native physical dispatch not bound to the actual pre-input capture/device")
    if record["state"] is True:
        if set(dispatch)!={"mode","capture_prefix","screenshot_sha256","udid"} or dispatch["mode"]!="already-on" or transcript:
            raise ValueError("Unexpected physical input on already-enabled setting")
        return
    point=off_touch_point(label,record,raw)
    if (set(dispatch)!={"mode","capture_prefix","screenshot_sha256","udid","point","step","returncode","transcript_sha256"}
            or dispatch["mode"]!="physical" or dispatch["point"]!=point or dispatch["step"]!=physical_step(point)
            or type(dispatch["returncode"]) is not int or dispatch["returncode"]!=0
            or dispatch["transcript_sha256"]!=hashlib.sha256(transcript.encode()).hexdigest()):
        raise ValueError("Native physical dispatch target/receipt mismatch")
    physical_transcript(transcript,udid,point)
