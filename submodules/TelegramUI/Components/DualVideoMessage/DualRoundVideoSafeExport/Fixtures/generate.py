"""Generate only synthetic, non-user test media: adversarial cells, 400 Hz instrument calibration tone.
Output is a Swift source fixture so the Bazel test does not assume a working directory/runfiles layout.
Requires ffmpeg built with libx264. No downloaded media.
"""
import base64, os, pathlib, subprocess, tempfile, textwrap
out=pathlib.Path(__file__).resolve().parents[1]/'Tests/SyntheticAtlas.swift'
with tempfile.TemporaryDirectory() as tmp:
    name=pathlib.Path(tmp)/'atlas.mp4'
    fps=15; frames=24
    def pixels():
        for f in range(frames):
            data=bytearray()
            for y in range(144):
                for x in range(144):
                    if x<96 and y<96:
                        col=(195,18,18) if f<12 else (22,31,200)
                        if f>=18: col=(175,140,13)
                        if (x-48)**2+(y-48)**2>46**2: col=(0,230,0)
                    elif x>=96 and y<48:
                        col=(228,6,211) if f<6 or f>=12 else (22,31,200)
                    else: col=(0,230,0)
                    data.extend(col)
            yield data
    cmd=['ffmpeg','-y','-v','error','-f','rawvideo','-pix_fmt','rgb24','-s','144x144','-r',str(fps),'-i','-',
         '-f','lavfi','-i','sine=frequency=400:sample_rate=48000:duration=1.6','-c:v','libx264','-preset','slow',
         '-pix_fmt','yuv420p','-crf','16','-threads','1','-bf','0','-video_track_timescale','15000',
         '-c:a','aac','-b:a','48k','-ar','48000','-movflags','+faststart','-map_metadata','-1',str(name)]
    subprocess.run(cmd,input=b''.join(pixels()),check=True)
    vfr=pathlib.Path(tmp)/'vfr.mp4'
    rotated=pathlib.Path(tmp)/'rotated.mp4'
    offset=pathlib.Path(tmp)/'offset.mp4'
    def ff(args):
        subprocess.run(['ffmpeg','-y','-v','error']+args,check=True)
    ff(['-i',str(name),'-map','0:v:0','-an','-vf','setpts=if(lt(N\\,12)\\,N\\,2*N-12)/(15*TB)',
        '-fps_mode','vfr','-c:v','libx264','-threads','1','-bf','0','-video_track_timescale','15000',str(vfr)])
    ff(['-display_rotation:v:0','90','-i',str(vfr),'-c','copy',str(rotated)])
    ff(['-itsoffset','0.4','-i',str(vfr),'-c','copy','-avoid_negative_ts','disabled',str(offset)])
    fixtures={'bytes':name,'vfr':vfr,'rotated':rotated,'offset':offset}
    swift='import Foundation\n// Synthetic fixtures; regenerate using ../Fixtures/generate.py.\nenum SyntheticAtlas {\n'
    for key,filename in fixtures.items():
        data=base64.b64encode(filename.read_bytes()).decode('ascii')
        swift+='    static let '+key+' = Data(base64Encoded: """\n'+'\n'.join(textwrap.wrap(data,110))+'\n""",options:.ignoreUnknownCharacters)!\n'
    out.write_text(swift+'}\n')
