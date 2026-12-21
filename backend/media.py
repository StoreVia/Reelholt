import base64
import json
import re
import shutil
import subprocess
import os
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
from urllib.parse import urlsplit, parse_qs

PLATFORMS = json.loads(Path(__file__).with_name("platforms.json").read_text())
HOSTS = {domain:site["name"] for site in PLATFORMS for domain in site["hosts"]}


def platform(url):
    try:
        parts = urlsplit(url)
        host = (parts.hostname or "").lower()
        if parts.scheme not in ("http","https") or parts.username is not None:
            return None
        return next((name for domain,name in HOSTS.items()
                     if host==domain or host.endswith("."+domain)),None)
    except ValueError:
        return None


def workspace():
    root = Path(os.environ["FLUX_SESSION"]) / "preview"
    root.mkdir(mode=0o700, exist_ok=True)
    return root

def base(cmd):
    return cmd+["--no-cache-dir","--ignore-config","--no-playlist","--no-colors","--socket-timeout","15"]+(
        ["--js-runtimes","node"] if shutil.which("node") else [])

def describe(info):
    streams = [f for f in info.get("formats") or [info] if not f.get("has_drm")
               and f.get("url") and f.get("ext")!="mhtml"]
    video = [f for f in streams if f.get("vcodec")!="none"]
    audio = [f for f in streams if f.get("acodec")!="none"]
    if not video and not audio:
        raise ValueError("No playable formats found for this post.")
    resolutions = {}
    for f in video:
        h = f.get("height")
        if not h:
            continue
        fps = f.get("fps") or 0
        w = f.get("width") or 0
        label = f"{int(h)}p" if w>=h or not w else f"{int(w)} × {int(h)}"
        if fps>30:
            label += f" · {round(fps)} fps"
        if h not in resolutions or resolutions[h][0]<fps:
            resolutions[h] = (fps,label)
    def extensions(entries):
        return " / ".join(sorted({f["ext"].upper() for f in entries if f.get("ext")}))
    tracks = {}
    for f in audio:
        if f.get("vcodec")=="none" and f.get("abr") and f.get("format_id"):
            tracks[str(f["format_id"])] = f'{round(f["abr"])} kbps · {f.get("ext","").upper()}'
    size = max([int(f.get("filesize") or f.get("filesize_approx") or 0) for f in streams]+[0])
    return dict(bytes=size,title=info.get("title") or "Untitled",creator=info.get("uploader") or info.get("channel") or info.get("extractor_key") or "",
                duration=info.get("duration") or 0, thumbnail=info.get("thumbnail") or "",
                video=bool(video),audio=bool(audio),
                sourceVideo=extensions(video),sourceAudio=extensions([f for f in audio if f.get("vcodec")=="none"] or audio),
                qualities=[dict(id=str(int(h)),label=resolutions[h][1],containers=extensions(f for f in video if f.get("height")==h)) for h in sorted(resolutions,reverse=True)],
                tracks=[dict(id=k,label=v) for k,v in reversed(list(tracks.items()))])

def youtube_playlist(url,command,run,emit):
    parts = urlsplit(url)
    key = parse_qs(parts.query).get("list",[""])[0]
    if not re.fullmatch(r"[A-Za-z0-9_-]+",key):
        raise ValueError("Paste a YouTube playlist link containing a list ID.")
    music = parts.hostname=="music.youtube.com"
    site = "YouTube Music" if music else "YouTube"
    origin = "https://music.youtube.com" if music else "https://www.youtube.com"

    args = [arg for arg in base(command()) if arg!="--no-playlist"]
    args += ["--yes-playlist","--flat-playlist","--ignore-errors","--dump-single-json"]
    mix = key.startswith("RD")
    if mix:
        args += ["--playlist-end","50"]
    emit(status=f"Reading {site} playlist…")
    info = json.loads(run(*args,"--",url))
    rows = info.get("entries") or []
    tracks = []
    for i,item in enumerate(rows,1):
        if not item or not re.fullmatch(r"[A-Za-z0-9_-]{11}",item.get("id") or ""):
            continue
        if (item.get("availability") in ("private","needs_auth","premium_only","subscriber_only")
                or item.get("live_status") in ("is_live","is_upcoming")
                or item.get("title") in ("[Deleted video]","[Private video]")):
            continue
        tracks.append(dict(title=item.get("title") or f"Item {i}",
                           artist=item.get("artist") or item.get("uploader") or item.get("channel") or "",
                           duration=item.get("duration") or 0,position=item.get("playlist_index") or i,
                           url=origin+"/watch?v="+item["id"]))
    if not tracks:
        raise ValueError("No playable entries found. Check that the playlist is public.")
    note = "Showing up to 50 entries from this generated mix." if mix else ""
    if len(rows)>len(tracks):
        note += f" {len(rows)-len(tracks)} unavailable entries skipped."
    emit(playlist=dict(title=info.get("title") or site+" playlist",site=site,tracks=tracks,note=note.strip()),status="")


