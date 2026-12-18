#!/usr/bin/env python3
"""Generate the demo's images (demo/media/manifest.json) with prunaai/p-image on Replicate: one per missing file.

Product photos are 768 px square, portraits 512 px; each file comes from its prompt in the manifest with a fixed
seed, so a missing file is redrawn the same way. Existing files are left alone: delete one to redraw it.

Usage:  REPLICATE_API_TOKEN=... python3 tools/gen_demo_media.py      (or REPLICATE_TOKEN in .env)
"""
import concurrent.futures, json, os, sys, urllib.error, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MEDIA = os.path.join(ROOT, "demo", "media")
MODEL = "https://api.replicate.com/v1/models/prunaai/p-image/predictions"
UA = {"User-Agent": "sorlean-demo-media/1.0"}   # Replicate's edge refuses urllib's default agent


def token():
    t = os.environ.get("REPLICATE_API_TOKEN") or os.environ.get("REPLICATE_TOKEN")
    if not t and os.path.exists(os.path.join(ROOT, ".env")):
        for line in open(os.path.join(ROOT, ".env")):
            if line.startswith(("REPLICATE_API_TOKEN=", "REPLICATE_TOKEN=")):
                t = line.split("=", 1)[1].strip().strip("'\"")
    if not t:
        sys.exit("set REPLICATE_API_TOKEN (or REPLICATE_TOKEN in .env)")
    return t


def draw(tok, path, prompt, size):
    body = json.dumps({"input": {"prompt": prompt, "aspect_ratio": "custom", "width": size, "height": size, "seed": 7,
                                 "enable_copyright_filter": True}}).encode()
    req = urllib.request.Request(MODEL, data=body, method="POST",
                                 headers={**UA, "Authorization": f"Bearer {tok}", "Content-Type": "application/json", "Prefer": "wait=60"})
    try:
        res = json.loads(urllib.request.urlopen(req, timeout=120).read())
    except urllib.error.HTTPError as e:
        return path, f"refused (HTTP {e.code})"
    url = res.get("output")
    url = url[0] if isinstance(url, list) else url
    if not url:
        return path, f"no image ({res.get('status')}: {res.get('error')})"
    data = urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60).read()
    if not data.startswith(b"\xff\xd8"):
        return path, "not a JPEG: skipped"
    with open(os.path.join(MEDIA, path), "wb") as f:
        f.write(data)
    return path, f"{len(data) // 1024} KB"


if __name__ == "__main__":
    m = json.load(open(os.path.join(MEDIA, "manifest.json")))
    jobs = [(i["file"], i["prompt"], 768) for imgs in m["products"].values() for i in imgs]
    jobs += [(p["file"], p["prompt"], 512) for p in m["people"].values()]
    todo = [j for j in jobs if not os.path.exists(os.path.join(MEDIA, j[0]))]
    print(f"{len(jobs) - len(todo)} images present, {len(todo)} to draw")
    tok = token()
    with concurrent.futures.ThreadPoolExecutor(6) as ex:
        for path, msg in ex.map(lambda j: draw(tok, *j), todo):
            print(f"  {path:55} {msg}")
