#!/usr/bin/env python3
"""Verify a local Codemagic QA bundle, without extracting it or trusting its headline."""
import argparse
import json
import math
import re
import struct
import zipfile
from collections import Counter
from pathlib import Path

# Independent of the potentially changed test registry in the candidate.
BASE = """
keyboard_sticker_switch sticker_panel_reply tabs_and_archive chat_list_overscroll search
archived_peer_search saved_chats_and_links extras_navigation favorite_settings
settings_and_saved_messages without_vpn_settings chat_profile_and_back profile_music_and_avatar
profile_music_playback chat_list_edit message_actions forward_to_user reply_and_cancel file_sheet
composer automatic_ai_composer direct_sticker_playback change_phone_payment_required composer_paste
long_message_menu_with_keyboard gallery_selection attachment_picker customization chat_folders
mini_app_navigation local_channel_news news_feed news_hidden_without_premium tab_bar_scroll
archive_gestures offline_dictation_prompt individual_chat_lock
""".split()
PALETTES = "light dayModern dark nightAccent neutral neutralNight cream graphite snow halloween".split()
SCREENS = ("chats", "settings", "extras:appearance", "extras:chatList",
           "chat:user:1001:profile", "chat:user:1002:reply", "chats-folders")


def names_for(suite):
    if suite == "round":
        return {"light-round-video-playback", "dark-round-video-playback"}
    cases = BASE + (["cold_peer_drafts", "unread_folder_search_navigation", "bookmark_facets_and_jump"] if suite in ("release", "ux-next") else [])
    if suite == "ux-next":
        cases += ["simple_settings_roundtrip", "reply_later_preserves_draft", "banana_search_explicit_filter",
                  "quick_reply_draft_only", "focus_queue_filters"]
    return {a+"-"+n.replace("_", "-") for a in ("light", "dark") for n in cases} | {"light-phone-entry"}


def png(header):
    return (len(header) >= 33 and header[:16] == b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR"
            and all(struct.unpack(">II", header[16:24])))


