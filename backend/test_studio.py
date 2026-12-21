import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import engine
import studio


class StudioTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.source = self.root/"test.mp4"
        self.dest = self.root/"output"
        subprocess.check_call(["ffmpeg","-v","error","-f","lavfi","-i","testsrc2=size=320x240:rate=24",
                               "-f","lavfi","-i","sine","-t","3",self.source])

    def export(self, **kwargs):
        request = dict(source=str(self.source),action="studio",folder=str(self.dest),hardware="no",mode="both",format="mp4")
        self.events = []
        with patch.object(engine,"emit",lambda **data:self.events.append(data)):
            engine.process({**request,**kwargs})
        return Path(self.events[-1]["path"])

    def test_timing_and_filters(self):
        out = self.export(action="convert",speed="1.5",crop="Vertical 9:16",flip="Vertical",normalize="yes",denoise="yes",fade="0.2")
        data = studio.probe(out,engine.run)
        self.assertAlmostEqual(studio.seconds(data),2,delta=.15)
        self.assertEqual(studio.stream(data,"video")["width"],134)
        self.assertTrue(studio.stream(data,"audio"))
        self.assertTrue(any("log" in event for event in self.events))

    def test_target_and_lossless(self):
        out = self.export(action="convert",target="0.14")
        self.assertLess(out.stat().st_size,150000)
        self.assertGreater(out.stat().st_size,95000)
        self.export(action="convert",lossless="yes",end="1.5")
        self.assertTrue(any("without re-encoding" in event.get("status","") for event in self.events))
        with self.assertRaises(ValueError):
            self.export(action="convert",target="0.001")
        self.assertEqual(len(list(self.dest.iterdir())),2)

    def test_groups(self):
        clips = sorted(self.export(tool="Split clips",interval="1.5").iterdir())
        self.assertEqual(len(clips),2)
        for op in ("Merge video","Merge audio"):
            out = self.export(tool=op,files=json.dumps(list(map(str,clips))))
            self.assertAlmostEqual(studio.seconds(studio.probe(out,engine.run)),3,delta=.15)
        self.assertTrue(self.export(tool="Extract frame",time="1.2").read_bytes().startswith(b"\x89PNG"))

    def test_tracks(self):
        srt = self.root/"test.srt"
        srt.write_text("1\n00:00:00,000 --> 00:00:01,000\nHello\n")
        muxed = self.export(tool="Embed subtitles",extra=str(srt))
        text = self.export(tool="Extract subtitles",source=str(muxed)).read_text()
        self.assertIn("Hello",text)
        tagged = self.export(tool="Edit tags",artist="Reelholt")
        self.assertIn("Reelholt",engine.run("ffprobe","-v","error","-show_format",tagged))
        out = self.export(tool="Replace audio",extra=str(tagged))
        self.assertTrue(studio.stream(studio.probe(out,engine.run),"audio"))

    def test_storage(self):
        with self.assertRaisesRegex(ValueError,"free space"):
            self.export(action="convert",estimate="999999999999999999")
        self.assertEqual(list(self.dest.iterdir()),[])

    def test_pictures(self):
        resources = Path(__file__).resolve().parents[1]/"Reelholt.app/Contents/Resources"
        if not (resources/"pictures").is_file():
            self.skipTest("Build the macOS picture helper first")
        png = str(self.export(tool="Extract frame",time="1"))
        with patch.object(studio,"__file__",str(resources/"studio.py")):
            cropped = self.export(tool="Crop image",source=png,cropRect="0.25,0.25,0.5,0.25")
            stream = studio.stream(studio.probe(cropped,engine.run),"video")
            self.assertEqual((stream["width"],stream["height"]),(160,60))
            with self.assertRaises(ValueError):
                self.export(tool="Crop image",source=png,cropRect="0.25,0.25,1,1")
            pdf = self.export(tool="Images to PDF",source=png,files=json.dumps([png,png]))
            pages = self.export(tool="PDF to images",source=str(pdf))
            self.assertEqual(len(list(pages.iterdir())),2)
            for op in ["Compress images","Strip metadata","Resize images","Color palette"]:
                output = self.export(tool=op,source=png,pixels="120")
                self.assertTrue(output.stat().st_size)
                if op=="Resize images":
                    self.assertEqual(studio.stream(studio.probe(output,engine.run),"video")["width"],120)

    def test_whisper_live_progress(self):
        tool = self.root/"whisper"
        tool.write_text(r'''#!/usr/bin/env python3
import sys
from pathlib import Path
assert sys.argv[sys.argv.index("--verbose")+1]=="False"
for row in [" 42%|####      | 58.0M/139M [00:04<00:05, 12MiB/s]",
            "100%|##########| 139M/139M [00:09<00:00, 15MiB/s]",
            "Detected language: English",
            "  0%|          | 0/12887 [00:00<?, ?frames/s]",
            " 23%|##        | 3000/12887 [00:04<00:12, 750frames/s]",
            "100%|##########| 12887/12887 [00:16<00:00, 800frames/s]"]:
    print(row,end="\r",file=sys.stderr,flush=True)
folder=Path(sys.argv[sys.argv.index("--output_dir")+1])
(folder/"track.srt").write_text("1\n00:00:00,000 --> 00:00:01,000\nHello\n")
''')
        tool.chmod(0o700)
        with patch.object(studio,"executable",return_value=str(tool)):
            path = self.export(tool="Auto subtitles")
        self.assertEqual(path.suffix,".srt")
        self.assertTrue(any("Downloading Whisper" in e.get("status","") and e["progress"]==.42 for e in self.events))
        self.assertTrue(any("0:30 of 2:08" in e.get("status","") and 0<e["progress"]<1 for e in self.events))
        self.assertEqual(self.events[-1],dict(progress=1,path=str(path)))
