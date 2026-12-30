import json
import struct
import tempfile
import unittest
import zipfile
from pathlib import Path
from evidence import check, inspect, names_for, PALETTES, SCREENS

SHA = "1"*40
PNG = b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR" + struct.pack(">II", 900, 1600) + b"\x08\x06"+bytes(7)
MOV = struct.pack(">I", 20)+b"ftypisom"+bytes(8)


def example(suite):
    matrix = names_for(suite)
    files = {"commit.txt": SHA.encode(), "status.txt": b"stage=complete\nstatus=0\n"}
    rows = [dict(scenario=n, passed=True, failure=None, seconds=.5) for n in sorted(matrix)]
    files["interactions/results.json"] = json.dumps(rows).encode()
    for n in matrix:
        files["interactions/"+n+".png"] = PNG
        files["interactions/"+n+".mp4"] = MOV
    if suite != "round":
        for i, p in enumerate(PALETTES+["customLight", "customDark"]):
            screens = SCREENS if i < 10 else ("extras:chatList","chat:user:1001:profile","chat:user:1002:reply","customization")
            for screen in screens:
                stem = p+"-"+screen.replace(":", "-")
                files["screens/"+stem+".png"] = PNG
                files["traits/"+stem+".json"] = json.dumps(dict(screen=screen, renderedThemeIndex=i,
                                                               width=390, height=844)).encode()
    if suite in ("release","ux-next"):
        for a in ("light", "dark"):
            for name in ("profile-music-compact-target","profile-music-expanded-target","unread-menu-safe"):
                stem="interactions/"+a+"-"+name
                files[stem+".png"]=PNG
                files[stem+".json"]=b'{"type":"Application"}'
            for name in ("cold-draft-1001","cold-draft-1002","individual-chat-cold-lock","unread-contacts","bookmark-facets-intersection","bookmark-jump-target"):
                files["interactions/"+a+"-"+name+".png"] = PNG
    if suite == "ux-next":
        stem="interactions/dark-profile-music-expanded-xl-contrast"
        files[stem+".png"]=PNG
        files[stem+".json"]=json.dumps({"type":"Application","children":[{"type":"Button","AXUniqueId":"PeerInfo.ProfileMusic.Expanded","AXLabel":"Simulator Profile Track QA Artist","frame":{"width":100,"height":44}}]}).encode()
        files[stem+"-traits.json"]=json.dumps({"screen":"chat:user:1001:profile","largestText":True,"highContrast":True}).encode()
        for a in ("light","dark"):
            for name,title,value in (
                ("simple-settings-hub","Simple Settings","On"),
                ("simple-settings-switch-off","Simple Settings","Off"),
                ("reply-later-setting-before","Message Bookmarks with Tags","Off"),
                ("reply-later-setting-enabled","Message Bookmarks with Tags","On"),
                ("reply-later-setting-restored","Message Bookmarks with Tags","Off")):
                stem="interactions/"+a+"-"+name
                files[stem+".png"]=PNG
                files[stem+".json"]=json.dumps({"type":"Application","children":[{"type":"Button","AXLabel":title,"AXValue":value,"frame":{"width":370,"height":52}}]}).encode()
            for name in ("simple-settings-hub","simple-settings-restored","reply-later-bookmark","reply-later-done","reply-later-reminder-scheduled","reply-later-reminder-date","reply-later-reminder-canceled",
                         "banana-search-literal","banana-search-filtered","quick-reply-draft","quick-reply-distinct","quick-reply-full-preview","quick-reply-delete-preview","quick-reply-removed",
                         "focus-tip","focus-tip-dismissed","focus-unread","focus-refreshed","focus-drafts"):
                files["interactions/"+a+"-"+name+".png"] = PNG
    return files


