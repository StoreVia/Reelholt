import json
import math
import re
import subprocess
import os
from pathlib import Path
import shutil
import sys

AI = Path.home() / "Library/Application Support/Flux/models-env/bin"
TOOLS = Path(os.environ["REELHOLT_TOOLS"]) if os.getenv("REELHOLT_TOOLS") else None


def private_command(module, entry):
    libs = TOOLS/module/"lib"
    if not (libs.parent/"version").is_file():
        return None

    code = "import sys; sys.path.insert(0,sys.argv.pop(1)); " + entry
    return [sys.executable, "-I", "-B", "-u", "-c", code, str(libs)]


def executable(name):
    cmd = name.lower()
    if TOOLS:
        return private_command(cmd, {"Whisper":"from whisper.transcribe import cli; cli()",
                                     "Demucs":"from demucs.separate import main; main()"}[name])
    local = AI / cmd
    return str(local) if local.is_file() else shutil.which(cmd)


def upscaler():
    folder = os.environ.get("FLUX_UPSCALER")
    if TOOLS and (TOOLS/"upscale/version").is_file():
        folder = TOOLS/"upscale"
    name = "realesrgan-ncnn-vulkan"
    candidate = str(Path(folder)/name) if folder else shutil.which(name)
    if candidate and os.access(candidate,os.X_OK):
        tool = Path(candidate).resolve()
        if all((tool.parent/"models"/("realesrgan-x4plus."+ext)).is_file() for ext in ("param","bin")):
            return tool
    return None


def probe(src, run):
    return json.loads(run("ffprobe","-v","error","-show_entries",
                          "format=duration:stream=codec_type,width,height,codec_name:stream_disposition=attached_pic",
                          "-of","json",src))


def seconds(data):
    return float(data.get("format",{}).get("duration") or 0)


def stream(data, kind):
    return next((s for s in data["streams"] if s["codec_type"] == kind
                 and not s.get("disposition",{}).get("attached_pic")),None)


def video_filters(p):
    vf = []
    crop = {"Vertical 9:16":"9/16","Square":"1","Wide 16:9":"16/9"}.get(p.get("crop"))
    if crop:
        vf.append(f"crop='trunc(min(iw,ih*({crop}))/2)*2':'trunc(min(ih,iw/({crop}))/2)*2'")
    rotate = {"90°":"transpose=clock","180°":"hflip,vflip","270°":"transpose=cclock"}.get(p.get("rotate"))
    if rotate:
        vf.append(rotate)
    if p.get("flip") in ("Horizontal","Vertical"):
        vf.append("hflip" if p["flip"]=="Horizontal" else "vflip")
    speed = float(p.get("speed",1))
    if speed != 1:
        vf.append(f"setpts=(PTS-STARTPTS)/{speed}")
    return vf


def audio_filters(p,length):
    af = []
    if p.get("denoise")=="yes":
        af.append("afftdn=nf=-25")
    if p.get("normalize")=="yes":
        af.append("loudnorm=I=-16:TP=-1.5:LRA=11,aresample=48000")
    speed = float(p.get("speed",1))
    if speed != 1:
        af.append(f"atempo={speed}")
    fade = min(length/2,float(p.get("fade",0)))
    if fade:
        af.extend([f"afade=t=in:d={fade}",f"afade=t=out:st={length-fade}:d={fade}"])
    return af


