#!/usr/bin/env python3
"""Runs on your server (systemd user timer). Reads live OpenRouter prices for the models saved in
MonoClone (ticked or starred) and the prepaid balance, then writes ~/.monoclone-server/price-status.json.
Every device reads that file through GET /api/prices. Only the key file is read; nothing is printed of it."""
import json, os, time, urllib.request

BASE = os.path.expanduser("~/.monoclone-server")
OUT = os.path.join(BASE, "price-status.json")
UA = {"User-Agent": "monoclone-price-refresh"}

def get(url, key=None):
    h = dict(UA)
    if key: h["Authorization"] = "Bearer " + key
    with urllib.request.urlopen(urllib.request.Request(url, headers=h), timeout=25) as r: return json.load(r)["data"]

def per_million(v):
    try: return float(v) * 1e6
    except (TypeError, ValueError): return None

def cheapest(mid):
    """Cheapest healthy endpoint (3 parts input : 1 part output) for a model, as (in, out, provider), or None.
    This is what provider.sort=price routes to, so it is the price actually paid."""
    try:
        eps = get("https://openrouter.ai/api/v1/models/%s/endpoints" % mid)["endpoints"]
        best = None
        for e in eps:
            if e.get("status", 0) != 0: continue
            i, o = per_million(e["pricing"].get("prompt")), per_million(e["pricing"].get("completion"))
            if i is None or o is None: continue
            if best is None or 3 * i + o < 3 * best[0] + best[1]: best = (i, o, e.get("provider_name", "?"))
        return best
    except Exception: return None

def main():
    try: prefs = json.load(open(os.path.join(BASE, "prefs.json")))
    except Exception: prefs = {}
    saved = sorted({k.split(":", 1)[1] for k in (prefs.get("enabled") or []) + (prefs.get("favorites") or []) if k.startswith("openrouter:")})
    try: old = json.load(open(OUT))
    except Exception: old = {}
    status = dict(old, checked=int(time.time()), errors=[])
    try:
        catalog = {m["id"]: m for m in get("https://openrouter.ai/api/v1/models")}
        prices, changes = {}, []
        for mid in saved:
            m = catalog.get(mid)
            if not m: status["errors"].append("not in catalog: " + mid); continue
            p = m.get("pricing") or {}
            now = {"name": m.get("name", mid), "in": per_million(p.get("prompt")), "out": per_million(p.get("completion"))}
            now["listedIn"], now["listedOut"] = now["in"], now["out"]
            best = cheapest(mid)
            if best: now["in"], now["out"], now["provider"] = best
            prices[mid] = now
            before = (old.get("prices") or {}).get(mid)
            if before and (before.get("in"), before.get("out")) != (now["in"], now["out"]):
                changes.append({"id": mid, "was": [before.get("in"), before.get("out")], "now": [now["in"], now["out"]], "at": status["checked"]})
        status["prices"] = prices
        status["changes"] = (changes + (old.get("changes") or []))[:50]
        status["pricesUpdated"] = status["checked"]
    except Exception as e: status["errors"].append("prices: %s" % e)
    try:
        key = open(os.path.join(BASE, "openrouter.key")).read().strip()
        d = get("https://openrouter.ai/api/v1/credits", key)
        status["credits"] = {"left": round(d["total_credits"] - d["total_usage"], 4), "total": d["total_credits"], "used": round(d["total_usage"], 4)}
        status["creditsUpdated"] = status["checked"]
    except Exception as e: status["errors"].append("credits: %s" % type(e).__name__)
    tmp = OUT + ".tmp"
    with open(tmp, "w") as f: json.dump(status, f, indent=1)
    os.replace(tmp, OUT)
    print("saved models: %d, priced: %d, changes: %d, errors: %s" % (len(saved), len(status.get("prices", {})), len(status.get("changes", [])), status["errors"] or "none"))

if __name__ == "__main__": main()
