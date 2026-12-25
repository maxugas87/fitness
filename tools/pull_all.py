"""Weekly pull: Crunch gym list + 9 days of classes for every open, bookable gym.
Writes data/gyms.json and data/c/<gymId % 64>.json (each a map of gym id -> classes). Usage: python3 -I pull_all.py <outdir>"""
import json, sys, time, datetime, os, re, urllib.request

OUT = sys.argv[1] if len(sys.argv) > 1 else "."
UA = {"User-Agent": "Mozilla/5.0", "Accept": "application/json"}

def get(url):
    for attempt in range(3):
        try:
            return json.load(urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=30))
        except Exception as e:
            err = e
            time.sleep(3 * (attempt + 1))
    raise err

def clean(s, n=80):
    return re.sub(r"[\x00-\x1f<>]", "", str(s or ""))[:n]

clubs = get("https://www.crunch.com/crunch_core/clubs")
assert isinstance(clubs, list) and len(clubs) > 100, "gym list looks wrong"
gyms = []
for c in clubs:
    if not str(c.get("status", "")).startswith("open") or not c.get("online_reservations"):
        continue
    if c.get("latitude") is None or c.get("longitude") is None:
        continue
    a = c.get("address") or {}
    gyms.append({"id": int(c["id"]), "n": clean(c.get("name"), 60), "c": clean(a.get("city"), 40),
                 "st": clean(a.get("state"), 4), "a": clean(a.get("address_1"), 80), "z": clean(a.get("zip"), 10),
                 "p": clean(c.get("phone"), 20), "slug": clean(c.get("slug"), 60),
                 "la": round(float(c["latitude"]), 4), "lo": round(float(c["longitude"]), 4)})
os.makedirs(os.path.join(OUT, "data", "c"), exist_ok=True)
shards = {k: {} for k in range(64)}

start = datetime.date.today()
end = start + datetime.timedelta(days=9)
ok = fail = 0
for g in gyms:
    url = (f"https://www.crunch.com/crunch_core/occurrences?club_id={g['id']}"
           f"&range_start={start}T00:00:00.000Z&range_end={end}T23:59:59.000Z&local=true")
    try:
        data = get(url)
        if not isinstance(data, list):
            raise ValueError("not a list")
    except Exception as e:
        fail += 1
        g["x"] = 1  # no class data this week
        continue
    egym, items = "", []
    for o in data:
        if o.get("cancelled"):
            continue
        dl = o.get("app_deeplink") or ""
        m = re.match(r"^https://crunch\.egym\.link/groupClass\?clubId=([0-9a-f-]{36})&classId=(\d+)$", dl)
        if m:
            egym = egym or m.group(1)
        try:
            t = int(datetime.datetime.fromisoformat(o["start_time"].replace("Z", "+00:00")).timestamp())
        except Exception:
            continue
        items.append({"n": clean(o.get("name"), 70), "s": str(o.get("local_start_time", ""))[:16], "t": t,
                      "m": o.get("duration") if isinstance(o.get("duration"), int) else None,
                      "k": clean(o.get("category"), 30), "i": int(m.group(2)) if m and m.group(1) == egym else None})
    items.sort(key=lambda x: x["t"])
    shards[g["id"] % 64][str(g["id"])] = {"egym": egym, "from": str(start), "to": str(end), "items": items}
    ok += 1
    time.sleep(0.8)

for k, v in shards.items():
    json.dump(v, open(os.path.join(OUT, "data", "c", f"{k}.json"), "w"), separators=(",", ":"))
json.dump({"updated": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
           "from": str(start), "to": str(end), "gyms": gyms},
          open(os.path.join(OUT, "data", "gyms.json"), "w"), separators=(",", ":"))
print(f"{len(gyms)} gyms, {ok} class files, {fail} failed")