def inspect(url,command,run,emit,single=False):
    site = platform(url)
    if not site:
        raise ValueError("Paste a link from a supported platform. Open Supported sites for the list.")
    if site=="YouTube" and not single and "list" in parse_qs(urlsplit(url).query):
        return youtube_playlist(url,command,run,emit)
    if site=="Spotify":
        import spotify
        emit(status="Reading Spotify listing…")
        listing = spotify.listing(url)
        if listing["kind"] in ("album","playlist") and listing["tracks"]:
            return emit(playlist=dict(title=listing["title"],site="Spotify",tracks=listing["tracks"],
                        thumbnail=listing["thumbnail"],url=listing["url"],
                        note="Only tracks listed in Spotify’s public embed are available."),status="")
        return emit(spotify=listing,status="")
    emit(status=f"Reading {site} media information…")
    info = json.loads(run(*base(command()),"--dump-single-json","--playlist-end","1","--",url))
    if info.get("entries") is not None:
        info = next((entry for entry in info["entries"] if entry),{})
    if info.get("is_live"):
        raise ValueError("Choose a recorded video instead of a live stream.")
    if site=="SoundCloud":
        for track in info.get("formats") or [info]:
            track["vcodec"] = "none"
    meta = describe(info)
    for key in ("requested_downloads","requested_formats"):
        info.pop(key,None)
    emit(metadata=meta, manifest=json.dumps(info),status="")

def playlist_selection(info, mode, limit):
    if mode != "audio":
        heights = [int(q["id"]) for q in describe(info)["qualities"]]
        return next((h for h in heights if h <= limit), min(heights, default=0))
    candidates = []
    for f in info.get("formats") or []:
        if (not f.get("url") or f.get("has_drm") or f.get("vcodec") != "none"
                or f.get("acodec") == "none" or not f.get("format_id")):
            continue
        rate = f.get("abr") or f.get("tbr") or 0
        track = str(f["format_id"])
        if rate > 0 and re.fullmatch(r"[A-Za-z0-9_.-]+",track):
            candidates.append((rate,track))
    if not candidates:
        return None

    return max(reversed(candidates),key=lambda item: item[0] if item[0] <= limit else -item[0])[1]


def selector(mode,height,track):
    if mode=="audio":
        return track if track and re.fullmatch(r"[A-Za-z0-9_.-]+",track) else "ba/b"
    limit = f"[height={height}]" if height else ""
    if mode=="silent":
        return f"bv{limit}/b{limit}"
    return f"bv{limit}+ba/b{limit}"

