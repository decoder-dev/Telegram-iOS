"""Read-only, bounded native Settings root and first destination verification.

A fresh Simulator can report bootstatus Finished while Preferences is still
opening. Never treat that as an interactive viewport, dismiss a dialog, relaunch
the process, or replay an input. Retain the raw failing read and actual display.
"""
from contextlib import contextmanager
import hashlib
import json
import math
import os
from pathlib import Path
import struct
import subprocess
import tempfile
import time
import zlib


PAGES = {"root": ("Settings", "General", "Accessibility"),
         "accessibility": ("Accessibility", "Display & Text Size", "Motion")}
INTERACTIVE = {("Button", "AXButton"), ("Cell", "AXCell"), ("Row", "AXRow")}
MODALS = {"alert", "dialog", "sheet", "popover", "modal", "actionsheet", "systemdialog",
          "axalert", "axdialog", "axsheet", "axpopover", "axmodal", "axsystemdialog", "keyboard", "axkeyboard"}


def _nodes(tree, path=(), ancestors=()):
    """Keep the actual native hierarchy, not a flat list of similarly named nodes."""
    if isinstance(tree,list):
        for i,node in enumerate(tree):
            yield from _nodes(node,path+(i,),ancestors)
    elif isinstance(tree,dict) and tree.get("hidden") is not True:
        yield tree,path,ancestors
        yield from _nodes(tree.get("children",[]),path,ancestors+((tree,path),))


def _rect(node):
    values=(node.get("frame") or {})
    if not isinstance(values,dict):
        return None
    rect=tuple(values.get(key) for key in ("x","y","width","height"))
    if not all(type(value) in (int,float) and math.isfinite(value) for value in rect) or min(rect[2:])<=0:
        return None
    return rect


def _identifier(node):
    ids=[node.get(key) for key in ("AXIdentifier","AXUniqueId") if node.get(key) not in (None,"")]
    if any(not isinstance(value,str) for value in ids) or len(set(ids))>1:
        return None
    return ids[0] if ids else ""


def _inside(rect,container,tolerance=.75):
    x,y,w,h=rect
    a,b,c,d=container
    return a-tolerance<=x and b-tolerance<=y and x+w<=a+c+tolerance and y+h<=b+d+tolerance


def _overlap(a,b):
    return min(a[0]+a[2],b[0]+b[2])>max(a[0],b[0]) and min(a[1]+a[3],b[1]+b[3])>max(a[1],b[1])


def _interactive(node):
    kind=(node.get("type"),node.get("role"))
    if kind in INTERACTIVE:
        return True
    # The pinned AXe can represent UIKit rows as Groups. Only an actual
    # nonempty native identity AND explicit interactive semantics qualify.
    # Neither a guessed Settings id nor a generic/slider/text label is a row.
    traits=node.get("traits")
    return (kind==("Group","AXGroup") and bool(_identifier(node))
            and (node.get("role_description") in ("button","link")
                 or (isinstance(traits,list) and any(t in ("Button","Link","button","link") for t in traits))))


