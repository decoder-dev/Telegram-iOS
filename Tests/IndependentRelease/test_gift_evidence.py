"""Synthetic archive fixtures only test gate policy; not native checkout evidence."""
import json
from pathlib import Path
import tempfile
import unittest
import zipfile
from gift_evidence import COPY, LAYOUTS, STATES, verify
from test_evidence import SHA, PNG, MOV
from shard_evidence import sha256


def fixture():
    d={}
    static={}
    p=dict(commit=SHA,phase="gift",buildId="gift-build",ipaSha256="a"*64)
    env=(SHA+"\nXcode 26.6\nBuild version 17F113\niOS 26.5\n").encode()
    d.update({"commit.txt":SHA.encode(),"phase.txt":b"gift","status.txt":b"stage=complete\nstatus=0\n",
              "shard-provenance.json":json.dumps(p).encode(),"environment.txt":env,"interaction-status.txt":b"0",
              "simulator-build.log":b"native build","preflight.log":b"Running Tests/Customization/banana_gift_checkout.py\n"})
    static.update({"commit.txt":SHA.encode(),"shard-provenance.json":json.dumps({**p,"phase":"static","buildId":"static-build"}).encode(),"environment.txt":env})
    def node(id, label, y, height=44, x=20, width=300):
        return dict(AXIdentifier=id,AXLabel=label,role="AXButton" if id in ("gift.close","gift.checkout.action","gift.keyboard.done") else "AXStaticText",frame=dict(x=x,y=y,width=width,height=height))
    def capture(stem,suffix,nodes):
        d[stem+suffix+".png"]=PNG
        d[stem+suffix+".json"]=json.dumps(nodes).encode()
    for layout,appearance,language,prefix in LAYOUTS:
        c=COPY[language]
        d[prefix+"interaction-scope.txt"]=b"--gift"
        d[prefix+"interactions/results.json"]=json.dumps([dict(scenario=appearance+"-gift-"+state,passed=True,failure=None,seconds=2) for state in STATES]).encode()
        for state in STATES:
            stem=prefix+"interactions/"+appearance+"-gift-"+state
            width={"narrow":390,"mobile":402,"tablet":1024}[layout]
            d[stem+"-traits.json"]=json.dumps(dict(screen="gift-preview-"+state,tablet=layout=="tablet",largestText=layout!="mobile",highContrast=layout!="mobile",width=width,height=844)).encode()
            d[stem+"-fixture.json"]=json.dumps(dict(accountId=777001,recipientId=1001,price=50,balance={"insufficient":41,"sufficient":80,"unknown":None}[state],noNetworkCheckout=True,screen="gift-preview-"+state)).encode()
            summary={"insufficient":c["balance"]+" 41 "+c["price"]+" 50 9","sufficient":c["balance"]+" 80 "+c["price"]+" 50","unknown":c["price"]+" 50 "+c["unavailable"]}[state]
            action={"insufficient":c["insuff"],"sufficient":"Send 50","unknown":c["unknown"]}[state]
            review=[node("gift.title",c["title"],20,x=90,width=220),node("gift.close","Close",20,x=20,width=44),
                    node("gift.preview",c["unsent"]+" "+c["gift"]+" Мария QA unsent gift",100,200),node("gift.checkout.summary",summary,400,50),node("gift.checkout.action",action,460,44)]
            d[stem+".mp4"]=MOV
            capture(stem,"",review);capture(stem,"-review",review);capture(stem,"-closed",[node("home","Home",30)])
            if state=="insufficient":
                capture(stem,"-topup",[node("alert",c["unsent"],100),node("ok",c["ok"][0],180)])
                capture(stem,"-returned",review)
            elif state=="sufficient":
                capture(stem,"-keyboard",[node("gift.keyboard.done","Done",20,width=44),node("gift.message","QA unsent gift",140),node("key","q",600,width=44)])
                capture(stem,"-done",review)
                for phase in ("cancel","fixture-confirm"):
                    capture(stem,"-"+phase+"-alert",[node("alert",c["gift"]+" "+c["recipient"]+" Мария "+c["price"]+" "+c["currency"]+" "+c["confirm"],100),node("confirm",c["approve"][0],180),node("cancel",c["cancel"][0],240)])
                    capture(stem,"-"+phase+"-returned",review)
            else:
                capture(stem,"-retry",review)
    return d,static


