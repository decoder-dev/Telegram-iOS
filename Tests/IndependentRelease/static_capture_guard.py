"""Targeted evidence guard for the actual narrow Chats OS banner only."""
import argparse
import hashlib
import json
from pathlib import Path
import re
from zipfile import ZipFile, BadZipFile

from shard_evidence import EvidenceArchive


def classify(ocr):
    if not isinstance(ocr,dict) or not isinstance(ocr.get("texts"),list) or not all(isinstance(x,str) for x in ocr["texts"]):
        raise ValueError("Invalid actual native top OCR")
    words=" ".join(re.sub(r"[^\w]+"," ",x.casefold()) for x in ocr["texts"])
    banner=("apple intelligence" in words or ("personal intelligence" in words and "system" in words))
    # Accept actual ordinary localized, truncated connecting/updating labels;
    # nothing outside the first 22% of the screenshot is considered.
    nav=bool(re.search(r"\b(?:изм\w*|соединен\w*|соединён\w*|обновлен\w*|обновлён\w*|чаты|edit|chats|connect\w*|updat\w*)\b",words))
    return {"systemBanner":banner,"navigationCue":nav,
            "status":"banner_detected" if banner else "verified_clean" if nav else "needs_visual_review"}


def make_record(raw_sha,attempt,ocr):
    if type(attempt) is not int or not 1<=attempt<=3:
        raise ValueError("Invalid bounded screenshot attempt")
    result=classify(ocr) if ocr is not None else {"systemBanner":None,"navigationCue":None,"status":"ocr_unavailable"}
    return {**result,"attempt":attempt,"imageSha256":raw_sha,"ocr":ocr}


def inspect_static_guard(path):
    """Always bind observed final capture. Inconclusive OCR needs visual review."""
    try:
        with ZipFile(path) as z:
            a=EvidenceArchive(z)
            shot=a.read("screens/narrow-chats.png",32*1024*1024+1)
            proof=json.loads(a.read("traits/narrow-chats-capture-guard.json",2**20))
            expected=make_record(hashlib.sha256(shot).hexdigest(),proof.get("attempt"),proof.get("ocr"))
            if proof!=expected or len(shot)>32*1024*1024:
                raise ValueError("Final narrow Chats capture guard SHA/proof mismatch")
            if proof["systemBanner"] is True:
                return ["known Apple Intelligence banner remains on final narrow Chats screenshot"],proof
            return [],proof
    except (OSError,ValueError,KeyError,TypeError,AttributeError,BadZipFile) as exc:
        return ["narrow Chats capture guard: "+str(exc)],{}


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("screenshot",type=Path)
    ap.add_argument("--attempt",type=int,required=True)
    ap.add_argument("--ocr",type=Path)
    args=ap.parse_args()
    try:
        ocr=json.loads(args.ocr.read_text(encoding="utf-8")) if args.ocr else None
        proof=make_record(hashlib.sha256(args.screenshot.read_bytes()).hexdigest(),args.attempt,ocr)
    except (OSError,ValueError) as exc:
        print(str(exc));return 1
    print(json.dumps(proof,ensure_ascii=False))
    return 2 if proof["status"]=="banner_detected" else 0


if __name__=="__main__":raise SystemExit(main())
