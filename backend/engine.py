import json
import ctypes
from contextlib import nullcontext
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT))
import media
import studio

DATA = Path.home() / "Library/Application Support/Flux"
VENV = DATA / "env/bin/python"
AUDIO = {"mp3":"libmp3lame", "wav":"pcm_s16le", "m4a":"aac", "m4r":"aac",
         "aac":"aac", "flac":"flac", "ogg":"libopus", "opus":"libopus", "aiff":"pcm_s16be"}
VIDEO = {"mp4", "mkv", "mov", "webm", "avi", "gif"}
IMAGE = {"png","jpg","webp","heic","tiff","bmp","gif","pdf"}
def emit(**event):
    print(json.dumps(event), flush=True)

def run(*args):
    try:
        result = subprocess.run(args, capture_output=True, text=True, errors="replace")
    except FileNotFoundError:
        raise ValueError(f"Missing {args[0]}. Check Modules.")
    if result.returncode:
        err = (result.stderr or result.stdout).strip()
        raise ValueError(err[-650:] or f"{args[0]} failed.")
    return result.stdout.strip()

def downloader():
    if studio.TOOLS:
        command = studio.private_command("downloader","import yt_dlp; yt_dlp.main()")
        if not command:
            raise ValueError("Install yt-dlp in Modules first.")
        return command
    if VENV.exists() and (VENV.parents[1]/"ready").exists():
        return [str(VENV), "-m", "yt_dlp"]
    if shutil.which("yt-dlp"):
        return ["yt-dlp"]
    raise ValueError("Install yt-dlp in Modules to download social media.")

def encode(cmd, out, seconds, label):
    emit(status=label,rendering=True,progress=0 if seconds else None)
    emit(log="FFmpeg  "+" ".join(str(x) for x in cmd[1:] if not isinstance(x,Path)))
    args = cmd + ["-progress","pipe:1","-nostats",str(out)]
    errors = ""
    with subprocess.Popen(args,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,
                          text=True,errors="replace") as proc:
        for row in proc.stdout:
            key,sep,value = row.strip().partition("=")
            if key=="out_time_us" and seconds and value.isdigit():
                emit(progress=min(.999,int(value)/1e6/seconds))
            if key in ("out_time","speed","total_size","frame","fps","bitrate") or not sep:
                emit(log=row.strip()[:500])
            if not sep:
                errors = (errors+row)[-650:]
        if proc.wait():
            raise ValueError(errors.strip() or "FFmpeg could not encode this selection.")


def publish(out,target):

    if sys.platform=="darwin":
        libc = ctypes.CDLL(None,use_errno=True)
        if libc.renamex_np(os.fsencode(out),os.fsencode(target),4):
            code = ctypes.get_errno()
            raise OSError(code,os.strerror(code),target)
    else:
        if out.is_dir():
            if target.exists():
                raise FileExistsError()
            out.rename(target)
        else:
            os.link(out,target)


def stream_audio_matches(data,ext):
    codec = (studio.stream(data,"audio") or {}).get("codec_name")
    return codec=={"mp3":"mp3","m4a":"aac","opus":"opus","ogg":"vorbis","flac":"flac","aac":"aac"}.get(ext,"")


