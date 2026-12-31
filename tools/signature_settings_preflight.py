"""Real Settings-only fail-fast QA; never supplies app/layout release evidence."""
import argparse
import json
import os
from pathlib import Path
from simulator_interactions import Simulator, signature_enable_reduced_traits

def main():
    p=argparse.ArgumentParser()
    for name in ("udid","axe","output","layout","model","runtime","commit","build-id","appearance"):
        p.add_argument("--"+name,required=True)
    a=p.parse_args()
    if os.environ.get("BANANA_QA_CREATED_UDID")!=a.udid:
        raise AssertionError("Settings preflight requires the exact newly created disposable device")
    if (a.layout,a.appearance) not in (("narrow","light"),("tablet","dark")):
        raise AssertionError("Invalid Settings preflight layout")
    out=Path(a.output)
    out.mkdir(parents=True,exist_ok=True)
    sim=Simulator(a.udid,"com.apple.Preferences",a.axe,out)
    sim.appearance=None
    sim.ensure_ready(a.appearance)
    with sim.recording("settings-preflight"):
        signature_enable_reduced_traits(sim)
    # Explicit settings-only result. The separate final Signature layouts
    # must still exercise the app and prove all actual system traits.
    (out/"result.json").write_text(json.dumps(dict(scope="settings-only",layout=a.layout,
        appearance=a.appearance,udid=a.udid,model=a.model,runtime=a.runtime,
        commit=a.commit,buildId=a.build_id,passed=True)),encoding="utf-8")
    return 0

if __name__=="__main__":
    raise SystemExit(main())
