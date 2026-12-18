"""Usage History for GET /api/usage/history. Mirrors the 1.03 Mac UsageHistory semantics.

Reads only token counts and attribution (provider, model, date). Message text, thinking, prompts, folders,
account ids and credentials are never read into the result. Incognito sessions are skipped.

Sources
  * synced sessions (Ollama / OpenRouter replies saved with a stats line), one record per reply id, never twice
  * optional host-local Claude Code and Codex logs on this server (bounded, metadata only)
The Mac's own Claude/Codex logs live on the Mac and are not synced; the response says so.
"""
import glob
import json
import os
import re
import stat
import tempfile
from datetime import date, datetime, timedelta

MAX_TOKENS = 1_000_000_000_000
MAX_RANGE_DAYS = 366
DEFAULT_DAYS = 30
MAX_SESSION_BYTES = 64 * 1024 * 1024
MAX_SESSION_FILES = 20000
MAX_LOG_FILES = 3000
MAX_LOG_FILE_BYTES = 128 * 1024 * 1024
MAX_LOG_TOTAL_BYTES = 512 * 1024 * 1024
MAX_LINE_BYTES = 4 * 1024 * 1024
DATE = re.compile(r"\d{4}-\d{2}-\d{2}")

PROVIDER_LABELS = {"ollama": "Local · Ollama", "openrouter": "Cloud · OpenRouter", "claude": "Claude Code", "codex": "Codex"}


class RangeError(ValueError):
    pass


def _int(obj, key):
    v = obj.get(key) if isinstance(obj, dict) else None
    return v if isinstance(v, int) and not isinstance(v, bool) and 0 <= v <= MAX_TOKENS else 0


def _clean(text, limit=120):
    text = "".join(c for c in str(text) if c.isprintable())
    return text[:limit] or "Unknown"


def parse_range(q, today=None):
    """Returns (first_day, last_day) as dates, last day inclusive."""
    today = today or date.today()
    q = q or {}
    try:
        if q.get("from") or q.get("to"):
            for k in ("from", "to"):
                if q.get(k) and not DATE.fullmatch(q[k]): raise RangeError("Dates must look like 2026-01-31.")
            last = date.fromisoformat(q["to"]) if q.get("to") else today
            first = date.fromisoformat(q["from"]) if q.get("from") else last - timedelta(days=DEFAULT_DAYS - 1)
        else:
            days = int(q.get("days") or DEFAULT_DAYS)
            last, first = today, today - timedelta(days=max(1, days) - 1)
    except RangeError:
        raise
    except (OverflowError, TypeError, ValueError):
        raise RangeError("Invalid date range.")
    if first > last: raise RangeError("The start date is after the end date.")
    if (last - first).days + 1 > MAX_RANGE_DAYS: raise RangeError("The range may cover at most %d days." % MAX_RANGE_DAYS)
    return first, last


def _day(ms_or_dt):
    dt = ms_or_dt if isinstance(ms_or_dt, datetime) else datetime.fromtimestamp(ms_or_dt / 1000)
    return dt.astimezone().date() if dt.tzinfo else dt.date()


def _iso(value):
    if not isinstance(value, str): return None
    try: dt = datetime.fromisoformat(value[:-1] + "+00:00" if value.endswith("Z") else value)
    except ValueError: return None
    return dt if dt.tzinfo else dt.astimezone()  # a time without a zone is taken as local


def saved_usage(message, session):
    """Port of UsageHistoryReader.savedUsage: (provider, model, input, output, output_only) or None."""
    stats = message.get("stats")
    if not isinstance(stats, str): return None
    parts = stats.split(" · ")

    def amount(suffix):
        for p in parts:
            if p.endswith(suffix):
                t = p[:-len(suffix)]
                if t.isdigit() and int(t) <= MAX_TOKENS: return int(t)
                return None
        return None
    inp = amount(" in")
    out = amount(" out")
    if out is None: out = amount(" tokens")
    if out is None or out + (inp or 0) <= 0: return None
    model = session.get("model") if isinstance(session.get("model"), dict) else {}
    provider = "ollama" if any(p.endswith(" tok/s") for p in parts) else "openrouter" if any("$" in p for p in parts) else model.get("provider")
    if provider not in ("ollama", "openrouter"): return None
    first = parts[0] if parts else ""
    named = first and not any(first.endswith(s) for s in (" in", " out", " tokens")) and not first.startswith("$")
    if named: name = first.replace(" on your server", "")
    else: name = model.get("id") if model.get("provider") == provider and isinstance(model.get("id"), str) else "Unknown"
    return provider, _clean(name), inp or 0, out, inp is None


