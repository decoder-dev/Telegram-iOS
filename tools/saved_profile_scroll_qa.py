"""Real other-contact Saved Messages embedded-history scrolling on an offline simulator."""
import argparse
import json
import os
from pathlib import Path
import re
from statistics import median
import time

from simulator_interactions import (Simulator, descendants, frame, has_id, has_label,
                                    ux_next_viewport, signature_swipe, run_test)

SAVED_TAB="Избранное"
MEDIA_TAB=("Media","Медиа")
AVATAR="profile.avatar"
SCREEN="chat:user:1001:profile"
ROW_RE=re.compile(r"\bSaved scroll item (3[0-6]|[12][0-9]|[1-9])\b")


def tab_matches(n,label):
    labels=(label,) if isinstance(label,str) else label
    # Actual AXe exposes HorizontalTabs as RadioButtons with AXValue 0/1.
    return n.get("type")=="RadioButton" and n.get("AXLabel") in labels and str(n.get("AXValue")) in ("0","1")


def tab_selected(n):
    return n is not None and str(n.get("AXValue"))=="1"


def find_tab(tree,label):
    return next((n for n in descendants(tree) if tab_matches(n,label) and min(frame(n)[2:])>0),None)


def saved_row(n):
    identifier=n.get("AXUniqueId") or n.get("AXIdentifier") or ""
    # Actual forwarded rows put forwarding metadata in AXLabel and message
    # content in AXValue. Joining both is essential, not label-or-value.
    if not str(identifier).startswith("message.777001.0."):
        return None
    text=" ".join(str(n.get(k) or "") for k in ("AXLabel","AXValue","title"))
    match=ROW_RE.search(text)
    return (int(match.group(1)),identifier) if match else None


def is_saved_row(n):
    return saved_row(n) is not None


def inside(n,width,height):
    if n is None:return False
    x,y,w,h=frame(n)
    return w>0 and h>0 and 0<=x+w/2<=width and 0<=y+h/2<=height


def tab_visible(tree,label,width,height):
    n=find_tab(tree,label)
    if not n:return None
    x,y,w,h=frame(n)
    return n if 0<=x<x+w<=width+1 and 0<=y<y+h<=height+1 and h>=36 else None


def visible_rows(tree,width,height,tab_label=SAVED_TAB,require_selected=True):
    tab=tab_visible(tree,tab_label,width,height)
    if not tab or (require_selected and not tab_selected(tab)):return {}
    boundary=frame(tab)[1]+frame(tab)[3]
    out={}
    for n in descendants(tree):
        item=saved_row(n)
        if not item:continue
        ordinal,identifier=item
        x,y,w,h=frame(n)
        if min(w,h)>0 and 0<x+w/2<width and boundary+2<y+h/2<height-12:
            out[ordinal]=(identifier,(x,y,w,h))
    if len({value[0] for value in out.values()})!=len(out):
        raise AssertionError("Nonunique actual synthetic Saved history IDs")
    return out


def avatar_visible(tree,width,height):
    avatars=[n for n in descendants(tree) if has_id(AVATAR)(n) and inside(n,width,height) and min(frame(n)[2:])>=50]
    return max(avatars,key=lambda n:frame(n)[2]*frame(n)[3]) if avatars else None


def movement(before,after,width,height):
    a,b=visible_rows(before,width,height),visible_rows(after,width,height)
    ta,tb=tab_visible(before,SAVED_TAB,width,height),tab_visible(after,SAVED_TAB,width,height)
    if len(a)<2 or len(b)<2 or not ta or not tb or abs(frame(ta)[1]-frame(tb)[1])>5:
        return None
    if not (b.keys()-a.keys()) or not (a.keys()-b.keys()):
        return None
    change=median(b)-median(a)
    return change if abs(change)>=1 else None


def settled(sim):
    time.sleep(.7)
    return sim.screen()


def snap(sim,name):
    time.sleep(.4)
    sim.snapshot(name)
    path=sim.output/(name+".json")
    if not path.exists():raise AssertionError("Actual profile AX screenshot missing: "+name)
    return json.loads(path.read_text(encoding="utf-8"))