class EvidenceTests(unittest.TestCase):
    def inspect(self, files, suite="release"):
        return check(lambda name,n:files[name][:n],SHA,suite)

    def test_separate_diagnostics_and_release_matrices(self):
        for scope, n in (("round",2),("baseline",75),("release",81),("ux-next",91)):
            with self.subTest(scope=scope):
                self.assertEqual(len(names_for(scope)),n)
                self.assertEqual(self.inspect(example(scope),scope),[])
        self.assertTrue(names_for("round").isdisjoint(names_for("release")))

    def test_qa98_switch_evidence_rejects_wrong_state_or_missing_geometry(self):
        name="interactions/light-simple-settings-switch-off.json"
        for value,height in (("On",52),("Off",20)):
            files=example("ux-next")
            files[name]=json.dumps({"type":"Application","children":[{"AXLabel":"Simple Settings","AXValue":value,"frame":{"width":370,"height":height}}]}).encode()
            self.assertTrue(self.inspect(files,"ux-next"))
        files=example("ux-next")
        del files["interactions/dark-reply-later-setting-restored.json"]
        self.assertTrue(self.inspect(files,"ux-next"))

    def test_expanded_xl_profile_requires_actual_traits_and_ax_hit_target(self):
        stem="interactions/dark-profile-music-expanded-xl-contrast"
        for key, value in ((".json",b'{"type":"Application","children":[{"type":"Button","AXUniqueId":"PeerInfo.ProfileMusic","frame":{"width":100,"height":44}}]}'),
                           ("-traits.json",b'{"screen":"chat:user:1001:profile","largestText":true,"highContrast":false}')):
            files=example("ux-next")
            files[stem+key]=value
            self.assertTrue(self.inspect(files,"ux-next"))

    def test_ux_next_requires_new_cases_without_changing_prior_81_scope(self):
        self.assertLess(names_for("release"), names_for("ux-next"))
        self.assertEqual(len(names_for("release")),81)
        old=example("release")
        self.assertNotEqual(self.inspect(old,"ux-next"),[])
        new=example("ux-next")
        del new["interactions/light-quick-reply-draft.png"]
        self.assertTrue(any("light-quick-reply-draft" in issue for issue in self.inspect(new,"ux-next")))

    def test_rejects_old_sha_and_partial_workflow_despite_green_cases(self):
        files = example("release"); files.update({"commit.txt":b"0"*40,"status.txt":b"stage=interactions\nstatus=1\n"})
        out=self.inspect(files)
        self.assertTrue(any("commit mismatch" in s for s in out))
        self.assertTrue(any("not complete" in s for s in out))

    def test_rejects_duplicated_case_disguising_missing_case(self):
        files=example("release")
        rows=json.loads(files["interactions/results.json"]); rows[0]=rows[1].copy()
        files["interactions/results.json"]=json.dumps(rows).encode()
        out=self.inspect(files)
        self.assertTrue(any("duplicate" in s for s in out))
        self.assertTrue(any("missing case" in s for s in out))

    def test_missing_or_non_media_evidence_fails(self):
        files=example("release")
        del files["interactions/light-cold-draft-1001.png"]
        files["interactions/dark-search.mp4"]=b"download failed"
        self.assertTrue(any("dark-search" in s for s in self.inspect(files)))
        self.assertTrue(any("cold-draft-1001" in s for s in self.inspect(files)))

    def test_wrong_palette_on_just_one_screen_fails(self):
        files=example("release"); k="traits/snow-chat-user-1001-profile.json"
        traits=json.loads(files[k]); traits["renderedThemeIndex"]=999
        files[k]=json.dumps(traits).encode()
        self.assertIn("inconsistent rendered theme across screens: snow",self.inspect(files))

    def test_zip_inside_directory_without_extracting(self):
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp)/"fixture.zip"
            with zipfile.ZipFile(p, "w") as z:
                for key,val in example("round").items(): z.writestr("QA/"+key,val)
            self.assertEqual(inspect(p,SHA,"round"),[])
            self.assertEqual(list(Path(tmp).iterdir()),[p])

    def test_wrong_status_boolean_not_accepted(self):
        files=example("round"); rows=json.loads(files["interactions/results.json"])
        rows[0]["passed"]="true"; rows[1]["seconds"]=-2
        files["interactions/results.json"]=json.dumps(rows).encode()
        self.assertEqual(sum("failed/incomplete" in s for s in self.inspect(files,"round")),2)
