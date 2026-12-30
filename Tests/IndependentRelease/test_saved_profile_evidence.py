"""Synthetic archive policy tests; not executed native gestures."""
import json
from pathlib import Path
import tempfile
import unittest
import zipfile
from saved_profile_evidence import verify
from shard_evidence import sha256
from test_evidence import SHA, PNG, MOV


def fixture():
    d,s={},{}
    env=(SHA+"\nXcode 26.6\nBuild version 17F113\niOS 26.5\n").encode()
    p=dict(commit=SHA,phase="saved-profile",buildId="profile-build",ipaSha256="a"*64)
    d.update({"commit.txt":SHA.encode(),"phase.txt":b"saved-profile","status.txt":b"stage=complete\nstatus=0\n","shard-provenance.json":json.dumps(p).encode(),"environment.txt":env,"interaction-status.txt":b"0","simulator-build.log":b"native build","preflight.log":b"host preflight"})
    s.update({"commit.txt":SHA.encode(),"shard-provenance.json":json.dumps({**p,"phase":"static","buildId":"static-build"}).encode(),"environment.txt":env})
    def node(i,label,y,w=90,h=44,x=20):return dict(AXIdentifier=i,AXLabel=label,frame=dict(x=x,y=y,width=w,height=h))
    def view(ordinals,tab_y=110,expanded=False,media=False):
        # Native failure artifact: actual tabs are RadioButtons, Media remains
        # English in RU, stable synthetic account IDs and message text AXValue
        # separate from the nonempty forwarded metadata AXLabel.
        nodes=[dict(node("tab.saved","Избранное",tab_y,x=20),type="RadioButton",AXValue=0 if media else 1),
               dict(node("tab.media","Media",tab_y,x=115),type="RadioButton",AXValue=1 if media else 0)]
        if expanded:nodes.append(node("profile.avatar","Avatar",130,w=100,h=100))
        for i,n in enumerate(ordinals):
            nodes.append(dict(node("message.777001.0."+str(36+n),"Forwarded from: Мария Козлова. Анна Смирнова",tab_y+55+i*50,w=225),AXValue="Saved scroll item "+str(n)+"\nDec 30, 2026 at 22:17"))
        return nodes
    for layout,appearance,prefix in (("mobile","light",""),("narrow","dark","layouts/narrow/")):
        stem=prefix+"interactions/"+appearance+"-saved-profile-scroll"
        d[prefix+"interaction-scope.txt"]=b"--saved-profile"
        d[prefix+"interactions/results.json"]=json.dumps([dict(scenario=appearance+"-saved-profile-scroll",passed=True,failure=None,seconds=5)]).encode()
        d[stem+"-traits.json"]=json.dumps(dict(screen="chat:user:1001:profile",tablet=False,largestText=layout=="narrow",highContrast=layout=="narrow",width=390 if layout=="narrow" else 402,height=844)).encode()
        d[stem+".mp4"]=MOV
        for suffix,nodes in (
            ("",view([],320,True)),("-saved-opened",view([29,30,31])),("-expanded",view([],320,True)),
            ("-pinned-before",view([20,21,22,23])),("-history-up",view([16,17,18,19])),
            ("-history-down",view([18,19,20,21])),("-media",view([],media=True)),("-saved-return",view([18,19,20,21])),
            ("-return-scroll",view([14,15,16,17])),("-expanded-return",view([],320,True))):
            d[stem+suffix+".png"]=PNG;d[stem+suffix+".json"]=json.dumps(nodes).encode()
        if layout=="narrow":
            for i in range(1,6):
                d[stem+f"-pop-{i}-chat.png"]=PNG
                d[stem+f"-pop-{i}-chat.json"]=json.dumps([node("chat.title","Мария",30)]).encode()
                d[stem+f"-pop-{i}-profile.png"]=PNG
                d[stem+f"-pop-{i}-profile.json"]=json.dumps(view([],320,True)).encode()
            for suffix,nodes in (("-edge-before",view([],320,True)),("-edge-return",view([],320,True)),("-pop-saved-before",view([20,21,22,23])),("-pop-saved-after",view([16,17,18,19]))):
                d[stem+suffix+".png"]=PNG;d[stem+suffix+".json"]=json.dumps(nodes).encode()
    return d,s


class SavedProfileEvidenceTests(unittest.TestCase):
    def inspect(self,data,static):
        with tempfile.TemporaryDirectory() as td:
            paths=[Path(td)/"profile.zip",Path(td)/"static.zip"]
            for path,contents in zip(paths,(data,static)):
                with zipfile.ZipFile(path,"w") as archive:
                    for name,raw in contents.items():archive.writestr(name,raw)
            return verify(paths[0],SHA,sha256(paths[0]),"profile-build",paths[1],sha256(paths[1]),"static-build")

    def test_exact_two_actual_cases_no_real_send(self):
        d,s=fixture()
        result=self.inspect(d,s)
        self.assertEqual(len(result["cases"]),2)
        self.assertFalse(result["real_account_or_send"])

    def test_static_rows_reverse_and_header_motion_are_mandatory(self):
        stem="interactions/light-saved-profile-scroll"
        for wrong,source in (("-history-up","-pinned-before"),("-history-down","-history-up"),("-expanded-return","-return-scroll"),("-media","-saved-return"),("-return-scroll","-saved-return")):
            d,s=fixture();d[stem+wrong+".json"]=d[stem+source+".json"]
            with self.assertRaises(ValueError):self.inspect(d,s)
        d,s=fixture()
        key=stem+"-history-up.json"
        nodes=json.loads(d[key]);nodes[0]["frame"]["y"]+=30;d[key]=json.dumps(nodes).encode()
        with self.assertRaises(ValueError):self.inspect(d,s)

    def test_actual_forwarded_value_and_selected_radio_are_required(self):
        d,s=fixture()
        stem="interactions/light-saved-profile-scroll"
        key=stem+"-saved-opened.json"
        tree=json.loads(d[key])
        tree[0]["AXValue"]=0;tree[1]["AXValue"]=1;d[key]=json.dumps(tree).encode()
        with self.assertRaises(ValueError):self.inspect(d,s)
        d,s=fixture()
        key=stem+"-history-up.json"
        tree=json.loads(d[key])
        for n in tree[2:]:n["AXIdentifier"]="message.999999.0.1"
        d[key]=json.dumps(tree).encode()
        with self.assertRaises(ValueError):self.inspect(d,s)
        d,s=fixture()
        key=stem+"-media.json"
        tree=json.loads(d[key])
        tree[0]["AXValue"]=1;tree[1]["AXValue"]=0;d[key]=json.dumps(tree).encode()
        with self.assertRaises(ValueError):self.inspect(d,s)

    def test_narrow_largest_text_required(self):
        d,s=fixture()
        key="layouts/narrow/interactions/dark-saved-profile-scroll-traits.json"
        traits=json.loads(d[key]);traits["largestText"]=False;d[key]=json.dumps(traits).encode()
        with self.assertRaises(ValueError):self.inspect(d,s)