def _page(tree,page="root"):
    """Two exact distinct destination rows in one actual native Settings pane."""
    title,first_label,second_label=PAGES[page]
    nodes=list(_nodes(tree))
    apps=[(n,path) for n,path,_ in nodes if n.get("type")=="Application" or n.get("role")=="AXApplication"]
    if len(apps)!=1:
        return None
    app_node,app_path=apps[0]
    if ((app_node.get("type"),app_node.get("role"),app_node.get("AXLabel"))!=("Application","AXApplication","Settings")
            or app_node.get("enabled") is not True):
        return None
    app=_rect(app_node)
    if app is None or app[:2]!=(0,0):
        return None
    if any(any(str(n.get(key,"")).lower() in MODALS for key in ("type","role","role_description"))
           or any(n.get(key) is True for key in ("AXModal","isModal")) for n,_,_ in nodes):
        return None

    def descriptor(n,path):
        return (_identifier(n),n.get("type"),n.get("role"),path,_rect(n))

    def row(label):
        matches=[]
        for n,path,parents in nodes:
            rect=_rect(n)
            uid=_identifier(n)
            if (n.get("AXLabel")!=label or n.get("enabled") is not True or rect is None
                    or not _interactive(n) or uid is None or uid=="BackButton"
                    or not any(parent is app_node and p==app_path for parent,p in parents)
                    or any(parent.get("enabled") is False for parent,_ in parents)):
                continue
            # Require the nearest enabled native ScrollArea ancestor, not just
            # matching x coordinates under unrelated panes or a detail heading.
            scrolls=[(parent,p) for parent,p in parents
                     if (parent.get("type"),parent.get("role"))==("ScrollArea","AXScrollArea")]
            if not scrolls:
                continue
            scroll,scroll_path=scrolls[-1]
            srect=_rect(scroll)
            if (scroll.get("enabled") is not True or srect is None or _identifier(scroll) is None
                    or not _inside(rect,srect)):
                continue
            if any(parent.get("role_description")=="Nav bar" or parent.get("type")=="NavigationBar"
                   for parent,_ in parents):
                continue
            x,y,w,h=rect
            # Entire real target, within the list and the original safe
            # viewport. A clipped/partly obscured row is not a readiness gate.
            if min(w,h)>=44 and 0<=x<x+w<=app[2]+.5 and 116<=y<y+h<=app[3]-44:
                matches.append((descriptor(n,path),descriptor(scroll,scroll_path)))
        return matches[0] if len(matches)==1 else None

    first=row(first_label)
    second=row(second_label)
    if first is None or second is None or first[1]!=second[1]:
        return None
    fx,fy,fw,fh=first[0][-1]
    sx,sy,sw,sh=second[0][-1]
    if abs(fx-sx)>4 or abs(fw-sw)>4 or fy+fh>sy+.75:
        return None

    # Actual iOS Settings has a native heading (and Accessibility additionally
    # an explanatory card with the same text). Identify the top heading in the
    # SAME pane, never that repeated card or another split-view sidebar.
    headers=[]
    for n,path,parents in nodes:
        rect=_rect(n)
        if ((n.get("type"),n.get("role"),n.get("AXLabel"))!=("Heading","AXHeading",title)
                or n.get("enabled") is not True or rect is None or _identifier(n) is None
                or not any(parent is app_node for parent,_ in parents)
                or any(parent.get("enabled") is False for parent,_ in parents)
                or not _inside(rect,app) or rect[0]<fx-16 or rect[0]+rect[2]>fx+fw+16
                or rect[1]+rect[3]>fy-4):
            continue
        # The actual narrow Motion/Display pages have an AX "Nav bar" Group.
        # The Accessibility card title is farther down; if present prefer the
        # exact page nav heading. Otherwise use an unambiguous top heading.
        native_nav=any(parent.get("role_description")=="Nav bar" and _identifier(parent)==title
                       for parent,_ in parents)
        headers.append((native_nav,descriptor(n,path)))
    nav=[header for native,header in headers if native]
    if len(nav)==1:
        heading=nav[0]
    elif not nav and headers:
        ordered=sorted((header for _,header in headers),key=lambda h:h[-1][1])
        heading=ordered[0]
        if len(ordered)>1 and heading[-1][1]+heading[-1][3]>ordered[1][-1][1]-4:
            return None
    else:
        return None
    return (app,first[1],heading,first[0],second[0])


def _same_root(first,second):
    return (first is not None and second is not None
            and all(abs(a-b)<=.75 for a,b in zip(first[0],second[0]))
            and all(a[:-1]==b[:-1] and all(abs(x-y)<=.75 for x,y in zip(a[-1],b[-1]))
                    for a,b in zip(first[1:],second[1:])))


