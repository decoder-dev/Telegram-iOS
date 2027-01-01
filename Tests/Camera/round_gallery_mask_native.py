"""Actual AVFoundation-only privacy proof on a Mac. No network, provisioning, Photos, or chat.
--oracle-self-test checks the independent pixel leak detector only and never counts as native proof.
"""
from pathlib import Path
import json, math, platform, shutil, subprocess as sp, sys, tempfile

ROOT = Path(__file__).resolve().parents[2]
N, FRAMES = 240, 12
SIZE = N * N * 3
def run(*args, **kw):
    return sp.run([str(a) for a in args], check=True, **kw)
def generate(labels, t):
    # Outside pixels contain changing color markers, not a harmless flat black surround.
    hidden = bytes((240, 16, 32) if t % 2 == 0 else (40, 16, 240))
    visible = bytes((24, 190, 65))
    return b"".join(hidden if v == 0 else visible for v in labels)
def check(labels, frame):
    if len(frame) != SIZE or labels.count(0) < 200 or labels.count(255) < 200:
        raise ValueError("empty or wrong-sized frame/reference")
    for i, v in enumerate(labels):
        rgb = frame[i*3:i*3+3]
        if v == 0 and max(rgb) > 42:
            raise ValueError("raw outside pixel i=%d rgb=%s" % (i, list(rgb)))
        if v == 255 and not(rgb[1] >= 105 and rgb[1] > 2 * rgb[0] and rgb[1] > rgb[2] + 45):
            raise ValueError("lost visible body i=%d rgb=%s" % (i, list(rgb)))
def assert_refused(labels, rgb, what):
    try: check(labels, rgb)
    except ValueError: return
    raise AssertionError("privacy oracle accepted " + what)
def matte(labels, frame, flip=False):
    return b"".join(frame[i*3:i*3+3] if labels[(N-1-i//N)*N+i%N if flip else i] != 0 else b"\0\0\0" for i in range(N*N))
def selftest():
    # Deliberately asymmetric reference, with an upper notch, independent of Apple frameworks.
    labels = bytes(255 if 35 < x < 205 and 28 < y < 218 and not(90 < x < 150 and y < 78) else 0 for y in range(N) for x in range(N))
    for t in (0, 1):
        frame = generate(labels,t)
        check(labels, matte(labels,frame))
        assert_refused(labels, frame, "unmasked square")
        assert_refused(labels, matte(labels,frame,True), "flipped mask")
        assert_refused(labels, bytes(SIZE), "black frame")
    print("privacy pixel oracle: 2 positives, 6 negatives; not native evidence")
def decode(p):
    return run("ffmpeg","-v","error","-i",p,"-map","0:v:0","-vsync","0","-f","rawvideo","-pix_fmt","rgb24","pipe:1",stdout=sp.PIPE).stdout
def main():
    selftest()
    if sys.argv[1:] == ["--oracle-self-test"]: return
    if sys.argv[1:] or platform.system() != "Darwin": raise SystemExit("A native Mac is required for actual export")
    for x in ("ffmpeg","ffprobe","xcrun"):
        if shutil.which(x) is None: raise SystemExit("Missing " + x)
    model = ROOT/"submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel/Sources"
    sanitizer=ROOT/"submodules/MediaPickerUI/Sources/BananaGalleryShapeSanitizer.swift"
    with tempfile.TemporaryDirectory() as t:
        p=Path(t); binary=p/"check"
        run("xcrun","swiftc","-emit-library","-emit-module","-module-name","DualRoundVideoModel","-emit-module-path",p/"DualRoundVideoModel.swiftmodule","-o",p/"libDualRoundVideoModel.dylib",*sorted(model.glob("*.swift")))
        run("xcrun","swiftc","-parse-as-library","-I",p,"-L",p,"-lDualRoundVideoModel","-Xlinker","-rpath","-Xlinker",p,sanitizer,Path(__file__).with_suffix(".swift"),"-o",binary)
        for tag in (1,2,3):
            d=p/str(tag); d.mkdir()
            label,source,out,jpeg = [d/f for f in ("ref.bin","source.mp4","out.mp4","actual.jpg")]
            run(binary,tag,"reference",label,source,out,jpeg)
            labels=label.read_bytes()
            if len(labels)!=N*N: raise ValueError("bad label dimensions")
            run("ffmpeg","-v","error","-f","rawvideo","-pixel_format","rgb24","-video_size",f"{N}x{N}","-framerate","30","-i","pipe:0","-f","lavfi","-i","sine=frequency=440:duration=0.4","-c:v","libx264","-pix_fmt","yuv420p","-crf","12","-c:a","aac","-shortest",source,input=b"".join(generate(labels,t) for t in range(FRAMES)))
            raw=decode(source)
            assert_refused(labels,raw[:SIZE],"decoded raw source")
            if tag==1: assert_refused(labels,matte(labels,raw[:SIZE],True),"upside-down heart")
            run(binary,tag,"export",label,source,out,jpeg)
            streams=json.loads(run("ffprobe","-v","error","-show_streams","-of","json",out,stdout=sp.PIPE).stdout)["streams"]
            if sorted(s["codec_type"] for s in streams)!=["audio","video"]: raise ValueError("not one video + audio")
            video=next(s for s in streams if s["codec_type"]=="video")
            if (video["codec_name"],video["width"],video["height"])!=("h264",N,N): raise ValueError("wrong exported codec/shape")
            decoded=decode(out)
            if len(decoded)!=SIZE*FRAMES: raise ValueError("missing or extra decoded frames")
            for t in range(FRAMES): check(labels,decoded[t*SIZE:(t+1)*SIZE])
            check(labels,decode(jpeg))
            print(f"native shape {tag}: all {FRAMES} encoded frames and actual JPEG passed")
if __name__=="__main__": main()