def render(src, out, p):
    mode = p["mode"]
    ext = out.suffix[1:]
    start, end = float(p.get("start") or 0), float(p.get("end") or 0)
    if not (0 <= start < 1e8 and 0 <= end < 1e8) or (end and end <= start):
        raise ValueError("End must be later than start.")
    duration = end-start if end else 0
    speed = float(p.get("speed",1))
    if ext=="m4r":
        duration = min(duration or 30, 30, 30*speed)
    seconds = duration
    if not seconds:
        try:
            seconds = max(0,float(run("ffprobe","-v","error","-show_entries","format=duration",
                                     "-of","csv=p=0",str(src)))-start)
        except ValueError:
            pass
    if not 0.5<=speed<=2:
        raise ValueError("Speed must be between 0.5 and 2.")
    seconds /= speed
    threads = str(max(1,min(64,int(p.get("threads") or 4))))
    vf,af = studio.video_filters(p),studio.audio_filters(p,seconds)
    target = float(p.get("target") or 0)
    label = ("Trimming to " if start or end else "Converting to ")+ext.upper()+"…"
    cmd = ["ffmpeg","-nostdin","-loglevel","error","-protocol_whitelist","file,pipe","-threads",threads,"-filter_threads",threads,"-ss",str(start)]
    if duration:
        cmd += ["-t",str(duration)]
    cmd += ["-i",str(src)]
    if p.get("lossless")=="yes" and (start or end) and not (vf or af or target or int(p.get("height") or 0)) and ext in {"mp4","mov","mkv","webm","mp3","m4a","opus","ogg","flac","aac"}:
        data = studio.probe(src,run)

        can_copy = mode=="audio" and stream_audio_matches(data,ext)
        if mode!="audio":
            can_copy = not start
            if start:
                first = run("ffprobe","-v","error","-select_streams","V:0","-read_intervals",f"{start}%+#1",
                            "-show_entries","packet=pts_time,flags","-of","json",src)
                packets = json.loads(first).get("packets",[])
                can_copy = bool(packets and "K" in packets[0]["flags"] and abs(float(packets[0].get("pts_time",-1))-start)<.001)
        if can_copy:
            maps = ["-map","0:a:0"] if mode=="audio" else ["-map","0:V:0"]+(["-map","0:a:0?"] if mode=="both" else [])
            try:
                encode(cmd+maps+["-c","copy"],out,seconds,"Trimming without re-encoding…")
                if abs(studio.seconds(studio.probe(out,run))-seconds)<0.1:
                    return
            except ValueError:
                pass
            out.unlink(missing_ok=True)
    bitrate = int(p.get("audioKbps") or 0) if mode=="audio" and ext in {"mp3","m4a","opus"} else 0
    if bitrate and bitrate not in {64,96,128,160,192,256,320}:
        raise ValueError("Choose a supported audio bitrate.")
    if p["action"]=="download" and not bitrate and not start and not duration and ext in {"mp4","mkv","mov","webm","m4a","mp3"}:
        tracks = json.loads(run("ffprobe","-v","error","-show_streams","-of","json",str(src)))["streams"]
        codecs = {t["codec_type"]:t.get("codec_name") for t in tracks}
        video = codecs.get("video")
        audio = codecs.get("audio")
        video_ok = mode=="audio" or (video and (ext=="mkv" or (video in ("vp9","av1") if ext=="webm" else video in ("h264","hevc"))))
        audio_ok = mode=="silent" or (audio and (ext=="mkv" or audio=={"webm":"opus","mp3":"mp3"}.get(ext,"aac")))
        if video_ok and (audio_ok or mode=="both"):
            maps = {"audio":["-map","0:a:0"],"silent":["-map","0:V:0"],"both":["-map","0:V:0","-map","0:a:0"]}[mode]
            try:
                options = ["-c","copy"]
                if not audio_ok:
                    options += ["-c:a","libopus" if ext=="webm" else "aac"]
                encode(cmd+maps+options,out,seconds,"Packaging "+ext.upper()+"…")
                if out.stat().st_size:
                    return
            except ValueError:
                pass
            out.unlink(missing_ok=True)
    if mode=="audio":
        cmd += ["-map","0:a:0","-vn","-c:a",AUDIO[ext]]
        if ext in ("m4r","m4a","aac","mp3"):
            cmd += ["-ac","2","-b:a",f"{bitrate or 192}k"]
        elif ext=="opus" and bitrate:
            cmd += ["-b:a",f"{bitrate}k"]
        if ext=="m4r":
            cmd += ["-f","ipod"]
    else:
        if ext not in VIDEO:
            raise ValueError("Unsupported video format.")
        cmd += ["-map","0:V:0"]
        h = int(p.get("height",0))
        filters = vf + [f"scale=-2:min({h}\\,ih)" if h else "null","pad=ceil(iw/2)*2:ceil(ih/2)*2"]
        if ext=="gif":
            filters.append("fps=12")
        else:
            cmd += ["-pix_fmt","yuv420p","-c:v",{"webm":"libvpx-vp9","avi":"mpeg4"}.get(ext,"libx264")]
            if ext in ("mp4","mov","mkv"):
                cmd += ["-preset","veryfast"]
            if ext=="avi":
                cmd += ["-q:v","3"]
        cmd += ["-vf",",".join(filters)]
        if mode=="silent" or ext=="gif":
            cmd += ["-an"]
        else:
            cmd += ["-map","0:a:0?","-c:a",{"webm":"libopus","avi":"libmp3lame"}.get(ext,"aac")]
    if af and mode!="silent" and ext!="gif":
        cmd += ["-af",",".join(af)]
    cmd += ["-threads",threads]
    if target:
        if target<=0 or not seconds or ext!="mp4" or mode=="audio":
            raise ValueError("Choose a positive target size for MP4 video.")
        sound = mode!="silent" and studio.stream(studio.probe(src,run),"audio")
        kbps = int(target*8000*.965/seconds)-(128 if sound else 0)
        if kbps<60:
            raise ValueError("Target too small. Choose a larger size or shorter clip.")
        options = ["-b:v",f"{kbps}k","-passlogfile",str(out.parent/"stats")]
        first = cmd.copy()
        if "-c:a" in first:
            first = first[:first.index("-c:a")-2]+["-threads",threads]
        encode(first+options+["-pass","1","-an","-f","null","-y"],os.devnull,seconds,"Analyzing video · 1 of 2")
        encode(cmd+options+["-pass","2","-b:a","128k","-movflags","+faststart"],out,seconds,"Compressing video · 2 of 2")
    elif "libx264" in cmd and sys.platform=="darwin" and p.get("hardware")!="no":
        index = cmd.index("libx264")
        hardware = cmd[:index]+["h264_videotoolbox","-q:v","65"]+cmd[index+3:]
        try:
            encode(hardware,out,seconds,label)
        except ValueError:
            out.unlink(missing_ok=True)
            encode(cmd,out,seconds,label)
    else:
        encode(cmd,out,seconds,label)
    if not out.stat().st_size or not run("ffprobe","-v","error","-show_entries","stream=codec_type","-of","csv=p=0",str(out)):
        raise ValueError("No media in the selected time range.")