def _visual_page(root,page,image,receipt):
    """Actual Vision must see the exact title and both label glyphs in their native targets."""
    if receipt.get("sha256")!=image["sha256"] or not isinstance(receipt.get("observations"),list):
        return None
    w,h=root[0][2:]
    matched={}
    for label,target in zip(PAGES[page],root[2:]):
        rect=target[-1]
        hits=[]
        for n in receipt["observations"]:
            if not isinstance(n,dict) or n.get("text")!=label:
                continue
            b=n.get("box")
            if (not isinstance(b,list) or len(b)!=4 or not all(type(v) in (int,float) and math.isfinite(v) for v in b)
                    or min(b[2:])<=0 or min(b[:2])<0 or b[0]+b[2]>1.001 or b[1]+b[3]>1.001):
                return None
            glyph=(b[0]*w,b[1]*h,b[2]*w,b[3]*h)
            if min(glyph[2:])>=6 and _inside(glyph,rect,2. if label==PAGES[page][0] else .75):
                hits.append(glyph)
            elif _overlap(glyph,rect):
                return None
        # iPad may also show General or Accessibility as a separate detail
        # heading. Only a unique exact visual match INSIDE the proven target
        # qualifies; disjoint duplicate text is not a tap target.
        if len(hits)!=1:
            return None
        matched[label]=hits[0]
    return matched


def _screen_scale(path,app):
    """Actual PNG integrity and extent; the separate Vision gate proves visible text."""
    raw=path.read_bytes()
    if len(raw)>32*1024*1024 or raw[:8]!=b"\x89PNG\r\n\x1a\n":
        raise ValueError("Missing bounded native Settings root PNG")
    pos=8
    dimensions=None
    finished=False
    seen_idat=False
    while pos+12<=len(raw):
        size=struct.unpack_from(">I",raw,pos)[0]
        kind=raw[pos+4:pos+8]
        end=pos+8+size
        if end+4>len(raw) or zlib.crc32(raw[pos+4:end])!=struct.unpack_from(">I",raw,end)[0]:
            raise ValueError("Corrupt native Settings root PNG")
        if pos==8:
            if kind!=b"IHDR" or size!=13:
                raise ValueError("Missing native Settings root PNG header")
            dimensions=struct.unpack_from(">II",raw,pos+8)
        if kind==b"IDAT" and size>0:
            seen_idat=True
        if kind==b"IEND":
            finished=size==0 and end+4==len(raw)
            break
        pos=end+4
    if not finished or not seen_idat or dimensions is None:
        raise ValueError("Incomplete native Settings root PNG")
    w,h=dimensions
    scale=w/app[2]
    if not 1<=scale<=4 or abs(scale-round(scale))>.01 or abs(h-app[3]*scale)>1:
        raise ValueError("Settings root AX and screenshot scales disagree")
    return dict(width=w,height=h,scale=scale,sha256=hashlib.sha256(raw).hexdigest())


def _record_command(command,stem,deadline,maximum=12):
    """One command only: preserve unstripped stdout/stderr, including timeout partials."""
    def raw(value):
        if isinstance(value,str):
            return value.encode("utf-8","replace")
        return value or b""
    left=deadline-time.monotonic()
    result={"returncode":None,"timeout":False}
    out=err=b""
    if left<=0:
        result["error"]="readiness deadline exhausted before diagnostic"
    else:
        try:
            completed=subprocess.run(command,stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=min(maximum,left))
            out,err=raw(completed.stdout),raw(completed.stderr)
            result["returncode"]=completed.returncode
        except subprocess.TimeoutExpired as error:
            out,err=raw(error.stdout),raw(error.stderr)
            result["timeout"]=True
        except OSError as error:
            err=raw(str(error))
            result["error"]=type(error).__name__
    Path(str(stem)+".stdout").write_bytes(out)
    Path(str(stem)+".stderr").write_bytes(err)
    Path(str(stem)+".json").write_text(json.dumps(result),encoding="utf-8")
    return result,out,err