MAC_SNAPSHOT_DAYS = 365
MAC_SNAPSHOT_MAX_ROWS = 20000
MAC_SNAPSHOT_MAX_BYTES = 4 * 1024 * 1024
MAC_PROVIDERS = ("claude", "codex")
MAC_ROW_KEYS = {"date", "provider", "model", "input", "cached", "output", "requests"}


class SnapshotError(ValueError):
    pass


def clean_snapshot(body, today=None):
    """Validates a Mac snapshot body {"rows": [...]} and returns sorted, de-duplicated rows.

    Only daily totals per provider (claude/codex) and model are accepted; any other field is rejected so accounts,
    ids, prompts, paths or host names cannot be stored. A repeated (date, provider, model) keeps the larger copy.
    """
    today = today or date.today()
    if not isinstance(body, dict) or set(body) != {"rows"} or not isinstance(body["rows"], list):
        raise SnapshotError("Expected {\"rows\": [...]} only.")
    if len(body["rows"]) > MAC_SNAPSHOT_MAX_ROWS: raise SnapshotError("Too many rows.")
    oldest = today - timedelta(days=MAC_SNAPSHOT_DAYS - 1)
    rows = {}
    for r in body["rows"]:
        if not isinstance(r, dict) or set(r) != MAC_ROW_KEYS: raise SnapshotError("Each row needs exactly: date, provider, model, input, cached, output, requests.")
        if not isinstance(r["date"], str) or not DATE.fullmatch(r["date"]): raise SnapshotError("Dates must look like 2026-01-31.")
        try: day = date.fromisoformat(r["date"])
        except ValueError: raise SnapshotError("Invalid date.")
        if not oldest <= day <= today + timedelta(days=1): raise SnapshotError("Dates must be within the last %d days." % MAC_SNAPSHOT_DAYS)
        if r["provider"] not in MAC_PROVIDERS: raise SnapshotError("Provider must be claude or codex.")
        if not isinstance(r["model"], str) or not r["model"] or len(r["model"]) > 120 or not r["model"].isprintable(): raise SnapshotError("Invalid model name.")
        nums = []
        for k in ("input", "cached", "output", "requests"):
            v = r[k]
            if not isinstance(v, int) or isinstance(v, bool) or not 0 <= v <= MAX_TOKENS: raise SnapshotError("Invalid number for %s." % k)
            nums.append(v)
        i, c, o, n = nums
        if c > i: raise SnapshotError("Cached tokens cannot exceed input tokens.")
        key = (r["date"], r["provider"], r["model"])
        old = rows.get(key)
        if old and old[3] + old[5] >= i + o: continue
        rows[key] = (key[0], key[1], key[2], i, c, o, n)
    return [dict(zip(("date", "provider", "model", "input", "cached", "output", "requests"), v)) for _, v in sorted(rows.items())]