def drag(sim,tree,width,height,up,scale=1.0):
    tab=tab_visible(tree,SAVED_TAB,width,height)
    # Use actual embedded history content below the real tab strip when present;
    # use header region only if strip is not yet reachable on small/XL screens.
    top=frame(tab)[1]+frame(tab)[3]+14 if tab else max(105,height*.2)
    bottom=height-34
    span=bottom-top
    if span<100:
        top=max(100,height*.23);span=bottom-top
    middle=top+span*.50
    distance=min(span*.65,height*.30*scale)
    if distance<45:raise AssertionError("No usable native profile scroll region")
    y1,y2=middle+distance/2,middle-distance/2
    if not up:y1,y2=y2,y1
    signature_swipe(sim,width*.33,y1,y2)
    return settled(sim)


def pinned_drag(sim,tree,width,height,up,scale=1.0):
    tab=tab_visible(tree,SAVED_TAB,width,height)
    if not tab:raise AssertionError("Saved strip is not visible during history gesture")
    top=frame(tab)[1]+frame(tab)[3]+15;bottom=height-26
    if bottom-top<100:raise AssertionError("No actual embedded saved history area")
    center=(top+bottom)/2
    distance=min((bottom-top)*.66,height*.29*scale)
    y1,y2=center+distance/2,center-distance/2
    if not up:y1,y2=y2,y1
    signature_swipe(sim,width*.40,y1,y2)
    return settled(sim)


def show_tab(sim,label,width,height):
    tree=sim.screen()
    for attempt in range(12):
        n=tab_visible(tree,label,width,height)
        if n:return n,tree
        off=find_tab(tree,label)
        if off and 0<frame(off)[1]+frame(off)[3]/2<height and (frame(off)[0]<0 or frame(off)[0]+frame(off)[2]>width):
            y=frame(off)[1]+frame(off)[3]/2
            x1,x2=(width*.82,width*.18) if frame(off)[0]>width*.5 else (width*.18,width*.82)
            sim.input("swipe","--start-x",str(round(x1)),"--start-y",str(round(y)),
                      "--end-x",str(round(x2)),"--end-y",str(round(y)),"--duration","0.4")
            tree=settled(sim)
        else:
            tree=drag(sim,tree,width,height,True)
    raise AssertionError("Actual profile radio tab not reachable: "+str(label))


def tap_node(sim,n):
    x,y,w,h=frame(n);sim.tap_at(x+w/2,y+h/2)


def expand_header(sim,tree,width,height):
    for _ in range(13):
        avatar=avatar_visible(tree,width,height)
        tab=find_tab(tree,SAVED_TAB)
        # Large avatar + tab clearly below normal navigation bar; on XL the
        # tab may legitimately leave the viewport at the fully expanded stop.
        if avatar and (not tab or frame(tab)[1]>=height*.30):
            return tree
        tree=drag(sim,tree,width,height,False,1.3)
    raise AssertionError("Unable to expand actual profile header from Saved history with reverse drags")


def collapsed_vs(expanded,pinned,width,height):
    a=avatar_visible(expanded,width,height)
    b=avatar_visible(pinned,width,height)
    if not a:return False
    t1=find_tab(expanded,SAVED_TAB);t2=tab_visible(pinned,SAVED_TAB,width,height)
    if not t2:return False
    header_shift=(not b) or abs(frame(a)[1]-frame(b)[1])>=24 or min(frame(a)[2:])-min(frame(b)[2:])>=24
    tab_shift=(not t1) or frame(t1)[1]-frame(t2)[1]>=28
    return header_shift and tab_shift


def seed(sim):
    marker=sim.marker("ui-test-login.done")
    # Both real fixture flags: 36 actual forwarded saved messages, plus Maria's
    # ordinary shared photo giving a separate actual Media pane.
    sim.launch("--ui-test-fixture","--ui-test-profile-saved-scroll","--ui-test-signature-motion")
    sim.wait_for_marker(marker,"ok",180)