class GiftEvidenceTests(unittest.TestCase):
    def inspect(self,data,static):
        with tempfile.TemporaryDirectory() as td:
            paths=[Path(td)/name for name in ("gift.zip","static.zip")]
            for path,files in zip(paths,(data,static)):
                with zipfile.ZipFile(path,"w") as z:
                    for member,content in files.items():z.writestr(member,content)
            return verify(paths[0],SHA,sha256(paths[0]),"gift-build",paths[1],sha256(paths[1]),"static-build")

    def test_exact_nine_fixture_cases_never_claim_purchase(self):
        d,s=fixture()
        result=self.inspect(d,s)
        self.assertEqual(len(result["cases"]),9)
        self.assertFalse(result["real_purchase_or_gift_send_verified"])

    def test_real_cta_wrapper_requires_native_matching_button(self):
        d,s=fixture()
        key="interactions/light-gift-sufficient-review.json"
        tree=json.loads(d[key]);tree[4].update(role="AXGroup",AXLabel="Send a Gift for  # 50")
        with_button=tree+[dict(tree[4],AXIdentifier=None,role="AXButton",AXLabel="Send a Gift for  ★ 50")]
        d[key]=json.dumps(with_button).encode()
        self.inspect(d,s)
        d[key]=json.dumps(tree).encode()
        with self.assertRaises(ValueError):self.inspect(d,s)

    def test_missing_returned_or_actual_geometry_rejected(self):
        for suffix in ("-fixture-confirm-returned.png","-keyboard.json","-done.json"):
            d,s=fixture()
            del d["layouts/narrow/interactions/dark-gift-sufficient"+suffix]
            with self.assertRaises((ValueError,KeyError)):self.inspect(d,s)
        d,s=fixture()
        key="layouts/narrow/interactions/dark-gift-insufficient-review.json"
        tree=json.loads(d[key])
        tree[2]["frame"]["height"]=800
        d[key]=json.dumps(tree).encode()
        with self.assertRaises(ValueError):self.inspect(d,s)

    def test_price_balance_false_sent_unknown_and_traits_rejected(self):
        for state,field,value in (("insufficient",3,"Balance 41 Price 50 19"),("sufficient",2,"Gift sent"),("unknown",3,"Balance 0 Price 50")):
            d,s=fixture()
            key="interactions/light-gift-"+state+"-review.json"
            tree=json.loads(d[key]);tree[field]["AXLabel"]=value;d[key]=json.dumps(tree).encode()
            with self.assertRaises(ValueError):self.inspect(d,s)
        d,s=fixture()
        key="interactions/light-gift-sufficient-fixture.json"
        marker=json.loads(d[key]);marker["noNetworkCheckout"]=False;d[key]=json.dumps(marker).encode()
        with self.assertRaises(ValueError):self.inspect(d,s)
        d,s=fixture()
        key="interactions/light-gift-sufficient-fixture.json"
        marker=json.loads(d[key]);marker["peerId"]=marker.pop("accountId");marker["recipient"]=marker.pop("recipientId");marker["route"]=marker.pop("screen");d[key]=json.dumps(marker).encode()
        with self.assertRaises(ValueError):self.inspect(d,s)
        d,s=fixture()
        key="interactions/light-gift-sufficient-fixture-confirm-alert.json"
        nodes=json.loads(d[key]);nodes[0]["AXLabel"]=nodes[0]["AXLabel"].replace("50 Stars","50");d[key]=json.dumps(nodes).encode()
        with self.assertRaises(ValueError):self.inspect(d,s)
        d,s=fixture()
        key="layouts/tablet/interactions/light-gift-unknown-traits.json"
        traits=json.loads(d[key]);traits["largestText"]=False;d[key]=json.dumps(traits).encode()
        with self.assertRaises(ValueError):self.inspect(d,s)
