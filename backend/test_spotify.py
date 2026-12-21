import json
import unittest
from unittest.mock import patch

import media
import spotify

ID = "0123456789abcdefghijAB"
LINK = "https://open.spotify.com/track/"+ID


def embed(**fields):
    data = {"props":{"pageProps":{"state":{"data":{"entity":fields}}}}}
    return "",'<script id="__NEXT_DATA__" type="application/json">'+json.dumps(data)+'</script>'


class SpotifyTests(unittest.TestCase):
    def test_track_listing_does_not_invoke_downloader(self):
        events = []
        response = embed(name="One",artists=[dict(name="Band")],duration=180000,coverArt=dict(sources=[dict(url="cover")]))
        with patch.object(spotify,"read",return_value=response):
            media.inspect(LINK+"?si=abc",None,None,lambda **event:events.append(event))
        listing = events[-1]["spotify"]
        self.assertEqual(listing["tracks"],[dict(title="One",artist="Band",duration=180)])
        self.assertEqual(listing["url"],LINK)
        self.assertNotIn("manifest",events[-1])

    def test_public_collections(self):
        for kind in ["playlist","album"]:
            response = embed(title="Collection",trackList=[dict(title="Song",subtitle="Singer",duration=12000)],visualIdentity=dict(image=[dict(url="art")]))
            with patch.object(spotify,"read",return_value=response):
                listing = spotify.listing("https://open.spotify.com/intl-en/"+kind+"/"+ID)
            self.assertEqual(listing["tracks"][0]["artist"],"Singer")
            self.assertEqual(listing["thumbnail"],"art")

    def test_fallback(self):
        with patch.object(spotify,"read",side_effect=[("",""),("",'{"title":"Playlist"}')]):
            listing = spotify.listing(LINK.replace("track","playlist"))
        self.assertEqual(listing["tracks"],[])
        self.assertEqual(listing["title"],"Playlist")

    def test_invalid_link(self):
        for link in [LINK.replace("track","episode"),LINK.replace(".com",".com.example"),LINK+"x"]:
            with self.assertRaises(ValueError):
                spotify.listing(link)

    def test_music_matches(self):
        def search(*args):
            self.assertEqual(args[-1],"https://music.youtube.com/search?q=One+%26+Two#songs")
            return json.dumps({"entries":[None,{"id":"bad"},{"id":"abcdef01234","title":"One","artist":"Two","duration":150}]})
        result = spotify.matches("One & Two",["yt-dlp"],search)
        self.assertEqual(result,[dict(title="One",artist="Two",url="https://music.youtube.com/watch?v=abcdef01234",duration=150)])
