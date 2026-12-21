import unittest
import tempfile
import json
import sys
import subprocess
from pathlib import Path

class MediaTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name)
        self.src = self.folder/'test.mp4'
        subprocess.check_call(['ffmpeg','-v','error','-f','lavfi','-i','testsrc2=size=640x360:rate=24','-f','lavfi','-i','sine','-t','3',self.src])

    def convert(self,source,mode,fmt):
        request=dict(action='convert',source=str(source),folder=str(self.folder),format=fmt,mode=mode,height="144",start="0.5",end="1.75")
        result=subprocess.run([sys.executable,'-I',Path(__file__).with_name('engine.py')],input=json.dumps(request),capture_output=True,text=True)
        self.assertEqual(result.returncode,0,result.stdout+result.stderr)
        return Path(json.loads(result.stdout.splitlines()[-1])['path'])

    def probe(self,file):
        return json.loads(subprocess.check_output(['ffprobe','-v','error','-show_streams','-show_format','-of','json',file]))

    def test_streams_and_trim(self):
        for mode,ext,tracks in [('silent','mp4',['video']),('both','mp4',['video','audio']),('audio','m4r',['audio'])]:
            data=self.probe(self.convert(self.src,mode,ext))
            self.assertEqual([s['codec_type'] for s in data['streams']],tracks)
            self.assertAlmostEqual(float(data['format']['duration']),1.25,delta=0.08)
            if mode!='audio':
                self.assertEqual(data['streams'][0]['height'],144)
            else:
                self.assertEqual(data['streams'][0]['codec_name'],'aac')
        self.assertAlmostEqual(float(self.probe(self.src)['format']['duration']),3,delta=0.08)

    def test_heic_round_trip(self):
        png=self.src.with_suffix('.png')
        subprocess.check_call(['ffmpeg','-v','error','-i',self.src,'-frames:v','1',png])
        heic=self.convert(png,'image','heic')
        result=self.convert(heic,'image','png')
        self.assertNotEqual(result,png)
        self.assertEqual(self.probe(result)['streams'][0]['width'],640)

if __name__=='__main__':
    unittest.main()