def fetch(manifest,dest,fmt,command,emit,preview=False):
    if not manifest:
        raise ValueError("Fetch the link again to refresh available formats.")
    title = json.loads(manifest).get("title") or "Download"
    label = "Getting preview" if preview else "Downloading"
    emit(status=label+"…")
    cmd = base(command())+["--no-simulate","--newline","--progress","--progress-delta","0.3",
        "--progress-template","download:Reelholt %(progress.downloaded_bytes)s|%(progress.total_bytes,total_bytes_estimate)s|%(progress._speed_str)s|%(progress._eta_str)s",
        "--print","after_move:Saved %(filepath)s","-f",fmt,
        *(["--merge-output-format","mp4"] if preview else []),
        "-o",str(dest/"source.%(ext)s"),"--load-info-json","-"]
    parallel = ["-N","16","--abort-on-unavailable-fragments"]
    if shutil.which("aria2c"):
        parallel += ["--downloader","http,https:aria2c","--downloader-args",
                     "aria2c:-x 16 -s 16 -k 1M --file-allocation=none --max-tries=3 --retry-wait=1 --summary-interval=1"]
    for options in (parallel,["-N","1","--abort-on-unavailable-fragments"]):
        saved = None
        error = ""
        with subprocess.Popen(cmd+options,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,errors="replace") as process:
            process.stdin.write(manifest)
            process.stdin.close()
            for row in process.stdout:
                row = row.strip()
                if row.startswith("Saved "):
                    saved = Path(row[6:])
                elif row.startswith("Reelholt "):
                    parts = row.removeprefix("Reelholt ").split("|")
                    if len(parts)==4:
                        done,total,speed,eta = parts
                        done = int(done) if done.isdigit() else 0
                        total = int(total) if total.isdigit() else 0
                        stats = f"{done/1e6:.1f} MB"
                        if total:
                            stats += f" · {max(0,total-done)/1e6:.1f} MB left"
                        emit(status=f"{label} · {stats} · {speed} · ETA {eta}",progress=done/total if total else None)
                elif "ERROR:" in row:
                    error = row
                elif "DL:" in row:
                    speed = re.search(r"DL:([^ ]+)",row)
                    if speed:
                        percent = re.search(r"([0-9.]+)%",row)
                        stats = re.search(r"([0-9.]+)([KMGT]?i?B)/([0-9.]+)([KMGT]?i?B)",row)
                        eta = re.search(r"ETA:([^ ]+)",row)
                        summary = label
                        if stats:
                            def mb(value,unit):
                                return float(value)*1024**("BKMGT".index(unit[0]))/1e6
                            done,total = mb(stats[1],stats[2]),mb(stats[3],stats[4])
                            summary += f" · {done:.1f} MB · {max(0,total-done):.1f} MB left"
                        emit(status=summary+" · "+speed[1]+"/s"+(" · ETA "+eta[1] if eta else ""),progress=float(percent[1])/100 if percent else None)
            if process.wait()==0 and saved and saved.is_file():
                return saved,title
        if options is parallel:
            emit(status="Retrying with a single connection…")
            for partial in dest.glob("source.*"):
                if partial.is_file():
                    partial.unlink()
    raise ValueError((error or "Download failed. Refresh the link and retry.")[-500:])

def preview(p,folder,command,run,emit):
    src = Path(p["source"])
    if p.get("remote")=="yes":
        fmt = "ba/b" if p["kind"]=="Audio" else "b[height<=360][ext=mp4]/bv[height<=360][ext=mp4]+ba[ext=m4a]/b[height<=480]/w/wv"
        local = folder/"preview"
        local.mkdir(exist_ok=True)
        src,_ = fetch(p.get("manifest"),local,fmt,command,emit,True)
    emit(status="Reading duration…")
    seconds = float(run("ffprobe","-v","error","-show_entries","format=duration","-of","csv=p=0",str(src)))
    if not 0 < seconds < 1e8:
        raise ValueError("Unable to read media duration.")
    emit(status="Drawing waveform…" if p["kind"]=="Audio" else "Building timeline…",duration=seconds)
    cmd = ["ffmpeg","-y","-nostdin","-loglevel","error","-threads","2"]
    if p["kind"]=="Audio":
        wave = folder/"wave.png"
        run(*cmd,"-i",str(src),"-filter_complex","aformat=channel_layouts=mono,aresample=8000,showwavespic=s=1400x144:colors=0xB9ADFF:scale=sqrt","-frames:v","1",str(wave))
        frames = [str(wave)]
    else:
        def frame(i):
            path = folder/f"frame-{i}.jpg"
            run(*cmd,"-ss",str(seconds*(i+0.25)/16),"-i",str(src),"-map","0:V:0","-frames:v","1",
                "-vf","scale=384:216:force_original_aspect_ratio=decrease","-q:v","3",str(path))
            return str(path) if path.exists() else None
        with ThreadPoolExecutor(max_workers=4) as pool:
            frames = [None]*16
            pending = {pool.submit(frame,i):i for i in range(16)}
            for count,future in enumerate(as_completed(pending),1):
                frames[pending[future]] = future.result()
                emit(progress=count/16)
        if not any(frames):
            raise ValueError("No preview frames available.")
        for i,path in enumerate(frames):
            if not path:
                frames[i] = frames[i-1] or next(f for f in frames if f)
    images = [base64.b64encode(Path(path).read_bytes()).decode("ascii") for path in frames]
    for path in set(frames):
        Path(path).unlink()
    emit(timeline=dict(duration=seconds,frames=images,source=str(src)),status="")