def original_download(src, p):
    mode = p["mode"]
    ext = src.suffix.lower().lstrip(".")
    if ext not in VIDEO | AUDIO.keys() | {"m4v","mka","oga","ts","flv","3gp","mpg","mpeg","weba","alac","aif","m2ts","asf","wma","wmv"}:
        raise ValueError("Unknown source format. Choose an output format and retry.")
    data = studio.probe(src,run)
    video = studio.stream(data,"video")
    audio = studio.stream(data,"audio")
    if (mode=="audio" and not audio) or (mode!="audio" and not video):
        raise ValueError("The selected track is unavailable. Refresh the media info.")
    extract = (mode=="audio" and video) or (mode=="silent" and audio)
    if mode=="audio" and video:
        ext = {"aac":"m4a","opus":"opus","vorbis":"ogg","mp3":"mp3","flac":"flac","alac":"m4a"}.get(audio.get("codec_name"),"mka")
    if float(p.get("start") or 0) or float(p.get("end") or 0):


        if mode=="audio" and ext in {"webm","weba","mka","mp4"}:
            ext = {"opus":"opus","vorbis":"ogg","aac":"m4a","mp3":"mp3","flac":"flac"}.get(audio.get("codec_name"),ext)
        if ext not in (AUDIO if mode=="audio" else VIDEO):
            raise ValueError("This source cannot be trimmed in its original format. Choose an output format.")
        out = src.parent/("output."+ext)
        render(src,out,p)
        return out
    if not extract:
        return src
    out = src.parent/("output."+ext)
    stream = "0:a:0" if mode=="audio" else "0:V:0"
    encode(["ffmpeg","-nostdin","-v","error","-protocol_whitelist","file,pipe","-i",str(src),
            "-map",stream,"-c","copy"],out,studio.seconds(data),"Extracting track without re-encoding…")
    return out


