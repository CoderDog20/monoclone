"""Pictures in chats. A reply holds ![picture](mc-image:<name>); the file lives in ~/.monoclone-server/images.
Standard library only."""
from datetime import datetime
import hashlib
import base64, glob, http.client, json, os, re, socket, time, urllib.parse, urllib.request, uuid

HOME = os.path.expanduser("~")
DIR = os.path.join(HOME, ".monoclone-server", "images")
API = os.environ.get("OPENROUTER_IMAGES_URL", "https://openrouter.ai/api/v1/images")
CODEX_HOME = os.path.join(HOME, ".codex")
NAME = re.compile(r"[0-9a-f]{32}\.(png|jpg|webp|gif)")
LINK = re.compile(r"!\[[^\]]*\]\(mc-image:([^)]*)\)")

def valid(name): return bool(NAME.fullmatch(name or ""))
def markdown(names): return "\n\n".join("![picture](mc-image:%s)" % n for n in dict.fromkeys(names))
def plain(text): return LINK.sub("[picture]", text)
def file_path(name):
    path = os.path.join(DIR, name)
    return path if valid(name) and os.path.isfile(path) else None
def put(name, data):
    """A picture made on the Mac, sent so the phone can show it."""
    if not valid(name) or not data or len(data) > 25 * 1024 * 1024: raise ValueError("bad picture")
    os.makedirs(DIR, exist_ok=True)
    with open(os.path.join(DIR, name), "wb") as f: f.write(data)
def save(data, kind):
    kind = {"jpeg": "jpg"}.get(kind.lower(), kind.lower())
    name = "%s.%s" % (hashlib.sha256(data).hexdigest()[:32], kind if kind in ("png", "jpg", "webp", "gif") else "png")
    put(name, data)
    return name
def save_data_url(url):
    head, _, body = (url or "").partition(",")
    if not head.startswith("data:image/"): return None
    try: return save(base64.b64decode(body), head[11:].split(";")[0])
    except Exception: return None
def data_url(name):
    path = file_path(name)
    if not path: return None
    with open(path, "rb") as f: return "data:image/%s;base64,%s" % (name.rsplit(".", 1)[1].replace("jpg", "jpeg"), base64.b64encode(f.read()).decode())
def last_picture(messages):
    for m in reversed(messages):
        found = [n for n in LINK.findall(m.get("text", "")) if file_path(n)]
        if found: return found[-1]
    return None

def codex_pictures(thread, since, seen=None):
    """Codex's image tool saves into a folder named after the thread. Copies what appeared since `since`."""
    if not thread or "/" in thread or ".." in thread: return []
    out = []
    seen = seen if seen is not None else set()
    for path in sorted(glob.glob(os.path.join(CODEX_HOME, "generated_images", thread, "*"))):
        if os.path.getmtime(path) < since - 1: continue
        with open(path, "rb") as f: name = save(f.read(), os.path.splitext(path)[1].lstrip("."))
        if name not in seen: seen.add(name); out.append(name)
    return out

_only = {"t": 0, "list": []}
def parse_models(data):
    return [{"id": m["id"], "name": m.get("name") or m["id"], "provider": "openrouter", "desc": m.get("description") or "",
             "inputs": (m.get("architecture") or {}).get("input_modalities"), "outputs": ["image"], "created": m.get("created")}
            for m in data if "vector" not in m.get("id", "")]
def image_models():
    """Picture-only models, which OpenRouter's main list leaves out."""
    if time.time() - _only["t"] > 3600:
        _only["t"] = time.time()
        try:
            req = urllib.request.Request(API + "/models", headers={"User-Agent": "monoclone-server"})
            with urllib.request.urlopen(req, timeout=20) as r: _only["list"] = parse_models(json.load(r)["data"])
        except Exception: pass
    return _only["list"]

def generate(model, prompt, previous, key, on_stop):
    """The Images API: words in, pictures out. Returns (names, cost in dollars)."""
    body = {"model": model, "prompt": prompt, "provider": {"data_collection": "deny"}}
    if previous and data_url(previous): body["input_references"] = [{"type": "image_url", "image_url": {"url": data_url(previous)}}]
    url = urllib.parse.urlparse(API)
    def send():
        cls = http.client.HTTPSConnection if url.scheme == "https" else http.client.HTTPConnection
        conn = cls(url.hostname, url.port, timeout=600)
        try:
            conn.connect(); sock = conn.sock
            def abort():
                try: sock.shutdown(socket.SHUT_RDWR)
                except Exception: pass
            on_stop(abort)
            conn.request("POST", url.path, json.dumps(body).encode(), {"Content-Type": "application/json", "Authorization": "Bearer " + key, "X-Title": "MonoClone"})
            r = conn.getresponse()
            return r.status, json.loads(r.read() or b"{}")
        finally: conn.close()
    status, reply = send()
    if status == 400 and "input_references" in body:  # cannot start from a picture: use the words alone (a refusal is not billed)
        del body["input_references"]; status, reply = send()
    if status >= 300: raise RuntimeError("OpenRouter %d. %s" % (status, ((reply.get("error") or {}).get("message") or "")[:240]))
    names = []
    for entry in reply.get("data") or []:
        if entry.get("b64_json"): names.append(save(base64.b64decode(entry["b64_json"]), (entry.get("media_type") or "image/png")[6:]))
    if not names: raise RuntimeError("The model sent no picture.")
    return names, (reply.get("usage") or {}).get("cost")


def tool_data_urls(value):
    """Read image blocks only, without interpreting ordinary tool text as a URL."""
    if isinstance(value, list): return [url for item in value for url in tool_data_urls(item)]
    if not isinstance(value, dict): return []
    if value.get("type") == "image" and str(value.get("mimeType", "")).startswith("image/") and isinstance(value.get("data"), str):
        return ["data:" + value["mimeType"] + ";base64," + value["data"]]
    source = value.get("source") or {}
    if value.get("type") == "image" and isinstance(source, dict) and source.get("type") == "base64" and str(source.get("media_type", "")).startswith("image/") and isinstance(source.get("data"), str):
        return ["data:" + source["media_type"] + ";base64," + source["data"]]
    if value.get("type") in ("input_image", "image_url"):
        url = value.get("image_url")
        if isinstance(url, dict): url = url.get("url")
        if isinstance(url, str) and url.startswith("data:image/"): return [url]
    return [url for key in ("content", "output", "result", "structured_content") for url in tool_data_urls(value.get(key))]


def collect_tool_pictures(value, seen):
    names = []
    for url in tool_data_urls(value):
        if url in seen: continue
        name = save_data_url(url)
        if name:
            seen.add(url)
            if name not in seen: seen.add(name); names.append(name)
    return names


def codex_tool_pictures(thread, since, seen=None):
    """Exec can omit tool image blocks; this thread's rollout retains the originals."""
    if not thread or "/" in thread or ".." in thread: return []
    seen = seen if seen is not None else set()
    names = []
    for path in glob.glob(os.path.join(CODEX_HOME, "sessions", "**", "*" + thread + ".jsonl"), recursive=True):
        with open(path, encoding="utf8") as file:
            for line in file:
                try:
                    event = json.loads(line)
                    stamp = datetime.fromisoformat(event.get("timestamp", "").replace("Z", "+00:00")).timestamp()
                except (ValueError, TypeError): continue
                payload = event.get("payload") or {}
                if stamp < since or event.get("type") != "response_item" or payload.get("type") not in ("function_call_output", "custom_tool_call_output"): continue
                names += collect_tool_pictures(payload, seen)
    return names
