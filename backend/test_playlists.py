import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import engine
import media
import spotify


class PlaylistTests(unittest.TestCase):
    def test_youtube_and_music(self):
        for host in ("www.youtube.com","music.youtube.com","youtu.be"):
            events = []
            def run(*args):
                self.assertIn("--flat-playlist",args)
                self.assertIn("--yes-playlist",args)
                self.assertNotIn("--no-playlist",args)
                self.assertNotIn("--playlist-end",args)
                return json.dumps(dict(title="Collection",entries=[
                    dict(id="abcdefghijk",title="A"),None,
                    dict(id="ABCDEFGHIJK",availability="private"),
                    dict(id="0123456789a",live_status="is_live"),
                    dict(id="123456789ab",title="B",duration=123)]))
            media.inspect(f"https://{host}/playlist?list=PL1234",lambda:["yt-dlp"],run,lambda **event:events.append(event))
            result = events[-1]["playlist"]
            self.assertEqual([song["position"] for song in result["tracks"]],[1,5])
            self.assertIn("3 unavailable",result["note"])
            domain = "music.youtube.com" if host.startswith("music.") else "www.youtube.com"
            self.assertEqual(result["tracks"][1]["url"],f"https://{domain}/watch?v=123456789ab")

    def test_watch_single_and_mix(self):
        url = "https://www.youtube.com/watch?v=abcdefghijk&list=RDabcdefghijk"
        def run(*args):
            if "--no-playlist" in args:
                return json.dumps(dict(url="audio",vcodec="none",acodec="aac",title="Audio"))
            self.assertEqual(args[args.index("--playlist-end")+1],"50")
            return json.dumps(dict(entries=[dict(id="abcdefghijk",title="Song")]))
        events = []
        for single in (True,False):
            media.inspect(url,lambda:["yt-dlp"],run,lambda **e:events.append(e),single=single)
            self.assertIn("metadata" if single else "playlist",events[-1])

    def test_empty_playlist(self):
        with self.assertRaisesRegex(ValueError,"No playable"):
            media.inspect("https://youtube.com/playlist?list=PL1",lambda:[],lambda *args:'{"entries":[]}',lambda **e:None)

    def test_spotify_batch(self):
        tracks = [dict(title="One",artist="Band",duration=200),dict(title="Two",artist="Other",duration=180)]
        events = []
        with patch.object(spotify,"listing",return_value=dict(kind="playlist",title="Mix",tracks=tracks,thumbnail="",url="link")):
            media.inspect("https://open.spotify.com/playlist/demo",None,None,lambda **e:events.append(e))
        self.assertEqual(events[-1]["playlist"]["tracks"],tracks)
        def search(query,*args):
            if query.startswith("Two"):
                raise ValueError("no results")
            return [dict(title="Cover",artist="Other",duration=180),dict(title="One",artist="Band",duration=201)]
        with patch.object(spotify,"matches",side_effect=search):
            spotify.batch([dict(index=i,**track) for i,track in enumerate(tracks)],[],None,lambda **e:events.append(e))
        choices = {e["matchIndex"]:e["matches"] for e in events if "matchIndex" in e}
        self.assertEqual(choices[0][0]["artist"],"Band")
        self.assertEqual(choices[1],[])
        self.assertEqual([e["progress"] for e in events if "progress" in e],[0,.5,1])

    def test_quality_selection_per_item(self):
        for rates, expected in [([64,128,160],"128"),([160,256],"160"),([64,96],"96")]:
            info = dict(formats=[dict(url="a",vcodec="none",abr=r,format_id=str(r)) for r in rates])
            self.assertEqual(media.playlist_selection(info,"audio",128),expected)
        self.assertIsNone(media.playlist_selection({"formats":[]},"audio",96))
        for heights,expected in [([480,720,1080],720),([360,480],480),([2160,1080],1080)]:
            info = dict(formats=[dict(url="v",height=h) for h in heights])
            self.assertEqual(media.playlist_selection(info,"both",720),expected)

    def test_explicit_mp3_bitrate_overrides_copy(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(engine,"emit"):
            src,out = Path(tmp)/"source.mp3",Path(tmp)/"output.mp3"
            engine.run("ffmpeg","-v","error","-f","lavfi","-i","sine","-t","2","-b:a","128k",src)
            engine.render(src,out,dict(action="download",mode="audio",audioKbps="256"))
            rate = engine.run("ffprobe","-v","error","-show_entries","stream=bit_rate","-of","csv=p=0",out)
            self.assertEqual(int(rate),256000)

    def test_numbered_downloads_with_fresh_manifests(self):
        try:
            cli = engine.downloader()+["--enable-file-urls"]
        except ValueError:
            self.skipTest("yt-dlp missing")
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp)/"audio.wav"
            subprocess.check_call(["ffmpeg","-v","error","-f","lavfi","-i","sine","-t","1",source])
            real_run = engine.run
            def run(*args):
                if "--dump-single-json" in args:
                    self.assertIn("--no-playlist",args)
                    return json.dumps(dict(title="Song",id="sample",extractor="generic",extractor_key="Generic",
                        webpage_url=args[-1],formats=[dict(url=source.as_uri(),ext="wav",format_id="demo",vcodec="none",acodec="pcm_s16le")]))
                return real_run(*args)
            with patch.object(engine,"downloader",return_value=cli), patch.object(engine,"run",run), patch.object(engine,"emit"):
                for number in ["02","01"]:
                    engine.process(dict(source="https://music.youtube.com/watch?v=abcdefghijk",action="download",mode="audio",
                                        format="mp3",height="0",folder=tmp,number=number))
            self.assertEqual(sorted(p.name for p in Path(tmp).glob("*.mp3")),["01 Song.mp3","02 Song.mp3"])