def profile_pop_reopen(sim,stem,width,height):
    """Functional continuity only. The actual movie is reviewed for canceled motion/hitches."""
    back=lambda n: has_label("Назад",prefix=True)(n) or has_label("Back",prefix=True)(n)
    title=has_id("chat.title")
    # Five genuine normal navigation round trips, without relaunch or fixture reset.
    for i in range(1,6):
        sim.tap("actual profile back control",back)
        sim.wait("original chat restored after normal pop",title)
        sim.wait("profile avatar gone after normal pop",has_id(AVATAR),absent=True,required=title)
        snap(sim,stem+f"-pop-{i}-chat")
        sim.tap("actual chat title reopens same contact",title)
        sim.wait("real contact profile after normal push",has_id(AVATAR))
        tree=snap(sim,stem+f"-pop-{i}-profile")
        if not avatar_visible(tree,width,height):
            raise AssertionError("Reopened profile avatar not actually visible")
    # Deliberate short slow edge swipe should retain the real profile. AX cannot
    # establish whether its animation began; recording review is required for
    # interactive cancellation and smoothness, not a synthetic timing metric.
    snap(sim,stem+"-edge-before")
    sim.input("swipe","--start-x","3","--start-y",str(round(height*.53)),
              "--end-x",str(round(width*.18)),"--end-y",str(round(height*.53)),
              "--duration","0.85")
    sim.wait("short edge gesture retains profile",has_id(AVATAR))
    tree=snap(sim,stem+"-edge-return")
    if not avatar_visible(tree,width,height):
        raise AssertionError("Profile did not retain visible header after short edge swipe")
    # The previously troublesome Saved tab must still scroll after all pops.
    tab,tree=show_tab(sim,SAVED_TAB,width,height)
    if not tab_selected(tab):
        tap_node(sim,tab);tree=settled(sim)
    sim.wait("actual Saved radio selected",lambda n: tab_matches(n,SAVED_TAB) and tab_selected(n))
    sim.wait("actual synthetic Saved message",is_saved_row)
    tree=settled(sim)
    for _ in range(11):
        nxt=drag(sim,tree,width,height,True)
        if movement(tree,nxt,width,height) is not None:
            break
        tree=nxt
    else:
        raise AssertionError("Saved history not actually scrollable after repeated opening/closing")
    baseline=snap(sim,stem+"-pop-saved-before")
    pinned_drag(sim,baseline,width,height,True)
    after=snap(sim,stem+"-pop-saved-after")
    if movement(baseline,after,width,height) is None:
        raise AssertionError("Saved history stopped scrolling after repeated profile pops")