def check(read, expected_commit, suite):
    issues = []
    def data(path, limit=2**20, *, prefix=False):
        try:
            b = read(path, limit+1)
            if len(b) > limit and not prefix: raise ValueError("oversized metadata")
            return b[:limit]
        except (KeyError, FileNotFoundError, ValueError, OSError) as e:
            issues.append(f"{path}: {e}"); return b""
    def report(path):
        try: return json.loads(data(path))
        except (ValueError, UnicodeError): issues.append(f"invalid JSON: {path}"); return None
    def shot(path):
        if not png(data(path, 33, prefix=True)): issues.append("invalid/missing PNG header: "+path)
    metadata = data("status.txt").decode("utf-8", "replace").splitlines()
    if Counter(metadata) != Counter(["stage=complete", "status=0"]):
        issues.append("simulator workflow not complete/successful: "+repr(metadata))
    commit = data("commit.txt").decode("ascii", "replace").strip()
    if commit != expected_commit: issues.append("commit mismatch: "+repr(commit))
    expected = names_for(suite)
    records = report("interactions/results.json")
    seen = set()
    if not isinstance(records, list): issues.append("results is not an array"); records = []
    for row in records:
        if not isinstance(row, dict) or not isinstance(row.get("scenario"), str):
            issues.append("malformed case record"); continue
        name = row["scenario"]
        if not re.fullmatch(r"[a-z0-9-]+", name):
            issues.append("invalid case name: "+repr(name)); continue
        if name in seen: issues.append("duplicate case: "+name)
        seen.add(name)
        secs = row.get("seconds")
        if (row.get("passed") is not True or row.get("failure") is not None
            or type(secs) not in (float, int) or not math.isfinite(secs) or secs <= 0):
            issues.append("failed/incomplete case: "+name)
        shot("interactions/"+name+".png")
        header = data("interactions/"+name+".mp4", 32, prefix=True)
        if len(header) < 12 or header[4:8] != b"ftyp": issues.append("invalid/missing recording header: "+name)
    for name in sorted(expected - seen): issues.append("missing case: "+name)
    if suite == "round": return issues
    for palette in PALETTES + ["customLight", "customDark"]:
        screens = SCREENS if not palette.startswith("custom") else ("extras:chatList", "chat:user:1001:profile",
                                                                   "chat:user:1002:reply", "customization")
        theme_indices = set()
        for screen in screens:
            stem = palette+"-"+screen.replace(":", "-")
            shot("screens/"+stem+".png")
            traits = report("traits/"+stem+".json")
            if not isinstance(traits, dict): issues.append("missing traits: "+stem); continue
            idx = traits.get("renderedThemeIndex")
            if (traits.get("screen") != screen or type(idx) is not int or
                not all(type(traits.get(k)) in (int, float) and traits[k] > 0 for k in ("width", "height"))):
                issues.append("wrong screen, theme or geometry: "+stem)
            else: theme_indices.add(idx)
        if len(theme_indices) != 1: issues.append("inconsistent rendered theme across screens: "+palette)
    if suite in ("release", "ux-next"):
        for appearance in ("light", "dark"):
            for name in ("profile-music-compact-target","profile-music-expanded-target","unread-menu-safe"):
                stem="interactions/"+appearance+"-"+name
                shot(stem+".png")
                tree=report(stem+".json")
                if not isinstance(tree,(dict,list)) or not tree:
                    issues.append("missing/empty AX evidence: "+stem)
            for name in ("cold-draft-1001", "cold-draft-1002", "individual-chat-cold-lock", "unread-contacts", "bookmark-facets-intersection", "bookmark-jump-target"):
                shot("interactions/"+appearance+"-"+name+".png")
    if suite == "ux-next":
        stem="interactions/dark-profile-music-expanded-xl-contrast"
        shot(stem+".png")
        tree=report(stem+".json")
        traits=report(stem+"-traits.json")
        def nodes(value):
            if isinstance(value,list):
                for child in value: yield from nodes(child)
            elif isinstance(value,dict) and value.get("hidden") is not True:
                yield value
                yield from nodes(value.get("children",[]))
        if not isinstance(tree,(dict,list)) or not tree:
            issues.append("missing expanded XL profile AX evidence: "+stem)
        else:
            found=[n for n in nodes(tree) if "PeerInfo.ProfileMusic.Expanded" in (n.get("AXUniqueId"),n.get("AXIdentifier"))
                   and n.get("AXLabel")=="Simulator Profile Track QA Artist"]
            if not any(all(type(n.get("frame",{}).get(k)) in (int,float) and n["frame"][k]>=44 for k in ("width","height")) for n in found):
                issues.append("expanded XL profile lacks 44pt actual music AX target")
        if (not isinstance(traits,dict) or traits.get("largestText") is not True or traits.get("highContrast") is not True
                or traits.get("screen")!="chat:user:1001:profile"):
            issues.append("expanded XL profile rendered without verified required traits")
        for appearance in ("light", "dark"):
            def switch_value(name,title):
                stem="interactions/"+appearance+"-"+name
                shot(stem+".png")
                tree=report(stem+".json")
                matches=[n for n in nodes(tree) if (n.get("AXLabel") or "").startswith(title)] if isinstance(tree,(dict,list)) else []
                if len(matches)!=1:
                    issues.append("missing/ambiguous actual switch AX evidence: "+stem)
                    return None
                n=matches[0]
                f=n.get("frame",{})
                if not all(type(f.get(k)) in (int,float) and f[k]>=44 for k in ("width","height")):
                    issues.append("switch AX target below 44pt: "+stem)
                value=str(n.get("AXValue")).lower()
                if value in ("on","1","true"): return True
                if value in ("off","0","false"): return False
                issues.append("missing semantic switch state: "+stem)
                return None
            if switch_value("simple-settings-hub","Simple Settings") is not True:
                issues.append("Simple Settings ON evidence was not confirmed: "+appearance)
            if switch_value("simple-settings-switch-off","Simple Settings") is not False:
                issues.append("Simple Settings OFF evidence was not confirmed: "+appearance)
            before=switch_value("reply-later-setting-before","Message Bookmarks with Tags")
            enabled=switch_value("reply-later-setting-enabled","Message Bookmarks with Tags")
            restored=switch_value("reply-later-setting-restored","Message Bookmarks with Tags")
            if before is None or enabled is not True or restored is None or before!=restored:
                issues.append("Bookmark toggle enable/restore evidence mismatch: "+appearance)
            for name in ("simple-settings-hub", "simple-settings-restored", "reply-later-bookmark", "reply-later-done", "reply-later-reminder-scheduled", "reply-later-reminder-date", "reply-later-reminder-canceled",
                         "banana-search-literal", "banana-search-filtered", "quick-reply-draft", "quick-reply-distinct", "quick-reply-full-preview", "quick-reply-delete-preview", "quick-reply-removed",
                         "focus-tip", "focus-tip-dismissed", "focus-unread", "focus-refreshed", "focus-drafts"):
                shot("interactions/"+appearance+"-"+name+".png")
    return issues


def inspect(bundle, expected_commit, suite):
    if not re.fullmatch(r"[a-f0-9]{40}", expected_commit):
        raise ValueError("--commit must be the full expected 40-digit commit")
    if bundle.is_dir():
        def read(name, n):
            with (bundle / name).open("rb") as f: return f.read(n)
        return check(read, expected_commit, suite)
    with zipfile.ZipFile(bundle) as z:
        names = z.namelist()
        if len(names) != len(set(names)): raise ValueError("duplicate ZIP member names")
        paths = [n for n in names if n == "interactions/results.json" or n.endswith("/interactions/results.json")]
        if len(paths) != 1: raise ValueError("expected one interactions/results.json")
        root = paths[0][:-len("interactions/results.json")]
        def read(name, n):
            with z.open(root+name) as f: return f.read(n)
        return check(read, expected_commit, suite)


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("bundle", type=Path)
    cli.add_argument("--commit", required=True)
    cli.add_argument("--suite", choices=("baseline", "release", "round", "ux-next"), required=True)
    a = cli.parse_args()
    try: errors = inspect(a.bundle, a.commit, a.suite)
    except (OSError, ValueError, zipfile.BadZipFile) as e: errors = [str(e)]
    print(json.dumps({"expected_cases": len(names_for(a.suite)), "issues": errors,
                      "artifact_structure_ok": not errors}, indent=2))
    raise SystemExit(bool(errors))
