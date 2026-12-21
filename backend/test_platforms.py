import json
import unittest

import media


class PlatformTests(unittest.TestCase):
    def test_sites(self):
        samples = {
            "YouTube":["youtu.be","music.youtube.com"],"Instagram":["instagram.com"],
            "Facebook":["fb.watch"],"X":["twitter.com","x.com"],
            "Reddit":["www.reddit.com","v.redd.it","redd.it"],
            "Pinterest":["www.pinterest.com","pin.it","in.pinterest.com","pinterest.co.uk"],
            "SoundCloud":["on.soundcloud.com","soundcloud.com"],
            "Twitch":["clips.twitch.tv","www.twitch.tv"],
            "Vimeo":["player.vimeo.com","vimeo.com"],"Snapchat":["www.snapchat.com"],
            "LinkedIn":["www.linkedin.com","lnkd.in"],"Spotify":["open.spotify.com","spotify.link"]
        }
        self.assertEqual(set(media.HOSTS.values()),set(samples))
        for site,hosts in samples.items():
            for host in hosts:
                self.assertEqual(media.platform(f"https://{host}/post"),site)
        for url in ("https://notreddit.com","https://vimeo.com.example.org","https://spotify.com",
                    "file://reddit.com/test","https://reddit.com@vimeo.com"):
            self.assertIsNone(media.platform(url))

    def test_soundcloud_audio(self):
        events = []
        info = dict(title="Song",formats=[dict(url="demo",format_id="audio",ext="mp3",abr=128)])
        media.inspect("https://soundcloud.com/artist/track",lambda:[],lambda *args:json.dumps(info),
                      lambda **e:events.append(e))
        self.assertFalse(events[-1]["metadata"]["video"])
        self.assertTrue(events[-1]["metadata"]["audio"])
        self.assertEqual(events[-1]["metadata"]["tracks"][0]["id"],"audio")

    def test_twitch_live(self):
        with self.assertRaisesRegex(ValueError,"live stream"):
            media.inspect("https://twitch.tv/test",lambda:[],lambda *args:'{"is_live":true}',lambda **e:None)
