"""Synthetic policy tests only; not simulator evidence."""
import copy
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from zipfile import ZipFile
from Tests.IndependentRelease.archive_containment_evidence import (
    ARCHIVE, SAVED, PEER, ARCHIVED, ARCHIVE_SECRETS, SAVED_SECRETS, INDIVIDUAL_SECRETS,
    CASES, ARCHIVE_CHECKPOINTS, INDIVIDUAL_CHECKPOINTS, verify, verify_archive,
    verify_individual, verify_route, verify_tablet,
)
SHA="a"*40
BUILD="native-build"
PNG=b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR"+b"\0\0\0\1\0\0\0\1"+b"\0"*9
MOV=b"\x00\x00\x00\x0cftypisom"


def node(label="",value=None,kind="Button",ident=None,x=0,w=250):
    return dict(type=kind,AXLabel=label,AXValue=value,AXUniqueId=ident,enabled=True,frame=dict(x=x,y=80,width=w,height=50))


def locked(heading):
    return [node(heading,kind="StaticText"),node("Password",kind="SecureTextField",ident="archive.unlock.password"),
            node("Unlock",ident="archive.unlock.submit"),node("Close",ident="archive.unlock.close")]


def archive_trees():
    trees={
        "before":[node(ARCHIVE,ARCHIVED),node(SAVED,SAVED_SECRETS[0])],
        "ordinary-archive":[node(ARCHIVED)],
        "cold-hidden":[node(PEER)],"relocked":[node(PEER)],
        "settings-hidden":[node("Devices")],"saved-relocked":[node("Devices")],
        "settings-revealed":[node("Devices"),node(SAVED)],
        "revealed":[node(ARCHIVE)],"tap-cancelled":[node(ARCHIVE)],"preview-cancelled":[node(ARCHIVE)],
        "tap-locked":locked("Archive Is Locked"),"preview-locked":locked("Archive Is Locked"),
        "unlocked":[node(ARCHIVED)],"saved-locked":locked("Saved Messages Are Protected"),
        "saved-cancelled":[node("Devices")],"saved-unlocked":[node("Links")],
        "management-menu":[node("Remove Archive Password")],
        "management-prompt":[node("Remove Archive Password",kind="StaticText"),node("Password",kind="SecureTextField",ident="archive.password.input")],
        "management-removed":[node(ARCHIVE,ARCHIVED),node(SAVED,SAVED_SECRETS[0])],
    }
    assert set(trees)==set(ARCHIVE_CHECKPOINTS)
    return trees


def individual_trees():
    trees={"before":[node(PEER,INDIVIDUAL_SECRETS[0])],"redacted":[node(PEER)],
           "reference-menu":[node("Remove Chat Lock")],"remove-locked":locked("Locked Chat"),
           "remove-cancelled":[node(PEER)],"unlocked":[node("",INDIVIDUAL_SECRETS[0],ident="message.1001")],
           "relocked":[node(PEER)]}
    assert set(trees)==set(INDIVIDUAL_CHECKPOINTS)
    return trees


def route(tablet=False):
    return dict(screen="chats",accountId=777001,controller="ChatListV2Screen",viewAttached=True,rootTabSelected=True,width=320 if tablet else 402,height=874)


def tablet_trees():
    return ([node("Виктор Кравцов",x=0,w=300),node(PEER,ident="chat.title",x=400)],
            [node(PEER,x=0,w=300),node("Виктор Кравцов",ident="chat.title",x=400),node("",value="Спасибо, посмотрю вечером",ident="message.1002",x=400)])