def save_snapshot(path, body, today=None, now=None):
    """Replaces the single stored Mac snapshot atomically. The server stamps the time itself."""
    rows = clean_snapshot(body, today)
    stamp = (now or datetime.now().astimezone()).isoformat(timespec="seconds")
    folder = os.path.dirname(os.path.abspath(path))
    os.makedirs(folder, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(prefix=".usage-", suffix=".tmp", dir=folder)
    try:
        with os.fdopen(descriptor, "w") as f:
            json.dump({"updated": stamp, "rows": rows}, f)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
    return {"ok": True, "updated": stamp, "rows": len(rows)}


def load_snapshot(path):
    if not path: return None
    try:
        with open(path, "rb") as f: snap = json.loads(f.read(MAC_SNAPSHOT_MAX_BYTES * 2))
        rows = clean_snapshot({"rows": snap["rows"]}, date.fromisoformat(snap["updated"][:10]))
        return {"updated": datetime.fromisoformat(snap["updated"]), "rows": rows}
    except (OSError, ValueError, KeyError, TypeError): return None


class Totals:
    __slots__ = ("input", "output", "cached", "replies")

    def __init__(self): self.input = self.output = self.cached = self.replies = 0

    def add(self, i, o, c, n=1):
        self.input += i; self.output += o; self.cached += c; self.replies += n

    def dict(self):
        return {"input": self.input, "output": self.output, "cached": self.cached, "total": self.input + self.output, "replies": self.replies}


def _sessions(data_dir, notes):
    """Yields one record per agent reply: key -> (day, provider, model, input, output, cached, output_only, source)."""
    records, skipped_inc, unreadable, skipped_big, undated = {}, 0, 0, 0, 0
    files = glob.glob(os.path.join(data_dir, "*.json"))
    if len(files) > MAX_SESSION_FILES:
        notes.append("Only the first %d saved sessions were read." % MAX_SESSION_FILES); files = sorted(files)[:MAX_SESSION_FILES]
    for f in files:
        try:
            info = os.stat(f, follow_symlinks=False)
            if not stat.S_ISREG(info.st_mode): continue
            if info.st_size > MAX_SESSION_BYTES: skipped_big += 1; continue
            with open(f, "rb") as h: s = json.loads(h.read())
        except (OSError, ValueError): unreadable += 1; continue
        if not isinstance(s, dict) or s.get("deleted") or not isinstance(s.get("messages"), list): continue
        if s.get("incognito"): skipped_inc += 1; continue
        for m in s["messages"]:
            if not isinstance(m, dict) or m.get("role") != "agent" or not isinstance(m.get("id"), str): continue
            u = saved_usage(m, s)
            if not u: continue
            ms = m.get("created")
            if not isinstance(ms, (int, float)) or isinstance(ms, bool) or ms <= 0:
                ms = s.get("updated") or s.get("created")  # no per-message date recorded
                undated += 1
            if not isinstance(ms, (int, float)) or isinstance(ms, bool) or ms <= 0: continue
            old = records.get(m["id"])
            if old and old[3] + old[4] > u[2] + u[3]: continue  # same reply seen twice: keep the larger count
            try: day = _day(ms)
            except (OverflowError, OSError, ValueError): continue
            records[m["id"]] = (day, u[0], u[1], u[2], u[3], 0, u[4])
    if unreadable: notes.append("%d saved session file(s) could not be read." % unreadable)
    if skipped_big: notes.append("%d oversized session file(s) were skipped." % skipped_big)
    return list(records.values()), {"incognitoSkipped": skipped_inc, "undatedReplies": undated}


class Budget:
    def __init__(self): self.files = 0; self.bytes = 0; self.unreadable = 0; self.truncated = False


def _log_files(root, since_ts, budget):
    out = []
    if not os.path.isdir(root) or os.path.islink(root): return out
    for base, dirs, names in os.walk(root, followlinks=False):
        dirs[:] = sorted(d for d in dirs if not d.startswith("."))
        for n in sorted(names):
            if not n.endswith(".jsonl") or n.startswith("."): continue
            p = os.path.join(base, n)
            try:
                st = os.stat(p, follow_symlinks=False)
            except OSError: budget.unreadable += 1; continue
            if not stat.S_ISREG(st.st_mode): continue
            if st.st_mtime < since_ts: continue  # last write precedes the range
            out.append((p, st.st_size))
    return sorted(out, key=lambda item: item[0])


def _lines(path, size, needles, budget):
    """Bounded line reader: yields parsed JSON objects for lines containing a needle."""
    if budget.files >= MAX_LOG_FILES or budget.bytes + size > MAX_LOG_TOTAL_BYTES or size > MAX_LOG_FILE_BYTES:
        budget.truncated = True; return
    budget.files += 1; budget.bytes += size
    try:
        with open(path, "rb") as f:
            while True:
                line = f.readline(MAX_LINE_BYTES + 1)
                if not line: break
                if len(line) > MAX_LINE_BYTES and not line.endswith(b"\n"):
                    while True:  # discard the rest of an oversized line
                        rest = f.readline(MAX_LINE_BYTES)
                        if not rest or rest.endswith(b"\n"): break
                    continue
                if not any(n in line for n in needles): continue
                try: obj = json.loads(line)
                except ValueError: continue
                if isinstance(obj, dict): yield obj
    except OSError: budget.unreadable += 1


def _claude(home, since_ts, budget):
    records = {}
    root = os.path.join(home, ".claude", "projects")
    for path, size in _log_files(root, since_ts, budget):
        for line in _lines(path, size, (b'"usage"',), budget):
            msg = line.get("message")
            if line.get("type") != "assistant" or not isinstance(msg, dict) or not isinstance(msg.get("usage"), dict): continue
            when = _iso(line.get("timestamp"))
            ident = msg.get("id") or line.get("requestId") or line.get("uuid")
            if when is None or not isinstance(ident, str): continue
            u = msg["usage"]; cached = _int(u, "cache_read_input_tokens")
            inp = _int(u, "input_tokens") + _int(u, "cache_creation_input_tokens") + cached
            out = _int(u, "output_tokens")
            if inp + out <= 0: continue
            old = records.get(ident)  # one API message can repeat per content block with partial counts
            earliest = min(when, old[7]) if old else when
            base = old if old and old[3] + old[4] > inp + out else (None, "claude", _clean(msg.get("model")), inp, out, cached, False)
            records[ident] = (_day(earliest),) + base[1:7] + (earliest,)
    return [r[:7] for r in records.values()]


def _codex(base, since_ts, budget):
    records = {}
    for sub in ("sessions", "archived_sessions"):
        for path, size in _log_files(os.path.join(base, sub), since_ts, budget):
            session, model, prev = os.path.basename(path), "Unknown", None
            for line in _lines(path, size, (b'"session_meta"', b'"turn_context"', b'"token_count"'), budget):
                p = line.get("payload")
                if not isinstance(p, dict): continue
                kind = line.get("type")
                if kind == "session_meta":
                    sid = p.get("id") or p.get("session_id")
                    if isinstance(sid, str): session = sid
                elif kind == "turn_context":
                    cm = p.get("collaboration_mode")
                    settings = cm.get("settings") if isinstance(cm, dict) else None
                    m = p.get("model") or (settings.get("model") if isinstance(settings, dict) else None)
                    if isinstance(m, str) and m: model = m
                elif kind == "event_msg" and p.get("type") == "token_count":
                    info = p.get("info"); total = info.get("total_token_usage") if isinstance(info, dict) else None
                    if not isinstance(total, dict): continue

                    def counts(u):
                        i = _int(u, "input_tokens"); t = _int(u, "total_tokens")
                        return (i, t - i if t >= i and t > 0 else _int(u, "output_tokens"), min(i, _int(u, "cached_input_tokens")))
                    cur = counts(total)
                    last = counts(info["last_token_usage"]) if isinstance(info.get("last_token_usage"), dict) else None
                    delta = tuple(a - b for a, b in zip(cur, prev)) if prev and all(a >= b for a, b in zip(cur, prev)) else None
                    inc = delta or last or cur
                    prev = cur
                    when = _iso(line.get("timestamp"))
                    if inc[0] + inc[1] <= 0 or when is None: continue
                    event = str(line["ordinal"]) if "ordinal" in line else "%s:%d:%d" % (when.timestamp(), cur[0], cur[1])
                    records.setdefault(session + ":" + event, (_day(when), "codex", _clean(model), inc[0], inc[1], inc[2], False))
    return list(records.values())


def _tag(source): return " (Mac snapshot)" if source == "mac" else ""


def _age(seconds):
    for unit, size in (("day", 86400), ("hour", 3600), ("minute", 60)):
        if seconds >= size: n = seconds // size; return "%d %s%s" % (n, unit, "" if n == 1 else "s")
    return "under a minute"


def build(data_dir, q=None, home=None, today=None, host_logs=True, codex_home=None, mac_path=None, now=None):
    first, last = parse_range(q, today)
    notes = []
    sess, extra = _sessions(data_dir, notes)
    coverage = [{"source": "Synced chats (Ollama, OpenRouter)", "status": "included",
                 "detail": "Per-reply model and date from saved reply stats; incognito chats skipped (%d seen). Cached counts are not recorded for these replies." % extra["incognitoSkipped"]}]
    records = list(sess)
    host = []
    if host_logs:
        home = home or os.path.expanduser("~")
        budget = Budget()
        since_ts = datetime.combine(first, datetime.min.time()).timestamp()
        codex_home = codex_home or os.environ.get("CODEX_HOME") or os.path.join(home, ".codex")
        host = _claude(home, since_ts, budget) + _codex(codex_home, since_ts, budget)
        records += host
        detail = "Token counts and model names only, from this server's own ~/.claude and ~/.codex logs; at most %d files read." % MAX_LOG_FILES
        if budget.truncated: detail += " Some files were over the read limits and were skipped, so these totals may be low."
        if budget.unreadable: detail += " %d file(s) could not be read." % budget.unreadable
        coverage.append({"source": "Claude Code / Codex logs on this server", "status": "included" if budget.files else "none found", "detail": detail})
    else:
        coverage.append({"source": "Claude Code / Codex logs on this server", "status": "off", "detail": "Not read."})
    snap = load_snapshot(mac_path)
    mac_info = None
    if snap:
        stamp = snap["updated"]
        age = max(0, int(((now or datetime.now().astimezone()) - stamp).total_seconds()))
        mac_info = {"updated": stamp.isoformat(timespec="seconds"), "ageSeconds": age, "rows": len(snap["rows"])}
        coverage.append({"source": "Mac Claude Code / Codex logs", "status": "snapshot",
                         "detail": "Daily totals by model that the Mac shared on request, last updated %s (%s ago). Counted separately from this server's own logs; newer Mac usage is not included until it is shared again." % (mac_info["updated"], _age(age))})
    else:
        coverage.append({"source": "Mac Claude Code / Codex logs", "status": "not synced",
                         "detail": "These totals are Mac-local. Open Usage History on the Mac to see them; they are not sent to this server unless you choose Share Mac totals."})
    if extra["undatedReplies"]: notes.append("%d reply(ies) had no saved time and use their chat's last update." % extra["undatedReplies"])

    total, by_provider, by_model, by_day = Totals(), {}, {}, {}
    outputs_only = 0
    for rec in records:
        day, provider, model, i, o, c = rec[:6]
        if not first <= day <= last: continue
        outputs_only += 1 if rec[6] else 0
        total.add(i, o, c)
        by_provider.setdefault((provider, "server"), Totals()).add(i, o, c)
        by_model.setdefault((provider, model, "server"), Totals()).add(i, o, c)
        by_day.setdefault(day, Totals()).add(i, o, c)
    for r in (snap["rows"] if snap else []):
        day = date.fromisoformat(r["date"])
        if not first <= day <= last: continue
        i, o, c, n = r["input"], r["output"], r["cached"], r["requests"]
        total.add(i, o, c, n)
        by_provider.setdefault((r["provider"], "mac"), Totals()).add(i, o, c, n)
        by_model.setdefault((r["provider"], r["model"], "mac"), Totals()).add(i, o, c, n)
        by_day.setdefault(day, Totals()).add(i, o, c, n)
    if outputs_only: notes.append("%d reply(ies) recorded only output tokens." % outputs_only)

    # This server's own Claude/Codex CLI logs by day, provider and model, so the Mac can add them to its totals.
    host_totals = {}
    for rec in host:
        day, provider, model, i, o, c = rec[:6]
        if first <= day <= last: host_totals.setdefault((day, provider, model), Totals()).add(i, o, c)
    host_daily = [dict(t.dict(), date=k[0].isoformat(), provider=k[1], model=k[2]) for k, t in sorted(host_totals.items())]

    def ranked(items, shape):
        rows = [shape(k, t) for k, t in items]
        return sorted(rows, key=lambda r: (-r["total"], r["label"]))
    days = []
    d = first
    while d <= last:
        t = by_day.get(d) or Totals(); days.append(dict(t.dict(), date=d.isoformat())); d += timedelta(days=1)
    return {
        "range": {"from": first.isoformat(), "to": last.isoformat(), "days": (last - first).days + 1},
        "totals": total.dict(),
        "providers": ranked(by_provider.items(), lambda k, t: dict(t.dict(), provider=k[0], source=k[1], label=PROVIDER_LABELS.get(k[0], k[0]) + _tag(k[1]))),
        "models": ranked(by_model.items(), lambda k, t: dict(t.dict(), provider=k[0], model=k[1], source=k[2], label=PROVIDER_LABELS.get(k[0], k[0]) + _tag(k[2]) + " · " + k[1])),
        "macSnapshot": mac_info,
        "hostDaily": host_daily,
        "daily": days,
        "coverage": coverage,
        "notes": notes,
        "inputIncludesCached": True,
    }