def saved_profile_scroll(sim,layout,appearance):
    stem=appearance+"-saved-profile-scroll"
    started=sim.marker("ui-test-screen.started")
    traits_path=sim.marker("ui-test-traits.json")
    sim.launch("--ui-test-keep-data","--ui-test-theme","night" if appearance=="dark" else "day",
               "--ui-test-language","ru","--ui-test-profile-v2","--ui-test-screen",SCREEN)
    sim.wait_for_marker(started,SCREEN,70)
    traits=json.loads(traits_path.read_text(encoding="utf-8"))
    if traits.get("screen")!=SCREEN or traits.get("tablet") is not False or traits.get("largestText") is not (layout=="narrow") or traits.get("highContrast") is not (layout=="narrow"):
        raise AssertionError("Actual regular/narrow Russian profile traits missing")
    if layout=="narrow" and not 0<traits.get("width",0)<=390 or layout=="mobile" and traits.get("width",0)<=390:
        raise AssertionError("Actual requested phone geometry missing")
    (sim.output/(stem+"-traits.json")).write_text(json.dumps(traits),encoding="utf-8")
    _,_,width,height=ux_next_viewport(sim)
    sim.wait("actual other-contact profile",has_id(AVATAR))
    # Select the actual localized Saved tab without retapping if already active.
    tab,tree=show_tab(sim,SAVED_TAB,width,height)
    if not tab_selected(tab):
        tap_node(sim,tab);tree=settled(sim)
    sim.wait("actual Saved radio selected",lambda n: tab_matches(n,SAVED_TAB) and tab_selected(n))
    sim.wait("actual synthetic Saved message",is_saved_row)
    tree=settled(sim)
    if not visible_rows(tree,width,height):
        tree=drag(sim,tree,width,height,True)
    opened=snap(sim,stem+"-saved-opened")
    if not visible_rows(opened,width,height):
        raise AssertionError("Saved rows not actually in the embedded pane viewport")
    expand_header(sim,opened,width,height)
    expanded=snap(sim,stem+"-expanded")
    if not avatar_visible(expanded,width,height):
        raise AssertionError("Missing actual expanded contact header")

    # Collapse the parent and prove the linked child actually moves while the
    # real tab strip is pinned. Keep one successful in-history move as runway.
    prior=expanded
    pinned=None
    for _ in range(11):
        after=drag(sim,prior,width,height,True)
        if collapsed_vs(expanded,after,width,height) and movement(prior,after,width,height) is not None:
            pinned=after;break
        prior=after
    if pinned is None:
        raise AssertionError("No actual history motion after header collapsed/pinned")
    a=snap(sim,stem+"-pinned-before")
    if not collapsed_vs(expanded,a,width,height):
        raise AssertionError("Actual header collapse evidence missing")
    pinned_drag(sim,a,width,height,True)
    b=snap(sim,stem+"-history-up")
    delta=movement(a,b,width,height)
    if delta is None:
        raise AssertionError("Embedded Saved history did not scroll upward with pinned tabs")
    pinned_drag(sim,b,width,height,False,.75)
    c=snap(sim,stem+"-history-down")
    reverse=movement(b,c,width,height)
    if reverse is None or reverse*delta>=0:
        raise AssertionError("Embedded Saved history did not move in reverse direction")

    alt,tree=show_tab(sim,MEDIA_TAB,width,height)
    tap_node(sim,alt)
    sim.wait("actual Media radio selected",lambda n: tab_matches(n,MEDIA_TAB) and tab_selected(n))
    sim.wait("actual Saved radio deselected",lambda n: tab_matches(n,SAVED_TAB) and not tab_selected(n))
    # A retained offscreen pane may remain in the AX tree; require no actual
    # visible synthetic rows and both concrete radio selection states.
    switched=snap(sim,stem+"-media")
    if not tab_selected(tab_visible(switched,MEDIA_TAB,width,height)) or visible_rows(switched,width,height,MEDIA_TAB):
        raise AssertionError("Other actual profile pane not presented")
    tab,_=show_tab(sim,SAVED_TAB,width,height);tap_node(sim,tab)
    sim.wait("actual Saved radio selected again",lambda n: tab_matches(n,SAVED_TAB) and tab_selected(n))
    sim.wait("actual synthetic saved history returns",is_saved_row)
    returned=snap(sim,stem+"-saved-return")
    if len(visible_rows(returned,width,height))<2:
        raise AssertionError("Actual embedded Saved history not restored after tab switch")
    pinned_drag(sim,returned,width,height,True)
    moved=snap(sim,stem+"-return-scroll")
    if movement(returned,moved,width,height) is None:
        raise AssertionError("Saved pane stopped scrolling on tab return")
    expand_header(sim,moved,width,height)
    expanded_again=snap(sim,stem+"-expanded-return")
    if not collapsed_vs(expanded_again,moved,width,height):
        raise AssertionError("Reverse drag did not return the actual expanded header")
    if layout=="narrow":
        profile_pop_reopen(sim,stem,width,height)


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--udid",required=True);ap.add_argument("--bundle-id",required=True)
    ap.add_argument("--axe",type=Path,required=True);ap.add_argument("--output",type=Path,required=True)
    ap.add_argument("--layout",choices=("mobile","narrow"),required=True)
    args=ap.parse_args()
    if os.environ.get("BANANA_QA_CREATED_UDID")!=args.udid:
        ap.error("Only internally created disposable QA simulators may seed profile history")
    appearance="light" if args.layout=="mobile" else "dark"
    args.output.mkdir(parents=True,exist_ok=True)
    sim=Simulator(args.udid,args.bundle_id,args.axe,args.output)
    sim.ensure_ready(appearance);sim.reset_test_keychain(appearance)
    sim.simctl("ui","content_size","large" if args.layout=="mobile" else "accessibility-extra-extra-extra-large")
    sim.simctl("ui","increase_contrast","disabled" if args.layout=="mobile" else "enabled")
    seed(sim)
    def saved_profile_scroll_case(sim):saved_profile_scroll(sim,args.layout,appearance)
    saved_profile_scroll_case.__name__="saved_profile_scroll"
    try:
        result=run_test(sim,saved_profile_scroll_case,appearance)
        (args.output/"results.json").write_text(json.dumps([result],ensure_ascii=False)+"\n",encoding="utf-8")
        return 0 if result.get("passed") is True and result.get("failure") is None else 1
    finally:sim.stop()


if __name__=="__main__":raise SystemExit(main())