def process(p):
    action = p["action"]

    if action in {"probe","convert","studio","remove"} or (action=="preview" and p.get("remote")!="yes"):
        inputs = [p.get("source")]
        if action=="studio":
            inputs.extend(json.loads(p.get("files") or "[]"))
            if p.get("extra"):
                inputs.append(p["extra"])
        for path in inputs:
            if not path or not Path(path).is_file():
                raise ValueError("Choose a local media file. Apps, folders and missing files cannot be opened.")
    if action=="probe":
        data = json.loads(run("ffprobe","-v","error","-show_entries",
                              "format=duration:stream=codec_type,width,height,codec_name:stream_disposition=attached_pic",
                              "-of","json",p["source"]))
        streams = data.get("streams",[])
        video = next((t for t in streams if t["codec_type"]=="video" and
                      not t.get("disposition",{}).get("attached_pic")),None)
        audio = next((t for t in streams if t["codec_type"]=="audio"),None)
        if not video and not audio:
            raise ValueError("No video or audio stream found.")
        details = [f"{video['width']} × {video['height']}"] if video else []
        details.extend(t.get("codec_name","").upper() for t in (video,audio) if t)
        return emit(height=video.get("height") if video else None,details="  ·  ".join(details),duration=float(data.get("format",{}).get("duration") or 0),
                    video=bool(video),audio=bool(audio),status="")
    if action=="playlistMatches":
        import spotify
        return spotify.batch(json.loads(p["items"]),media.base(downloader()),run,emit)
    if action=="musicSearch":
        import spotify
        emit(status="Searching YouTube Music…")
        return emit(matches=spotify.matches(p["query"],media.base(downloader()),run),status="")
    if action=="metadata":
        return media.inspect(p["source"],downloader,run,emit,single=p.get("single")=="yes")
    if action=="preview":
        return media.preview(p,media.workspace(),downloader,run,emit)
    dest = Path(p["folder"])
    dest.mkdir(parents=True,exist_ok=True)
    required = int(p.get("estimate") or 0)
    if action=="download":
        p.setdefault("format","original")
        required += int(p.get("downloadBytes") or required)
    if shutil.disk_usage(dest).free < max(1024*1024,required):
        raise ValueError("Not enough free space in the destination folder.")
    stage = nullcontext(p["stage"]) if p.get("stage") else tempfile.TemporaryDirectory(dir=dest, prefix=".flux-")
    with stage as tmp:
        folder = Path(tmp)
        if action=="download":
            if not p.get("manifest"):
                def refresh(**event):
                    if "manifest" in event:
                        p["manifest"] = event["manifest"]
                    else:
                        emit(**event)
                media.inspect(p["source"],downloader,run,refresh,single=True)
            if p["mode"]=="audio" and p.get("maxAudioKbps"):
                p["track"] = media.playlist_selection(json.loads(p["manifest"]),"audio",int(p["maxAudioKbps"]))
            elif p["mode"]!="audio" and (p.get("maxHeight") or p.get("smart")=="yes"):
                limit = int(p.get("maxHeight") or 1080)
                p["height"] = str(media.playlist_selection(json.loads(p["manifest"]),p["mode"],limit))
            fmt = media.selector(p["mode"],int(p["height"]),p.get("track"))
            src, name = media.fetch(p.get("manifest"),folder,fmt,downloader,emit)
            if p.get("number"):
                name = p["number"]+" "+name
            p["height"] = "0"
            if p["format"] == "original":
                out = original_download(src,p)
                if not out.is_file() or not out.stat().st_size:
                    raise ValueError("The download is empty.")
                return save(out,dest,name)
        else:
            src = Path(p["source"])
            name = src.stem
            if not src.is_file():
                raise ValueError("Choose a local file first.")
        if action=="studio":
            out = studio.create(p,src,folder,run,emit,encode,render)
            if out.is_dir():
                if not any(out.iterdir()):
                    raise ValueError("No files were generated.")
            elif not out.is_file() or not out.stat().st_size:
                raise ValueError("No output. Check the file and selected time.")
            return save(out,dest,name+" "+p["tool"])
        ext = p["format"]
        if ext not in IMAGE | VIDEO | AUDIO.keys():
            raise ValueError("Unsupported output.")
        out = folder / ("output."+ext)
        emit(status="Removing background…" if action=="remove" else f"Creating {ext.upper()}…")
        if action=="remove":
            run(str(ROOT/"cutout"),str(src),str(out))
            name += " cutout"
        elif p["mode"]=="image":
            if p.get("cropRect"):
                cropped = folder/"crop.png"
                run(ROOT/"pictures","Crop image",cropped,p["cropRect"],"0",src)
                if ext=="png":
                    return save(cropped,dest,name)
                src = cropped
            if src.suffix.lower() in {".heic",".heif",".avif"}:
                png = folder/"decoded.png"
                try:
                    run("sips","-s","format","png",str(src),"--out",str(png))
                except ValueError:
                    run("ffmpeg","-y","-loglevel","error","-i",str(src),"-frames:v","1",str(png))
                src = png
            if ext=="heic":
                try:
                    run("sips","-s","format","heic",str(src),"--out",str(out))
                except ValueError:
                    import heic
                    heic.encode(run,src,out)
            elif ext=="webp":
                run("sips","-s","format","png",str(src),"--out",str(folder/"temp.png"))
                if studio.TOOLS:
                    sys.path.insert(0,str(studio.TOOLS/"webp/lib"))
                    from PIL import Image
                    with Image.open(folder/"temp.png") as image:
                        image.save(out,format="WEBP",quality=95)
                else:
                    run("cwebp","-quiet","-q","95",str(folder/"temp.png"),"-o",str(out))
            else:
                run("sips","-s","format","jpeg" if ext=="jpg" else ext,str(src),"--out",str(out))
        else:
            render(src,out,p)
        if not out.is_file() or not out.stat().st_size:
            raise ValueError("The output file is empty.")
        save(out,dest,name)


def save(out,dest,name):
    suffix = "" if out.is_dir() else out.suffix
    emit(status="Saving…")
    name = re.sub(r'[/ :\x00-\x1f]+',' ',name).strip(" .")[:60] or "Reelholt"
    for i in range(10000):
        target = dest / (name + (f" ({i})" if i else "") + suffix)
        try:
            publish(out,target)
        except FileExistsError:
            continue
        emit(path=str(target),progress=1)
        return
    raise ValueError("Choose a different destination.")
if __name__=="__main__":
    try:
        process(json.load(sys.stdin))
    except Exception as error:
        emit(error=str(error))
        sys.exit(1)
