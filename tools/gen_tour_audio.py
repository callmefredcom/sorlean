#!/usr/bin/env python3
"""Voice the guided tour of /3d-immersive (client/public/assets/tour/narration.json) with Fish Audio: one MP3 per beat.

The voice is the one of the 16:9 walkthrough video. Names the voice mispronounces are respelled for it only (SPOKEN);
the captions keep the real spelling. Each beat records the hash of what was voiced, so a run redoes only the beats
whose text (or voice) changed: delete an MP3 to redo it as is.

Usage:  FISH_APIKEY=... python3 tools/gen_tour_audio.py      (or FISH_APIKEY in .env)
"""
import hashlib, json, os, sys, urllib.error, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOUR = os.path.join(ROOT, "client", "public", "assets", "tour")
VOICE = "536d3a5e000945adb7038665781a4aca"   # Fish Audio voice of the walkthrough video
MODEL = "s1"
SPOKEN = {"SORlean": "Sor-leen", "PostgreSQL": "Postgres"}


def key():
    k = os.environ.get("FISH_APIKEY")
    if not k and os.path.exists(os.path.join(ROOT, ".env")):
        for line in open(os.path.join(ROOT, ".env")):
            if line.startswith("FISH_APIKEY="):
                k = line.split("=", 1)[1].strip().strip("'\"")
    if not k:
        sys.exit("set FISH_APIKEY (or FISH_APIKEY in .env)")
    return k


def spoken(text):
    for word, say in SPOKEN.items():
        text = text.replace(word, say)
    return text


def tts(k, text):
    body = json.dumps({"text": text, "reference_id": VOICE, "format": "mp3", "mp3_bitrate": 128, "normalize": True,
                       "latency": "normal", "chunk_length": 200}).encode()
    req = urllib.request.Request("https://api.fish.audio/v1/tts", data=body, method="POST",
                                 headers={"Authorization": "Bearer " + k, "Content-Type": "application/json", "model": MODEL})
    try:
        with urllib.request.urlopen(req, timeout=180) as r:
            return r.read()
    except urllib.error.HTTPError as e:
        sys.exit(f"Fish Audio refused: HTTP {e.code} {e.read()[:300].decode('utf-8', 'replace')}")


def main():
    path = os.path.join(TOUR, "narration.json")
    doc = json.load(open(path, encoding="utf-8"))
    k = None
    for beat in doc["beats"]:
        say = spoken(beat["text"])
        digest = hashlib.sha256(f"{VOICE}|{MODEL}|{say}".encode()).hexdigest()[:12]
        mp3 = os.path.join(TOUR, beat["id"] + ".mp3")
        if beat.get("voiced") == digest and os.path.exists(mp3):
            continue
        k = k or key()
        data = tts(k, say)
        with open(mp3, "wb") as f:
            f.write(data)
        beat["audio"], beat["voiced"] = beat["id"] + ".mp3", digest
        print(f"{beat['id']}.mp3  {len(data) // 1024} KB")
    with open(path, "w", encoding="utf-8") as f:
        f.write('{\n  "beats": [\n' + ",\n".join("    " + json.dumps(b, ensure_ascii=False) for b in doc["beats"]) + "\n  ]\n}\n")


if __name__ == "__main__":
    main()
