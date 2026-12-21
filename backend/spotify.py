import json
from concurrent.futures import ThreadPoolExecutor, as_completed
from difflib import SequenceMatcher
import re
from urllib.parse import urlsplit, urlencode
from urllib.request import build_opener, HTTPRedirectHandler, Request


class SpotifyRedirects(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        parts = urlsplit(newurl)
        if parts.scheme != "https" or parts.hostname not in ("open.spotify.com","spotify.link","spotify.app.link","spotifylinks.app.link"):
            raise ValueError("Paste the full open.spotify.com link from Share.")
        return super().redirect_request(req,fp,code,msg,headers,newurl)


def read(url):
    request = Request(url,headers={"User-Agent":"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/17.0 Safari/605.1.15"})
    with build_opener(SpotifyRedirects()).open(request,timeout=15) as response:
        return response.geturl(),response.read(5_000_000).decode("utf-8","replace")


def listing(url):
    parts = urlsplit(url)
    if parts.hostname in ("spotify.link","spotify.app.link","spotifylinks.app.link"):
        if not re.fullmatch(r"/[A-Za-z0-9_-]+/?",parts.path):
            raise ValueError("Paste a full Spotify share link.")
        parts = urlsplit(read("https://"+parts.hostname+parts.path)[0])
    match = re.fullmatch(r"/(?:intl-[a-zA-Z-]+/)?(?:embed/)?(track|album|playlist)/([A-Za-z0-9]{22})/?",parts.path)
    if parts.hostname!="open.spotify.com" or not match:
        raise ValueError("Paste a Spotify track, album or playlist link from Share.")
    kind,identifier = match.groups()
    path = f"{kind}/{identifier}"
    canonical = "https://open.spotify.com/"+path
    entity = {}

    try:
        _,html = read("https://open.spotify.com/embed/"+path)
        payload = re.search(r'<script[^>]*id="__NEXT_DATA__"[^>]*>(.*?)</script>',html,re.S)
        if payload:
            entity = json.loads(payload[1])["props"]["pageProps"]["state"]["data"]["entity"] or {}
    except (KeyError,ValueError,TypeError,OSError):
        pass
    cover = (entity.get("coverArt") or {}).get("sources") or (entity.get("visualIdentity") or {}).get("image") or []
    image = next((x.get("url") for x in cover if isinstance(x,dict) and x.get("url")),"")
    title = entity.get("title") or entity.get("name")
    if not title or not image:
        try:
            _,raw = read("https://open.spotify.com/oembed?"+urlencode({"url":canonical}))
            card = json.loads(raw)
            title = title or card.get("title")
            image = image or card.get("thumbnail_url","")
        except (OSError,ValueError):
            pass
    if not title:
        raise ValueError("Spotify could not load this listing. Check that the link is public.")
    rows = [entity or {"title":title}] if kind=="track" else entity.get("trackList") or []
    tracks = []
    for position,row in enumerate(rows,1):
        if not isinstance(row,dict):
            continue
        name = row.get("title") or row.get("name")
        if not name:
            continue
        artist = ", ".join(a["name"] for a in row.get("artists") or [] if a.get("name")) or row.get("subtitle") or ""
        tracks.append(dict(title=name,artist=artist,duration=float(row.get("duration") or 0)/1000))
        if kind!="track":
            tracks[-1]["position"] = position
    return dict(title=title,kind=kind,url=canonical,thumbnail=image or "",tracks=tracks)


def matches(query,command,run):
    query = query.strip()[:300]
    if not query:
        raise ValueError("Enter a song title and artist.")
    url = "https://music.youtube.com/search?"+urlencode({"q":query})+"#songs"
    raw = run(*command,"--flat-playlist","--playlist-end","5","--dump-single-json","--",url)
    results = []
    for item in json.loads(raw).get("entries") or []:
        if not item or not re.fullmatch(r"[A-Za-z0-9_-]{11}",item.get("id") or ""):
            continue
        results.append(dict(title=item.get("title") or "Untitled",artist=item.get("artist") or item.get("uploader") or item.get("channel") or "",
                            duration=item.get("duration") or 0,url="https://music.youtube.com/watch?v="+item["id"]))
    if not results:
        raise ValueError("No YouTube Music matches found. Try another title or artist.")
    return results


def batch(items,command,run,emit):
    def similarity(a,b):
        return SequenceMatcher(None,a.casefold().strip(),b.casefold().strip()).ratio()

    def search(item):
        def score(song):
            value = similarity(item["title"],song["title"])
            if item.get("artist"):
                value += .65*similarity(item["artist"],song["artist"])
            if item.get("duration") and song["duration"]:
                value += .5*max(0,1-abs(item["duration"]-song["duration"])/15)
            return value
        query = item["title"]+" "+item.get("artist","")
        return sorted(matches(query,command,run),key=score,reverse=True)

    emit(status=f"Finding YouTube Music matches for {len(items)} tracks…",progress=0)
    with ThreadPoolExecutor(max_workers=3) as pool:
        pending = {pool.submit(search,item):item["index"] for item in items}
        for done,future in enumerate(as_completed(pending),1):
            try:
                choices = future.result()
            except (ValueError,OSError):
                choices = []
            emit(matchIndex=pending[future],matches=choices,progress=done/len(items),
                 status=f"Checked {done} of {len(items)} tracks")
    emit(status="")