def merge(files, audio, out, run, encode, threads):
    if len(files)<2:
        raise ValueError("Select at least two clips to merge.")
    cmd = ["ffmpeg","-nostdin","-v","error","-filter_complex_threads",threads]
    filters,labels = [],[]
    duration = 0
    for i,path in enumerate(files):
        data = probe(path,run)
        length = seconds(data)
        duration += length
        cmd += ["-threads",threads,"-i",path]
        if not audio:
            v = stream(data,"video")
            if not v:
                raise ValueError(f"{path.name} has no video.")
            if not i:
                w,h = v["width"]//2*2,v["height"]//2*2
            filters.append(f"[{i}:V:0]scale={w}:{h}:force_original_aspect_ratio=decrease,pad={w}:{h}:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=30,format=yuv420p,setpts=PTS-STARTPTS[v{i}]")
            labels.append(f"[v{i}]")
        if stream(data,"audio"):
            chain = f"[{i}:a:0]aresample=48000,aformat=channel_layouts=stereo,asetpts=PTS-STARTPTS"
            if not audio:
                chain += f",apad,atrim=duration={length}"
        elif not audio:
            chain = f"anullsrc=r=48000:cl=stereo:d={length}"
        else:
            raise ValueError(f"{path.name} has no audio.")
        filters.append(chain+f"[a{i}]")
        labels.append(f"[a{i}]")
    filters.append("".join(labels)+f"concat=n={len(files)}:v={int(not audio)}:a=1"+("[a]" if audio else "[v][a]"))
    cmd += ["-filter_complex",";".join(filters)]
    if not audio:
        cmd += ["-map","[v]","-c:v","libx264","-preset","veryfast","-threads",threads]
    encode(cmd+["-map","[a]","-c:a","aac","-b:a","192k"],out,duration,"Joining clips…")


