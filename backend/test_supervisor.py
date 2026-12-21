import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import unittest


class LifecycleTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.src = self.home / "input.mp4"
        self.dest = self.home / "exports"
        self.cache = self.home / "Library/Caches/local.flux.media"
        subprocess.check_call(["ffmpeg","-v","error","-f","lavfi","-i",
                               "testsrc2=size=320x240:rate=24","-t","2",self.src])
        env = dict(os.environ, HOME=str(self.home), PATH=str(self.home)+":"+os.environ["PATH"])
        self.proc = subprocess.Popen([sys.executable,"-I",Path(__file__).with_name("supervisor.py")],
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env, text=True)
        self.addCleanup(self.close)

    def close(self):
        self.proc.stdin.close()
        self.proc.wait(timeout=6)
        self.proc.stdout.close()

    def send(self, **args):
        self.proc.stdin.write(json.dumps(dict(source=str(self.src), **args))+"\n")
        self.proc.stdin.flush()

    def events(self):
        result = []
        for row in self.proc.stdout:
            result.append(json.loads(row))
            if result[-1].get("done"):
                break
        return result

    def test_session(self):
        self.send(action="probe")
        self.assertEqual(self.events()[0]["duration"],2)
        self.send(action="preview",kind="Video")
        events = self.events()
        self.assertEqual(len(events[-2]["timeline"]["frames"]),16)
        self.assertEqual([e["progress"] for e in events if "progress" in e], [i/16 for i in range(1,17)])
        self.assertFalse(list(self.cache.rglob("*.jpg")))
        self.send(action="convert",folder=str(self.dest),mode="audio",format="mp3")
        self.assertTrue(self.events()[-1]["failed"])
        self.assertFalse(list(self.dest.iterdir()))
        self.assertFalse(list(self.cache.rglob(".flux-*")))
        for i in range(2):
            self.send(action="convert",folder=str(self.dest),mode="silent",format="mp4",start="0.5",end="1.5")
            events = self.events()
            self.assertFalse(events[-1]["failed"],events)
            self.assertTrue(any(0 < e.get("progress",0) < 1 for e in events))
            self.assertEqual(len(list(self.dest.iterdir())),i+1)
        self.proc.stdin.close()
        self.assertEqual([e["step"] for e in self.events()],[1,2,3])
        self.close()
        self.assertFalse(list(self.cache.glob("run-*")))
        self.assertTrue(self.src.exists())

    def test_lost_app_during_encode(self):
        wrapper = self.home / "ffmpeg"
        wrapper.write_text('#!/bin/sh\necho $$ > "$HOME/pid"\nexec '+shutil.which("ffmpeg")+
                           ' -v error -re -f lavfi -i sine -t 30 -f null -\n')
        wrapper.chmod(0o700)
        self.send(action="convert",folder=str(self.dest),mode="silent",format="webm")
        pidfile = self.home/"pid"
        for _ in range(100):
            if pidfile.exists() and pidfile.stat().st_size:
                break
            time.sleep(.04)
        pid = int(pidfile.read_text())
        os.kill(pid,0)
        self.proc.stdout.close()
        self.close()
        self.assertEqual(self.proc.returncode,0)
        self.assertFalse(list(self.cache.glob("run-*")))
        self.assertFalse(list(self.dest.iterdir()))
        with self.assertRaises(ProcessLookupError):
            os.kill(pid,0)