def _stopped(message):
    return any(token in message.lower() for token in (
        "current state: shutdown","is not booted","current state: shutting down","| shutdown |","| shutting down |",
        "mach port invalid, device disconnected","nsmacherrordomain, code=-308","(ipc/mig) server died"))


class _Readiness:
    def __init__(self,sim,output,work,deadline):
        self.sim=sim
        self.output=output
        self.work=work
        self.deadline=deadline
        self.ocr_binary=work/"settings-ocr"
        self.ocr_compiled=False

    def remaining(self,maximum):
        left=self.deadline-time.monotonic()
        if left<=0:
            raise AssertionError("Native Settings readiness deadline exhausted")
        return min(maximum,left)

    def _read(self,stem,page):
        status,out,err=_record_command([self.sim.axe,"describe-ui","--minimal-keys","--udid",self.sim.udid],stem,self.deadline)
        message=(err+b"\n"+out).decode("utf-8","replace")
        if _stopped(message) or status.get("error"):
            return None,"terminal AX read failure"
        if status["timeout"]:
            return None,"AX read timeout"
        if status["returncode"]!=0:
            return None,("startup AX translation unavailable" if "No translation object returned for simulator." in message
                         else "terminal unexpected AX read failure")
        try:
            tree=json.loads(out)
            candidate=_page(tree,page)
        except (ValueError,UnicodeError,TypeError,RecursionError):
            return None,"terminal invalid AX JSON"
        return candidate,"page observed" if candidate is not None else "page unavailable"

    def _screenshot(self,stem,root=None):
        path=Path(str(stem)+".png")
        status,out,err=_record_command(["xcrun","simctl","io",self.sim.udid,"screenshot",str(path)],stem,self.deadline)
        message=(err+b"\n"+out).decode("utf-8","replace")
        if _stopped(message) or status.get("error"):
            return None,"terminal screenshot read failure"
        if status["returncode"]!=0 or status["timeout"] or not path.is_file():
            return None,"screenshot unavailable"
        if root is None:
            return None,"page unavailable"
        try:
            return _screen_scale(path,root[0]),"ok"
        except (OSError,ValueError,struct.error):
            return None,"native screenshot extent/integrity mismatch"

    def _compile_vision(self):
        # Compile once before either positive pair, not between its AX and
        # screenshot observations. Use a fresh binary of the pinned routine.
        source=Path(__file__).with_name("signature_settings_ocr.swift")
        status,_,_=_record_command(["xcrun","swiftc",str(source),"-o",str(self.ocr_binary)],
                                    self.output/"vision-compile",self.deadline,maximum=25)
        if status["returncode"]!=0 or status["timeout"] or not self.ocr_binary.is_file():
            return False
        self.ocr_compiled=True
        return True

    def _observe_text(self,screen,stem,root,page,image):
        status,out,_=_record_command([str(self.ocr_binary),str(screen)],stem,self.deadline,maximum=10)
        if status["timeout"]:
            return None,"native Vision read timeout"
        if status["returncode"]!=0 or status.get("error"):
            return None,"terminal native Vision read failure"
        try:
            observations=json.loads(out)
            if not isinstance(observations,list):
                raise ValueError("Invalid Vision observations")
            receipt={"sha256":hashlib.sha256(screen.read_bytes()).hexdigest(),"observations":observations}
            Path(str(stem)+".receipt.json").write_text(json.dumps(receipt),encoding="utf-8")
            matched=_visual_page(root,page,image,receipt)
        except (OSError,ValueError,UnicodeError):
            return None,"terminal invalid native Vision receipt"
        return matched,"exact visual matches" if matched is not None else "native page labels unavailable or mismatched"

    def wait(self,page):
        if page not in PAGES:
            raise ValueError("Unsupported Settings readiness page")
        previous=None
        # Both page gates share one monotonic deadline and the original
        # per-page read count. No indefinite retry or input in this helper.
        for attempt in range(1,21):
            if time.monotonic()>=self.deadline:
                break
            prefix=self.output/f"{page}-attempt-{attempt:03d}"
            before,reason=self._read(Path(str(prefix)+".ax-before"),page)
            screen=Path(str(prefix)+".screen")
            image,screen_reason=self._screenshot(screen,before)
            status={"attempt":attempt,"page":page,"before":before,"reason":reason,"screen":image,"screenReason":screen_reason}
            terminal=reason.startswith("terminal") or screen_reason.startswith("terminal")
            positive=False
            if before is not None and image is not None and not terminal:
                if not self.ocr_compiled:
                    terminal=not self._compile_vision()
                    status["ocrReason"]="terminal native Vision compile failure" if terminal else "fresh observations required after Vision compile"
                else:
                    matches,ocr_reason=self._observe_text(Path(str(screen)+".png"),Path(str(prefix)+".vision"),before,page,image)
                    status.update(ocrMatches=matches,ocrReason=ocr_reason)
                    terminal=ocr_reason.startswith("terminal")
                    if not terminal and self.deadline-time.monotonic()>.55:
                        time.sleep(.55)
                        after,after_reason=self._read(Path(str(prefix)+".ax-after"),page)
                        status.update(after=after,afterReason=after_reason)
                        terminal=after_reason.startswith("terminal")
                        positive=(matches is not None and _same_root(before,after)
                                  and time.monotonic()<self.deadline)
                        if not positive:
                            # Preserve the changed/unavailable trailing read's
                            # actual display before another fresh observation.
                            _,after_screen_reason=self._screenshot(Path(str(prefix)+".after-failure"))
                            status["afterFailureScreenReason"]=after_screen_reason
                            terminal=terminal or after_screen_reason.startswith("terminal")
            if positive:
                if (previous is not None and _same_root(previous[0],after)
                        and all(all(abs(a-b)<=2. for a,b in zip(matches[label],previous[2][label]))
                                for label in PAGES[page])):
                    status.update(result="settled",previousPositive=previous[1])
                    Path(str(prefix)+".status.json").write_text(json.dumps(status),encoding="utf-8")
                    # Independent fresh PNG+Vision+AX pairs, not one old image
                    # twice, and never an input if either pair is ambiguous.
                    return after[-1][-1]
                previous=(after,prefix.name,matches)
                status["result"]="first-positive"
            else:
                previous=None
                status["result"]="terminal" if terminal else "unsettled"
            Path(str(prefix)+".status.json").write_text(json.dumps(status),encoding="utf-8")
            if terminal:
                raise AssertionError("Native Settings observation failed; raw diagnostics retained")
            left=self.deadline-time.monotonic()
            if left>0:
                time.sleep(min(.55 if positive else 2.,left))
        raise AssertionError("Actual native Settings "+page+" page did not become twice visible and settled; no further input; raw diagnostics retained")


@contextmanager
def settings_readiness(sim,launch_response,timeout=60):
    """One deadline for the root, exact single navigation, and destination proof."""
    if os.environ.get("BANANA_QA_CREATED_UDID")!=sim.udid:
        raise AssertionError("Settings readiness requires the exact disposable QA device")
    limit=os.environ.get("BANANA_QA_DEADLINE_EPOCH")
    if limit:
        timeout=min(timeout,max(0,int(limit)-time.time()))
    deadline=time.monotonic()+max(0,min(60,timeout))
    output=Path(sim.output)/"native-settings-root-readiness"
    try:
        output.mkdir(parents=True,exist_ok=False)
    except FileExistsError as error:
        raise AssertionError("Prior native Settings readiness evidence exists; no repeated navigation") from error
    (output/"launch-response.txt").write_text(str(launch_response or ""),encoding="utf-8")
    (output/"device.json").write_text(json.dumps({"udid":sim.udid}),encoding="utf-8")
    with tempfile.TemporaryDirectory(prefix="banana-settings-readiness-") as td:
        yield _Readiness(sim,output,Path(td),deadline)