class ArchiveContainmentEvidenceTests(unittest.TestCase):
    def fixture(self):
        members={"commit.txt":SHA,"status.txt":"stage=complete\nstatus=0",
                 "phase.txt":"archive-containment","interaction-scope.txt":"--archive-containment",
                 "interaction-status.txt":"0","environment.txt":SHA+"\nXcode 26.6\narchive-containment tablet com.apple.CoreSimulator.SimDeviceType.iPad-Pro 00000000-0000-0000-0000-000000000001\n",
                 "shard-provenance.json":json.dumps(dict(commit=SHA,buildId=BUILD,phase="archive-containment",ipaSha256="b"*64)),
                 "preflight.log":"p"*64,"simulator-build.log":"b"*64}
        def shot(stem,tree):
            members[stem+".json"]=json.dumps(tree)
            members[stem+".png"]=PNG
        results=[]
        for a in ("light","dark"):
            for c in CASES:
                name=a+"-"+c
                results.append(dict(scenario=name,passed=True,failure=None,seconds=1.2))
                stem="interactions/"+name
                shot(stem,[node("actual screen")])
                members[stem+".mp4"]=MOV
            for stem,stages in (("archive-containment",("initial","cold")),("individual-containment",("initial",))):
                for stage in stages:
                    members[f"interactions/{a}-{stem}-{stage}-route.json"]=json.dumps(route())
            for c in ("archive","saved","management"):
                members[f"interactions/{a}-archive-containment-{c}-reveal-input.log"]="Batch completed successfully (10 steps)"
            for stem,trees in (("archive-containment",archive_trees()),("individual-containment",individual_trees())):
                for k,v in trees.items():
                    shot(f"interactions/{a}-{stem}-{k}",v)
        members["interactions/results.json"]=json.dumps(results)
        layout="layouts/tablet/"
        members[layout+"interaction-scope.txt"]="--archive-containment-tablet"
        case="light-archive-tablet-master-selection"
        members[layout+"interactions/results.json"]=json.dumps([dict(scenario=case,passed=True,failure=None,seconds=1.1)])
        shot(layout+"interactions/"+case,[node("actual native tablet")])
        members[layout+"interactions/"+case+".mp4"]=MOV
        members[layout+"interactions/light-archive-containment-tablet-route.json"]=json.dumps(route(True))
        first,second=tablet_trees()
        shot(layout+"interactions/tablet-master-first",first)
        shot(layout+"interactions/tablet-master-second",second)
        return members

    def inspect(self,members):
        with tempfile.TemporaryDirectory() as tmp:
            path=Path(tmp)/"native.zip"
            with ZipFile(path,"w") as z:
                for name,value in members.items():
                    z.writestr(name,value)
            return verify(path,hashlib.sha256(path.read_bytes()).hexdigest(),SHA,BUILD)

    def test_exact_complete_and_missing_checkpoint(self):
        self.assertEqual(self.inspect(self.fixture())["native_interactions"],5)
        for missing in ("interactions/light-archive-containment-tap-locked.png","interactions/dark-individual-containment-reference-menu.json","layouts/tablet/interactions/tablet-master-second.json"):
            bad=self.fixture()
            del bad[missing]
            with self.assertRaises((KeyError,ValueError)):
                self.inspect(bad)

    def test_wrong_renderer_and_old_visible_content_fail(self):
        bad=copy.deepcopy(route())
        bad["controller"]="ChatListControllerImpl"
        with self.assertRaises(ValueError):
            verify_route(bad)
        a=archive_trees()
        a["revealed"]=[node(ARCHIVE,ARCHIVED)]
        with self.assertRaises(ValueError):
            verify_archive(a)
        a=archive_trees()
        a["preview-locked"].append(node("hidden",value=ARCHIVE_SECRETS[2]))
        with self.assertRaises(ValueError):
            verify_archive(a)
        i=individual_trees()
        i["redacted"]=[node(PEER,INDIVIDUAL_SECRETS[0])]
        with self.assertRaises(ValueError):
            verify_individual(i)
        i=individual_trees()
        i["reference-menu"].append(dict(AXHint=INDIVIDUAL_SECRETS[1]))
        with self.assertRaises(ValueError):
            verify_individual(i)

    def test_tablet_hittable_layout_and_duplicates(self):
        first,second=tablet_trees()
        verify_tablet(first,second)
        first.append(copy.deepcopy(first[0]))
        with self.assertRaises(ValueError):
            verify_tablet(first,second)
        first,second=tablet_trees()
        second[1]["frame"]["x"]=100
        with self.assertRaises(ValueError):
            verify_tablet(first,second)


if __name__=="__main__":
    unittest.main()
