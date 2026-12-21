import fcntl
import json
import os
from pathlib import Path
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent
CACHE = Path.home() / "Library/Caches/local.flux.media"


def event(**data):
    try:
        os.write(1, json.dumps(data).encode() + b"\n")
    except BrokenPipeError:
        pass


def signal_group(worker,sig):

    for attempt in range(20):
        try:
            os.killpg(worker.pid,sig)
            return True
        except ProcessLookupError:
            return False
        except PermissionError:
            worker.poll()
            if attempt==19:
                raise
            time.sleep(.025)


def stop_group(worker):
    if not signal_group(worker,signal.SIGTERM):
        worker.wait()
        return
    signal_group(worker,signal.SIGCONT)
    for attempt in range(40):
        worker.poll()
        if not signal_group(worker,0):
            break
        if attempt==19:
            signal_group(worker,signal.SIGKILL)
        time.sleep(.04)
    worker.wait()


def session():
    CACHE.mkdir(mode=0o700, parents=True, exist_ok=True)

    lock = (CACHE / "sessions.lock").open("a")
    with lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        for old in CACHE.glob("run-*"):
            if old.is_symlink() or not old.is_dir():
                continue
            try:
                with (old / "active").open("a") as handle:
                    fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    shutil.rmtree(old)
            except OSError:
                continue
        root = Path(tempfile.mkdtemp(dir=CACHE, prefix="run-"))
        active = (root / "active").open("a")
        fcntl.flock(active, fcntl.LOCK_EX)
        return root, active


def serve():
    root, active = session()
    worker = stage = None
    pending = b""
    try:
        while True:
            if worker and worker.poll() is not None:
                if not getattr(worker,"cancelled",False):
                    stop_group(worker)
                if stage:
                    shutil.rmtree(stage)
                    stage = None
                if worker.returncode and request["action"] == "preview":
                    shutil.rmtree(root/"preview", ignore_errors=True)
                event(done=True, failed=worker.returncode != 0)
                worker = None
            if not select.select([0], [], [], 0.08 if worker else None)[0]:
                continue
            block = os.read(0, 65536)
            if not block:
                break
            pending += block
            while b"\n" in pending:
                line, pending = pending.split(b"\n", 1)
                message = json.loads(line)
                control = message["action"]
                if control in ("pause","resume","cancel"):
                    if worker:
                        if control=="cancel":
                            stop_group(worker)
                            worker.cancelled = True
                        else:
                            signal_group(worker,signal.SIGSTOP if control=="pause" else signal.SIGCONT)
                    continue
                request = message
                if worker:
                    raise RuntimeError("Concurrent job")
                if request["action"] in ("clear","preview"):
                    shutil.rmtree(root/"preview", ignore_errors=True)
                if request["action"] == "clear":
                    continue
                try:
                    if "folder" in request:
                        dest = Path(request["folder"])
                        dest.mkdir(parents=True, exist_ok=True)

                        base = root if dest.stat().st_dev == root.stat().st_dev else dest
                        stage = Path(tempfile.mkdtemp(dir=base, prefix=".flux-"))
                        request["stage"] = str(stage)
                    worker = subprocess.Popen(
                        [sys.executable, "-I", "-B", ROOT/"engine.py"],
                        stdin=subprocess.PIPE, preexec_fn=os.setpgrp,
                        env=dict(os.environ, FLUX_UPSCALER=request.get("upscaler",os.getenv("FLUX_UPSCALER","")), OMP_NUM_THREADS=request.get("threads") or "4", FLUX_SESSION=str(root), TMPDIR=str(stage or root)))
                    worker.stdin.write(json.dumps(request).encode())
                    worker.stdin.close()
                except OSError as exc:
                    if worker:
                        stop_group(worker)
                        worker = None
                    if stage:
                        shutil.rmtree(stage)
                        stage = None
                    event(error=str(exc), done=True, failed=True)
    finally:
        event(step=1)
        if worker:
            stop_group(worker)
        event(step=2)
        if stage:
            shutil.rmtree(stage)
        shutil.rmtree(root)
        active.close()
        event(step=3)


if __name__ == "__main__":
    serve()
