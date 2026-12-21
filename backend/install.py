import base64
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import zipfile
from urllib.parse import urlsplit


def check(*args):
    proc = subprocess.run(args,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,errors="replace")
    if proc.returncode:
        raise ValueError(proc.stdout.strip()[-500:] or f"Test failed for {args[0]}")
    return proc.stdout.strip()


def pip(target,*packages):
    print("Downloading packages and dependencies…")
    subprocess.run([sys.executable,"-I","-B","-m","pip","--isolated","--disable-pip-version-check",
                    "install","--no-cache-dir","--no-compile","--progress-bar","off","--prefer-binary",
                    "--index-url","https://pypi.org/simple","--target",str(target),*packages],check=True)
    print("Testing installed files…")


def download(url,path):
    subprocess.run(["/usr/bin/curl","-q","--fail","--location","--proto","=https","--proto-redir","=https",
                    "--retry","2","--connect-timeout","20","--max-time","1200","--progress-bar",
                    "-o",str(path),url],check=True)


def aria(stage,out,arch):
    cpu = "arm64" if arch=="arm64" else "x64"
    name = f"@leisureyu/dsh-aria2-darwin-{cpu}"
    print("Checking the aria2 binary for this Mac…")
    download("https://registry.npmjs.org/"+name.replace("/","%2f")+"/latest",stage/"info.json")
    info = json.loads((stage/"info.json").read_bytes())
    archive = stage/"aria.tgz"
    dist = info["dist"]
    url = urlsplit(dist["tarball"])
    if info["name"]!=name or url.scheme!="https" or url.hostname!="registry.npmjs.org":
        raise ValueError("Unexpected aria2 package source.")
    download(dist["tarball"],archive)
    checksum = base64.b64encode(hashlib.sha512(archive.read_bytes()).digest()).decode()
    if dist.get("integrity")!="sha512-"+checksum:
        raise ValueError("aria2 integrity check failed.")
    binary = out/"bin/aria2c"
    with tarfile.open(archive,"r:gz") as bundle:
        member = next((m for m in bundle if m.isfile() and Path(m.name).name=="aria2c"),None)
        if not member:
            raise ValueError("The downloaded package contains no aria2c executable.")
        with bundle.extractfile(member) as data,binary.open("wb") as dest:
            shutil.copyfileobj(data,dest)
    binary.chmod(0o755)
    return check(binary,"--version").splitlines()[0].removeprefix("aria2 version ")


def upscale(stage,out):
    print("Downloading Real-ESRGAN and its image models…")
    archive = stage/"upscale.zip"
    download("https://github.com/xinntao/Real-ESRGAN/releases/download/v0.2.5.0/realesrgan-ncnn-vulkan-20220424-macos.zip",archive)
    binary = "realesrgan-ncnn-vulkan"
    with zipfile.ZipFile(archive) as bundle:
        for item in bundle.infolist():
            path = Path(item.filename)
            if item.is_dir() or "__MACOSX" in path.parts:
                continue
            if path.name==binary or path.suffix==".dylib":
                dest = out/path.name
            elif path.parent.name=="models" and path.name in ("realesrgan-x4plus.param","realesrgan-x4plus.bin"):
                dest = out/"models"/path.name
            else:
                continue
            dest.parent.mkdir(exist_ok=True)
            with bundle.open(item) as data,dest.open("wb") as file:
                shutil.copyfileobj(data,file)
    (out/binary).chmod(0o755)
    for ext in ("param","bin"):
        if not (out/"models"/("realesrgan-x4plus."+ext)).stat().st_size:
            raise ValueError("Missing upscaler model.")

    probe = subprocess.run([out/binary,"-h"],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=30)
    if b"usage" not in probe.stdout.lower():
        raise ValueError("The Real-ESRGAN executable could not run on this Mac.")
    return "0.2.5.0"


def verify_demucs(libs,stage):


    print("Checking Demucs and testing audio output…")
    return check(sys.executable,"-I","-B","-c","""
import sys, wave
from importlib.metadata import version
sys.path.insert(0,sys.argv[1])
import numpy as np
import torch
from demucs.separate import main
from demucs.audio import save_audio
samples = torch.from_numpy(np.zeros((2, 256), dtype=np.float32))
save_audio(samples, sys.argv[2], samplerate=44100)
with wave.open(sys.argv[2], "rb") as output:
    if (output.getnchannels(), output.getnframes()) != (2, 256):
        raise ValueError("Demucs could not write stereo audio.")
print(version("demucs"))
""",libs,stage/"demucs-check.wav").splitlines()[-1]


def install(name,stage,arch):
    out = stage/"package"
    (out/"bin").mkdir()
    if name=="aria2":
        return aria(stage,out,arch)
    if name=="upscale":
        return upscale(stage,out)
    if name=="ffmpeg":
        libs = stage/"payload"
        pip(libs,"--only-binary=:all:","portable-ffmpeg-full==0.5.0")
        sys.path.insert(0,str(libs))
        from portable_ffmpeg import get_ffmpeg
        for file,tool in zip(get_ffmpeg(),["ffmpeg","ffprobe"]):
            binary = out/"bin"/tool
            shutil.copyfile(file,binary)
            binary.chmod(0o755)
            check(binary,"-version")
        version = check(out/"bin/ffmpeg","-version").splitlines()[0].split()[2]
        check(out/"bin/ffprobe","-version")
        return version
    packages = {"downloader":("yt-dlp[default]","yt_dlp","yt-dlp"),
                "webp":("Pillow","PIL.Image","Pillow"),
                "whisper":("openai-whisper","whisper","openai-whisper"),
                "demucs":("demucs","demucs.separate","demucs")}
    requirement,entry,dist = packages[name]
    libs = out/"lib"
    extras = []
    if name=="demucs":

        numpy = "numpy>=1.26.4,<2" if arch=="x86_64" else "numpy>=1.26.4,<3"
        extras = [numpy,"torch<2.9","torchaudio<2.9"]
    pip(libs,requirement,*extras)
    if name=="demucs":
        return verify_demucs(libs,stage)
    code = "import sys; sys.path.insert(0,sys.argv[1]); import "+entry+"; from importlib.metadata import version; print(version(sys.argv[2]))"
    version = check(sys.executable,"-I","-B","-c",code,libs,dist).splitlines()[-1]
    if name=="webp":
        check(sys.executable,"-I","-B","-c","import sys; sys.path.insert(0,sys.argv[1]); from PIL import features; assert features.check('webp')",libs)
    if name=="downloader":
        check(sys.executable,"-I","-B","-c","import sys; sys.path.insert(0,sys.argv[1]); import yt_dlp_ejs, certifi",libs)
    return version


if __name__=="__main__":
    _,name,folder,arch = sys.argv
    try:
        stage = Path(folder)
        version = install(name,stage,arch)
        (stage/"package/version").write_text(version+"\n")
    except subprocess.CalledProcessError:

        sys.exit(1)
    except Exception as error:
        print(str(error))
        sys.exit(1)
