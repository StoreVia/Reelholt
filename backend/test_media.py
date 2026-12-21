import base64
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import engine
import media

class PreviewTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name)
        self.src = self.folder/'clip.mp4'
        subprocess.check_call(['ffmpeg','-v','error','-f','lavfi','-i','testsrc2=size=320x240:rate=24','-f','lavfi','-i','sine','-t','2',self.src])
        self.info = dict(id='test',title='Test clip',extractor_key='Generic',extractor='generic',webpage_url='https://youtu.be/test',formats=[dict(format_id='demo',url=self.src.as_uri(),vcodec='h264',acodec='aac',ext='mp4',height=240,width=320)])

    def test_reject_non_media_paths_before_launch(self):
        app = self.folder/"Reelholt.app"
        app.mkdir()
        with patch.object(engine,"run") as run:
            for action in ("probe","preview","convert","studio","remove"):
                with self.assertRaisesRegex(ValueError, "Apps, folders"):
                    engine.process(dict(action=action,source=str(app)))
            for field in (dict(extra=str(app)),dict(files=json.dumps([str(self.src),str(app)]))):
                with self.assertRaisesRegex(ValueError,"Apps, folders"):
                    engine.process(dict(action="studio",source=str(self.src),**field))
            run.assert_not_called()

    def test_qualities(self):
        self.info['formats'] += [
            dict(url='v',height=2160,fps=60,acodec='none',vcodec='av1'),
            dict(url='v',height=2160,fps=30,acodec='none',vcodec='h264'),
            dict(url='a',abr=128,format_id='140',vcodec='none',acodec='aac',ext='m4a'),
            dict(url='d',height=720,has_drm=True)]
        meta = media.describe(self.info)
        self.assertEqual([q['id'] for q in meta['qualities']],['2160','240'])
        self.assertIn('60 fps',meta['qualities'][0]['label'])
        self.assertEqual(meta['tracks'][0]['id'],'140')
        self.assertEqual(meta['sourceAudio'],'M4A')
        self.assertEqual(meta['qualities'][1]['containers'],'MP4')
        self.assertEqual(media.selector('audio',0,'140'),'140')
        self.assertEqual(media.selector('silent',2160,None),'bv[height=2160]/b[height=2160]')

    def test_local_timeline(self):
        for kind,count in [('Video',16),('Audio',1)]:
            events = []
            media.preview(dict(kind=kind,source=str(self.src)),self.folder,None,engine.run,lambda **event:events.append(event))
            timeline = events[-1]['timeline']
            self.assertEqual(len(timeline['frames']),count)
            self.assertEqual(timeline['duration'],2)
            self.assertTrue(all(base64.b64decode(f) for f in timeline['frames']))

    def original(self,mode,**options):
        try:
            command = engine.downloader()+['--enable-file-urls']
        except ValueError:
            self.skipTest('yt-dlp missing')
        events = []
        with patch.object(engine,'downloader',return_value=command),patch.object(engine,'emit',lambda **e:events.append(e)):
            engine.process(dict(action='download',source=self.info['webpage_url'],manifest=json.dumps(self.info),
                                folder=str(self.folder),mode=mode,height='0',**options))
        return Path(events[-1]['path'])

    def test_original_passthrough_and_track_extraction(self):
        with patch.object(engine,'render',side_effect=AssertionError('unexpected conversion')):
            file = self.original('both')
            self.assertEqual(file.read_bytes(),self.src.read_bytes())
            silent = self.original('silent',format='original')
            audio = self.original('audio',format='original')
        for file,kind in [(silent,'video'),(audio,'audio')]:
            streams = engine.studio.probe(file,engine.run)['streams']
            self.assertEqual([s['codec_type'] for s in streams],[kind])
            def stream_hash(path):
                return engine.run('ffmpeg','-v','error','-i',path,'-map','0:'+kind[0]+':0','-c','copy','-f','hash','-')
            self.assertEqual(stream_hash(file),stream_hash(self.src))

    def test_original_webm_and_explicit_mp4(self):
        path = self.folder/'video.webm'
        engine.run('ffmpeg','-v','error','-i',self.src,'-c:v','libvpx-vp9','-c:a','libopus',path)
        self.info['formats'][0].update(url=path.as_uri(),ext='webm',vcodec='vp9',acodec='opus')
        with patch.object(engine,'render',side_effect=AssertionError('unexpected conversion')):
            file = self.original('both',format='original',number='03')
            self.assertEqual(file.name,'03 Test clip.webm')
            self.assertEqual(file.read_bytes(),path.read_bytes())
        converted = self.original('both',format='mp4',hardware='no')
        self.assertEqual(converted.suffix,'.mp4')
        self.assertEqual(engine.studio.stream(engine.studio.probe(converted,engine.run),'video')['codec_name'],'h264')

    def test_original_split_streams(self):
        video,audio = self.folder/'video.mp4',self.folder/'audio.m4a'
        engine.run('ffmpeg','-v','error','-i',self.src,'-an','-c','copy',video,'-vn','-c','copy',audio)
        self.info['formats'][0].update(url=video.as_uri(),acodec='none')
        self.info['formats'].append(dict(url=audio.as_uri(),ext='m4a',format_id='140',vcodec='none',acodec='aac'))
        with patch.object(engine,'render',side_effect=AssertionError('unexpected conversion')):
            file = self.original('both',format='original')
            self.assertEqual(file.suffix,'.mp4')
            self.assertEqual({s['codec_name'] for s in engine.studio.probe(file,engine.run)['streams']},{'h264','aac'})
            track = self.original('audio',format='original',track='140')
            self.assertEqual(track.read_bytes(),audio.read_bytes())

    def test_original_trim(self):
        file = self.original('both',format='original',start='0.25',end='1.25',lossless='yes',hardware='no')
        self.assertAlmostEqual(engine.studio.seconds(engine.studio.probe(file,engine.run)),1,delta=0.08)

    def test_ytdlp_preview_and_export(self):
        try:
            command = engine.downloader()+['--enable-file-urls']
        except ValueError:
            self.skipTest('yt-dlp missing')
        events = []
        emit = lambda **event:events.append(event)
        url = self.info['webpage_url']
        media.inspect(url,lambda:command,lambda *args:json.dumps(self.info),emit)
        manifest = events[-1]["manifest"]
        self.assertFalse((self.folder/"media.json").exists())
        media.preview(dict(manifest=manifest,source=url,remote='yes',kind='Video'),self.folder,lambda:command,engine.run,emit)
        self.assertEqual(len(events[-1]['timeline']['frames']),16)
        with patch.object(engine,'downloader',return_value=command),patch.object(engine,'emit',emit):
            for a,b,duration in [('0','0',2),('0.25','1.25',1)]:
                engine.process(dict(manifest=manifest,action='download',source=url,folder=str(self.folder),mode='both',format='mp4',height='240',start=a,end=b))
                self.assertTrue(any(" MB left" in event.get("status","") and event.get("progress")==1 for event in events))
                result = events[-1]['path']
                self.assertAlmostEqual(float(engine.run('ffprobe','-v','error','-show_entries','format=duration','-of','csv=p=0',result)),duration,delta=0.08)

if __name__=='__main__':
    unittest.main()