def transcribe(tool,wav,folder,threads,emit):

    args = (tool if isinstance(tool,list) else [tool]) + [wav,"--model","base","--output_format","srt","--output_dir",folder,
            "--fp16","False","--threads",threads,"--verbose","False"]
    emit(status="Loading Whisper and detecting language…")
    errors = ""
    last = None
    with subprocess.Popen(args,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,
                          text=True,errors="replace",env=dict(os.environ,PYTHONUNBUFFERED="1")) as proc:
        for line in proc.stdout:
            line = line.strip()
            if not line:
                continue
            match = re.match(r"(\d+)%\|.*?\|\s*(\S+)\s*/\s*(\S+)",line)
            if not match:
                errors = (errors+line+"\n")[-800:]
                if line.startswith("Detected language:"):
                    emit(status=line+" · Starting transcription…")
                continue
            percent,done,total = match.groups()
            if done.isdigit() and total.isdigit() and int(total)>0:

                def clock(frames):
                    minutes,seconds = divmod(int(frames)//100,60)
                    return f"{minutes}:{seconds:02d}"
                label = f"Transcribing · {clock(done)} of {clock(total)}"
                fraction = int(done)/int(total)
                if fraction>=1:
                    label = "Writing subtitles…"
            else:
                label = f"Downloading Whisper model · {done} of {total}"
                fraction = int(percent)/100
                if fraction>=1:
                    label = "Loading Whisper and detecting language…"
                    fraction = None
            if (label,fraction)!=last:
                emit(status=label,progress=fraction)
                emit(log="Whisper · "+line[:240])
                last = (label,fraction)
        if proc.wait():
            raise ValueError(errors.strip() or "Whisper failed to transcribe this file.")
    out = folder/"track.srt"
    if not out.is_file() or not out.stat().st_size:
        raise ValueError(errors.strip() or "Whisper found no speech to subtitle.")
    return out


def create(p,src,folder,run,emit,encode,render):
    op = p["tool"]
    files = [Path(f) for f in json.loads(p.get("files","[]"))] or [src]
    threads = str(max(1,min(64,int(p.get("threads") or 4))))
    out = folder/"result.mp4"
    group = folder/"collection"
    cmd = ["ffmpeg","-nostdin","-v","error","-threads",threads,"-i",src]
    emit(status=op+"…")
    if op in ("Merge video","Merge audio"):
        audio = op=="Merge audio"
        out = out.with_suffix(".m4a" if audio else ".mp4")
        merge(files,audio,out,run,encode,threads)
    elif op=="Split clips":
        length = seconds(probe(src,run))
        step = float(p["interval"])
        if step<=0 or not 1<=math.ceil(length/step)<=500:
            raise ValueError("Choose a split interval that produces 1–500 clips.")
        group.mkdir()
        count = math.ceil(length/step)
        for i in range(count):
            render(src,group/f"clip-{i+1:03}.mp4",dict(p,mode="both",start=i*step,end=min(length,(i+1)*step)))
            emit(status=f"Split {i+1} of {count}",progress=(i+1)/count)
        return group
    elif op=="Extract frame":
        out = out.with_suffix(".png")
        run(*cmd,"-ss",str(float(p["time"])),"-map","0:V:0","-frames:v","1",out)
    elif op in ("Replace audio","Embed subtitles","Extract subtitles","Edit tags"):
        if op=="Extract subtitles":
            out = out.with_suffix(".srt")
            cmd += ["-map","0:s:0","-c:s","srt"]
        elif op=="Edit tags":
            out = out.with_suffix(".mp3")
            if p.get("extra"):
                cmd += ["-i",p["extra"],"-map","1:v:0","-c:v","mjpeg","-disposition:v:0","attached_pic"]
            elif src.suffix.lower()==".mp3":
                cmd += ["-map","0:v:0?","-c:v","copy"]
            cmd += ["-map","0:a:0","-c:a","copy" if src.suffix.lower()==".mp3" else "libmp3lame","-id3v2_version","3"]
            for key in ("title","artist","album"):
                if p.get(key):
                    cmd += ["-metadata",key+"="+p[key]]
        else:
            if not p.get("extra"):
                raise ValueError("Choose the replacement audio or subtitle file.")
            out = out.with_suffix(".mkv")
            if op=="Replace audio":
                cmd += ["-i",p["extra"],"-map","0:V:0","-map","1:a:0","-c:v","copy","-c:a","aac","-af","apad","-shortest"]
            else:
                cmd += ["-i",p["extra"],"-map","0:V:0","-map","0:a?","-map","1:s:0","-c","copy","-c:s","srt"]
        encode(cmd,out,seconds(probe(src,run)),op+"…")
    elif op in ("Crop image","Resize images","Strip metadata","Compress images","Images to PDF","PDF to images","Color palette"):
        ext = {"Compress images":"jpg","Images to PDF":"pdf","Color palette":"txt"}.get(op,"png")
        out = group if op=="PDF to images" else out.with_suffix("."+ext)
        if out==group:
            group.mkdir()
        size = p["cropRect"] if op=="Crop image" else str(p.get("pixels",1280))
        run(Path(__file__).with_name("pictures"),op,out,size,str(p.get("quality",80)),*files)
    elif op=="Replace background":
        if not p.get("extra"):
            raise ValueError("Choose a background image.")
        out = out.with_suffix(".png")
        run(Path(__file__).with_name("cutout"),src,out,p["extra"])
    elif op in ("Auto subtitles","Separate vocals"):
        name = "Whisper" if op=="Auto subtitles" else "Demucs"
        tool = executable(name)
        if not tool:
            raise ValueError(f"Install {name} in Modules first.")
        wav = folder/"track.wav"
        audio = ["16000","1"] if name=="Whisper" else ["44100","2"]
        encode(cmd+["-vn","-ar",audio[0],"-ac",audio[1]],wav,seconds(probe(src,run)),"Preparing audio…")
        if name=="Whisper":
            out = transcribe(tool,wav,folder,threads,emit)
        else:
            emit(status="Separating vocals with Demucs…")
            run(*(tool if isinstance(tool,list) else [tool]),"--two-stems","vocals","-n","htdemucs","-d","cpu","-o",folder,wav)
            out = folder/"htdemucs/track"
            if not all((out/f).is_file() for f in ("vocals.wav","no_vocals.wav")):
                raise ValueError("Demucs did not produce both stems.")
    elif op=="AI upscale":
        out = out.with_suffix(".png")
        tool = upscaler()
        if not tool:
            raise ValueError("Install Real-ESRGAN in Modules first.")
        run(tool,"-i",src,"-o",out,"-n","realesrgan-x4plus","-s","4","-m",Path(tool).resolve().parent/"models")
    else:
        raise ValueError("Unknown studio tool.")
    return out
