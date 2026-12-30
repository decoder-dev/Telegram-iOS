"""Independent actual native round-gallery UI/AV export on a disposable simulator.

No real message enqueue. The production picker smoke cancels before conversion;
the guarded synthetic fixture calls the real encoder and captures local output.
"""
import argparse
import hashlib
import json
import os
import re
from pathlib import Path
import shutil
import time

from simulator_interactions import (Simulator, descendants, frame, has_id, has_label,
                                    ux_next_viewport, signature_swipe, run_test)

PREFIX="banana.roundVideo."
FIXTURE={"accountId":777001,"screen":"round-video-gallery","source":"round-gallery-source.mp4","noNetworkEnqueue":True}
SOURCE_SHA="4ea36ac8b4239b0542453cc23dad422dd0178cfe5c259a1c263b7a17fcfe5399"
APP_BUNDLE=json.loads((Path(__file__).resolve().parents[1]/"build-system/sideload-configuration.json").read_text())["bundle_id"]
LAYOUTS={"mobile":("cream","en"),"narrow":("graphite","ru"),"tablet":("cream","en")}


def write_json(path,value):
    path.write_text(json.dumps(value,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")


def grant_fixture_photos(sim):
    # The common harness used to grant before reset_test_keychain; the actual
    # iOS 26.5 prompt remained. Grant only this installed app on this freshly
    # created synthetic simulator, after reset and never on a user's device.
    if os.environ.get("BANANA_QA_CREATED_UDID") != sim.udid or sim.bundle_id!=APP_BUNDLE:
        raise AssertionError("Photo access requires the exact disposable QA simulator")
    sim.simctl("privacy","grant","photos",sim.bundle_id)
    write_json(sim.output/"photo-permission-grant.json", {
        "udid":sim.udid,"bundleId":sim.bundle_id,"service":"photos",
        "operation":"grant","afterKeychainReset":True,"sourceSha256":SOURCE_SHA
    })


def photo_permission_sheet(node):
    return (node.get("role")=="AXSheet" and
            node.get("AXLabel")=='“BananaGram” would like full access to your Photo Library.')


def photo_permission_button(tree,bundle_id):
    nodes=list(descendants(tree))
    # Match the genuine system sheet and the exact installed app card before
    # accepting any permission. The only imported item is the generated video.
    cards=[n for n in nodes if (n.get("AXUniqueId") or "").startswith("card:"+bundle_id+":sceneID:")]
    sheets=[n for n in nodes if photo_permission_sheet(n)]
    if len(cards)!=1 or len(sheets)!=1:
        return None
    buttons=[n for n in descendants(sheets[0]) if n.get("role")=="AXButton" and
             n.get("AXLabel")=="Allow Full Access" and n.get("enabled") is True and
             min(frame(n)[2:])>=44]
    return buttons[0] if len(buttons)==1 else None


def wait_after_photo_permission(sim,description,predicate,stage):
    # Some runtimes may still ask despite the scoped simctl grant. Accept only
    # the exact observed system sheet for this app, once; record the native AX
    # and screenshot. The next real app UI assertion must still succeed.
    observed=sim.wait(description,lambda n: predicate(n) or photo_permission_sheet(n))
    if not photo_permission_sheet(observed):
        return observed
    if os.environ.get("BANANA_QA_CREATED_UDID")!=sim.udid or sim.bundle_id!=APP_BUNDLE:
        raise AssertionError("Unexpected device/app; no permission tapped")
    button=photo_permission_button(sim.screen(),sim.bundle_id)
    if button is None:
        raise AssertionError("Unexpected Photo Library permission sheet or app; no permission tapped")
    sim.snapshot(stage+"-photo-permission")
    tap_node(sim,button)
    return sim.wait(description,predicate)


def trim_tenths(value,language):
    separator="," if language=="ru" else "."
    parsed=re.fullmatch(r"(\d+):([0-5]\d)([.,])(\d)",str(value))
    if not parsed or parsed.group(3)!=separator:
        return None
    return (int(parsed.group(1))*60+int(parsed.group(2)))*10+int(parsed.group(4))


def wait_json(path,timeout=90):
    deadline=time.monotonic()+timeout
    while not path.is_file():
        if time.monotonic()>=deadline:
            raise AssertionError("Native marker absent: "+path.name)
        time.sleep(.5)
    return json.loads(path.read_text(encoding="utf-8"))


def fully_visible(sim,suffix,scroll=False):
    """Find real view within viewport/scroll region, not hidden AX coordinates."""
    predicate=has_id(PREFIX+suffix)
    for attempt in range(10):
        _,_,sw,sh=ux_next_viewport(sim)
        nodes=list(descendants(sim.screen()))
        candidates=[n for n in nodes if predicate(n) and min(frame(n)[2:])>0]
        if scroll:
            cancel=sim.wait("actual pinned Cancel",has_id(PREFIX+"cancel"))
            send=sim.wait("actual pinned Send",has_id(PREFIX+"send"))
            top=frame(cancel)[1]+frame(cancel)[3]+4
            bottom=frame(send)[1]-4
        else:
            top,bottom=0,sh
        for n in candidates:
            x,y,w,h=frame(n)
            if 0<=x<x+w<=sw+1 and top<=y<y+h<=bottom+1 and min(w,h)>=44:
                return n
        if not scroll:
            time.sleep(.4)
            continue
        if bottom-top<70:
            raise AssertionError("Native round preview has no reachable scroll area")
        y1,y2=(bottom-10,top+10)
        if candidates and frame(candidates[0])[1]<top:
            y1,y2=y2,y1
        elif not candidates and attempt>=5:
            y1,y2=y2,y1
        # Swipe near the content's leading edge away from slider thumbs;
        # only the real scroll view is affected.
        signature_swipe(sim,min(14,sw*.10),y1,y2)
        time.sleep(.45)
    raise AssertionError("Round preview control not fully visible: "+suffix)


def tap_node(sim,node):
    x,y,w,h=frame(node)
    sim.tap_at(x+w/2,y+h/2)


def check_fixture(sim,layout,language,theme,source,stage):
    marker=sim.marker("ui-test-screen.started")
    traits_path=sim.marker("ui-test-traits.json")
    fixture_path=sim.marker("round-gallery-fixture.json")
    sim.launch("--ui-test-keep-data","--ui-test-theme",theme,"--ui-test-language",language,
               "--ui-test-screen","round-video-gallery")
    sim.wait_for_marker(marker,"round-video-gallery",70)
    evidence=wait_json(fixture_path,10)
    if evidence!=FIXTURE or evidence.get("noNetworkEnqueue") is not True:
        raise AssertionError("Invalid guarded synthetic round fixture; no send action permitted")
    traits=wait_json(traits_path,10)
    if traits.get("screen")!="round-video-gallery" or traits.get("tablet") is not (layout=="tablet") or traits.get("largestText") is not (layout!="mobile") or traits.get("highContrast") is not (layout!="mobile"):
        raise AssertionError("Actual device XL/contrast traits missing")
    if (layout=="narrow" and not 0<traits.get("width",0)<=390) or (layout=="mobile" and traits.get("width",0)<=390):
        raise AssertionError("Actual native device class mismatch")
    write_json(sim.output/(stage+"-fixture.json"),evidence)
    write_json(sim.output/(stage+"-traits.json"),traits)
    wait_after_photo_permission(sim,"actual pinned Cancel",has_id(PREFIX+"cancel"),stage)
    # Wait for actual AVAsset duration via slider's real accessibility value.
    fully_visible(sim,"end",scroll=True)
    sim.wait("native local video is 4 seconds",lambda n: has_id(PREFIX+"end")(n) and trim_tenths(n.get("AXValue"),language)==40)
    sim.snapshot(stage+"-initial-end")
    player=fully_visible(sim,"player",scroll=True)
    _,_,w,h=frame(player)
    if abs(w-h)>1 or w>280.5:
        raise AssertionError("Actual circular player is not square/bounded")
    expected="Предпросмотр кружка" if language=="ru" else "Circular video preview"
    if player.get("AXLabel")!=expected:
        raise AssertionError("Round preview accessibility label not localized")
    sim.snapshot(stage+"-preview")


def slider_drag(sim,suffix,from_right,fraction,limits,language,stage):
    slider=fully_visible(sim,suffix,scroll=True)
    x,y,w,h=frame(slider)
    if min(w,h)<44:
        raise AssertionError("Native trim target smaller than 44pt")
    sim.input("swipe","--start-x",str(round(x+w-14 if from_right else x+14)),"--start-y",str(round(y+h/2)),
              "--end-x",str(round(x+w*fraction)),"--end-y",str(round(y+h/2)),"--duration","0.5")
    def value_in_range(n):
        v=trim_tenths(n.get("AXValue"),language)
        return has_id(PREFIX+suffix)(n) and v is not None and limits[0]<=v<=limits[1]
    observed=sim.wait("actual precise "+suffix+" trim value",value_in_range)
    sim.snapshot(stage+"-"+suffix)
    return trim_tenths(observed.get("AXValue"),language)


def trim(sim,stage,language):
    # Physically move both sliders, retain actual locale-specific tenths.
    # Thumb geometry differs by device; the observed precise values, not a guessed
    # fixed time, define the independent expected duration.
    start=slider_drag(sim,"start",False,.40,(10,19),language,stage)
    end=slider_drag(sim,"end",True,.80,(30,39),language,stage)
    if trim_tenths(fully_visible(sim,"start",scroll=True).get("AXValue"),language)!=start:
        raise AssertionError("Actual start trim was not retained after end edit")
    if trim_tenths(fully_visible(sim,"end",scroll=True).get("AXValue"),language)!=end:
        raise AssertionError("Actual end trim was not retained")
    fully_visible(sim,"player",scroll=True)
    sim.snapshot(stage+"-trimmed-preview")
    return (end-start)/10


def conversion(sim,layout,language,theme,source):
    docs=source.parent
    result=docs/"round-gallery-result.json"; cancel=docs/"round-gallery-cancelled"; encoded=docs/"round-gallery-encoded.mp4"
    stem=theme+"-round-gallery-conversion"
    check_fixture(sim,layout,language,theme,source,stem+"-cancel")
    trim(sim,stem+"-cancel",language)
    tap_node(sim,fully_visible(sim,"cancel"))
    sim.wait_for_marker(cancel,"cancelled",15)
    sim.wait("cancel dismissed actual circular player",has_id(PREFIX+"player"),absent=True)
    # Allow any wrongly started async conversion to show its result.
    time.sleep(.7)
    if result.exists() or encoded.exists():
        raise AssertionError("Cancel unexpectedly produced a round output")
    shutil.copyfile(cancel,sim.output/"round-gallery-cancelled")
    write_json(sim.output/"cancel-observation.json",{"encodedAbsent":not encoded.exists(),"resultAbsent":not result.exists()})
    sim.snapshot(stem+"-cancel-dismissed")

    check_fixture(sim,layout,language,theme,source,stem+"-export")
    if cancel.exists() or result.exists() or encoded.exists():
        raise AssertionError("Stale native output after new fixture launch")
    expected_duration=trim(sim,stem+"-export",language)
    play=fully_visible(sim,"play",scroll=True)
    tap_node(sim,play)
    pause="Пауза" if language=="ru" else "Pause"
    playing=sim.wait("production preview plays selected part",lambda n: has_id(PREFIX+"play")(n) and n.get("AXLabel")==pause,timeout=8)
    write_json(sim.output/(stem+"-play-observation.json"),playing)
    # The selected range is short; observation proves real play action but don't
    # assume it is still playing several seconds later. The movie captures it.
    sim.snapshot(stem+"-export-playing")
    send=fully_visible(sim,"send")
    # This only operates after fresh actual fixture marker and safety proof.
    # The app fixture callback builds the real round media, never enqueues.
    tap_node(sim,send)
    out=wait_json(result,90)
    if out.get("round") is not True or out.get("audio") is not True or out.get("enqueued") is not False or out.get("privateMetadata") is not False:
        raise AssertionError("Native round export metadata incorrect or unsafe: "+str(out))
    if out.get("width")!=out.get("height") or not 16<=out.get("width",0)<=480 or not .3<out.get("duration",0)<3.2 or abs(out["duration"]-expected_duration)>.25:
        raise AssertionError("Native round crop/trim metadata wrong")
    if not encoded.is_file() or encoded.stat().st_size!=out.get("size") or cancel.exists():
        raise AssertionError("Native export file absent, inconsistent size or cancelled")
    shutil.copyfile(result,sim.output/result.name)
    shutil.copyfile(encoded,sim.output/encoded.name)
    shutil.copyfile(source,sim.output/source.name)
    write_json(sim.output/"raw-media-sha256.json",{"source":hashlib.sha256(source.read_bytes()).hexdigest(),
                                                    "encoded":hashlib.sha256(encoded.read_bytes()).hexdigest()})
    sim.wait("fixture preview dismissed after local export",has_id(PREFIX+"player"),absent=True)


def synthetic_video_cell(node):
    # MediaGrid's real accessibilityItem provides kind and exact duration
    # (followed by the date) independently of the selection hit area.
    return (node.get("AXLabel")=="Video" and
            str(node.get("AXValue") or "").split(", ",1)[0]=="0:04" and
            min(frame(node)[2:])>=44)


def visible_gallery_nodes(sim,predicate):
    _,_,sw,sh=ux_next_viewport(sim)
    return [n for n in descendants(sim.screen()) if predicate(n)
            and (lambda x,y,w,h: 0<=x<x+w<=sw+1 and 0<=y<y+h<=sh+1)(*frame(n))]


def actual_gallery_cancel(sim,theme):
    """Original attachment/gallery action smoke, no production Send tapped."""
    stem=theme+"-round-gallery-menu-cancel"
    sim.launch_screen("chat:user:1001",theme)
    sim.tap("real chat attachment",has_id("chat.attachment"))
    # A new simulator has six stock photos as well as the one imported video.
    # Never select a generic Photos item. Modern MediaGrid announces video kind
    # and four-second length; legacy exposes checkmarks but not media type,
    # so enter the actual native Videos smart album before selecting.
    check=has_id("attachments.select-item")
    wait_after_photo_permission(sim,"actual gallery selectable asset",
                                lambda n: synthetic_video_cell(n) or check(n),stem)
    videos=visible_gallery_nodes(sim,synthetic_video_cell)
    if len(videos)==1:
        sim.snapshot(stem+"-asset")
        write_json(sim.output/(stem+"-asset-selection.json"),{"route":"modern-video-cell"})
        x,y,w,h=frame(videos[0])
        # Production MediaPickerMediaGridHost.tapped uses a 44pt top-right
        # selectable corner; the cell center would open the regular viewer.
        sim.tap_at(x+w-min(44,w)/2,y+min(44,h)/2)
    elif len(videos)==0 and visible_gallery_nodes(sim,check):
        title=lambda n: n.get("AXLabel")=="Recents" and n.get("role") in ("AXButton","AXHeading")
        tap_node(sim,sim.wait("native Recents album picker",title))
        sim.wait("native Videos smart album",has_label("Videos"))
        sim.snapshot(stem+"-video-album")
        sim.tap("open Videos smart album",has_label("Videos"))
        # Wait for the true album title and its settled selection controls.
        sim.wait("native selected Videos album title",lambda n: n.get("AXLabel")=="Videos" and n.get("role") in ("AXButton","AXHeading"))
        time.sleep(.7)
        candidates=visible_gallery_nodes(sim,check)
        if len(candidates)!=1:
            raise AssertionError("Expected exactly one selectable video in native Videos album")
        sim.snapshot(stem+"-asset")
        write_json(sim.output/(stem+"-asset-selection.json"),{"route":"legacy-videos-album"})
        tap_node(sim,candidates[0])
    else:
        raise AssertionError("Expected exactly one actual 4-second synthetic video; refusing ambiguous selection")
    sim.wait("one selected gallery asset",lambda n: has_id("attachments.selected")(n) and has_label("1 Selected")(n))
    sim.snapshot(stem+"-selected")
    sim.tap("actual More menu",has_label("More"))
    menu=lambda n: (n.get("AXLabel") or "").casefold()=="send as video message"
    sim.wait("actual gallery action Send as Video Message",menu)
    sim.snapshot(stem+"-menu")
    sim.tap("open actual production round preview",menu)
    fully_visible(sim,"end",scroll=True)
    sim.wait("real 4 second synthetic gallery asset",lambda n: has_id(PREFIX+"end")(n) and trim_tenths(n.get("AXValue"),"en")==40)
    sim.snapshot(stem+"-initial-end")
    fully_visible(sim,"player",scroll=True)
    sim.snapshot(stem+"-preview")
    # Never press Send on this original gallery route.
    tap_node(sim,fully_visible(sim,"cancel"))
    sim.wait("original gallery preview dismissed",has_id(PREFIX+"player"),absent=True)
    sim.wait("original selected asset remains after cancel",lambda n: has_id("attachments.selected")(n) and has_label("1 Selected")(n))
    sim.snapshot(stem+"-returned")


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--udid",required=True);ap.add_argument("--bundle-id",required=True)
    ap.add_argument("--axe",type=Path,required=True);ap.add_argument("--output",type=Path,required=True)
    ap.add_argument("--layout",choices=tuple(LAYOUTS),required=True)
    args=ap.parse_args()
    if os.environ.get("BANANA_QA_CREATED_UDID")!=args.udid or args.bundle_id!=APP_BUNDLE:
        ap.error("Only the internally created disposable simulator may run this fixture")
    theme,language=LAYOUTS[args.layout]
    args.output.mkdir(parents=True,exist_ok=True)
    sim=Simulator(args.udid,args.bundle_id,args.axe,args.output)
    sim.ensure_ready(theme)
    sim.reset_test_keychain(theme)
    sim.simctl("ui","content_size","large" if args.layout=="mobile" else "accessibility-extra-extra-extra-large")
    sim.simctl("ui","increase_contrast","disabled" if args.layout=="mobile" else "enabled")
    original=Path(__file__).resolve().parents[1]/"Tests/Camera/round-gallery-source.mp4"
    if hashlib.sha256(original.read_bytes()).hexdigest()!=SOURCE_SHA:
        raise AssertionError("Not the exact approved generated synthetic video source")
    grant_fixture_photos(sim)
    sim.seed()
    source=sim.marker("round-gallery-source.mp4")
    shutil.copyfile(original,source)
    results=[]
    def record(row):
        results.append(row)
        write_json(args.output/"results.json",results)
    def round_gallery_conversion(sim):conversion(sim,args.layout,language,theme,source)
    def round_gallery_menu_cancel(sim):actual_gallery_cancel(sim,theme)
    try:
        if args.layout=="mobile":
            record(run_test(sim,round_gallery_menu_cancel,theme))
        record(run_test(sim,round_gallery_conversion,theme))
    finally:
        sim.stop()
    return 0 if len(results)==(2 if args.layout=="mobile" else 1) and all(r.get("passed") is True and r.get("failure") is None for r in results) else 1


if __name__=="__main__":
    raise SystemExit(main())
