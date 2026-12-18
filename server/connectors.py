#!/usr/bin/env python3
"""MonoClone connectors: Gmail, Google Drive and GitHub as tools any agent can use.

A small MCP server over stdio (standard library only). MonoClone starts it next to Claude and Codex, so the
tools work with every login, including profiles that have no connectors of their own.

Setup, once, on the machine that runs the agents:
    python3 connectors.py setup-github [TOKEN]       TOKEN, or GITHUB_TOKEN, or the `gh` login
    python3 connectors.py setup-google client.json   your own Google OAuth "Desktop app" client, then a browser sign-in
    python3 connectors.py status

Credentials live in ~/.monoclone-server/connectors.json (mode 0600) and never leave this machine
except in requests to GitHub and Google themselves.
"""
import base64, html, http.server, json, os, re, subprocess, sys, threading, time, urllib.parse, urllib.request, urllib.error, webbrowser

BASE = os.environ.get("MONOCLONE_CONNECTORS_HOME") or os.path.join(os.path.expanduser("~"), ".monoclone-server")
CONFIG = os.path.join(BASE, "connectors.json")
MAX_OUT = 60000
GOOGLE_SCOPES = ["https://www.googleapis.com/auth/gmail.readonly", "https://www.googleapis.com/auth/gmail.compose",
                 "https://www.googleapis.com/auth/drive.readonly", "https://www.googleapis.com/auth/drive.file"]
GOOGLE_AUTH, GOOGLE_TOKEN = "https://accounts.google.com/o/oauth2/v2/auth", "https://oauth2.googleapis.com/token"


class ToolError(Exception):
    pass


def load():
    try:
        with open(CONFIG) as f: return json.load(f)
    except (OSError, ValueError): return {}


def save(data):
    os.makedirs(BASE, exist_ok=True)
    fd = os.open(CONFIG, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f: json.dump(data, f, indent=2)
    os.chmod(CONFIG, 0o600)


def github_token():
    token = load().get("github", {}).get("token") or os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    if token: return token
    try: return subprocess.run(["gh", "auth", "token"], capture_output=True, text=True, timeout=10).stdout.strip() or None
    except (OSError, subprocess.SubprocessError): return None


def google_ready():
    g = load().get("google", {})
    return bool(g.get("refresh_token") and g.get("client_id") and g.get("client_secret"))


def configured():
    """Which connectors have credentials. Used to decide whether to start the server at all."""
    return {"github": bool(github_token()), "google": google_ready()}


# ---------- HTTP ----------
def http(method, url, headers=None, body=None, raw=False, timeout=30):
    data = body if isinstance(body, (bytes, type(None))) else json.dumps(body).encode()
    req = urllib.request.Request(url, data=data, method=method, headers=headers or {})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            payload = r.read()
    except urllib.error.HTTPError as e:
        detail = e.read().decode("utf-8", "replace")[:400]
        raise ToolError("%s answered %s: %s" % (urllib.parse.urlparse(url).netloc, e.code, detail))
    except (urllib.error.URLError, OSError) as e:
        raise ToolError("Could not reach %s: %s" % (urllib.parse.urlparse(url).netloc, e))
    if raw: return payload
    return json.loads(payload) if payload else {}


_google_cache = {"token": None, "until": 0}


def google_access():
    if _google_cache["token"] and _google_cache["until"] > time.time() + 30: return _google_cache["token"]
    g = load().get("google", {})
    if not google_ready(): raise ToolError("Google is not set up. Run: python3 connectors.py setup-google client.json")
    form = urllib.parse.urlencode({"client_id": g["client_id"], "client_secret": g["client_secret"], "refresh_token": g["refresh_token"], "grant_type": "refresh_token"}).encode()
    out = http("POST", GOOGLE_TOKEN, {"Content-Type": "application/x-www-form-urlencoded"}, form)
    _google_cache.update(token=out["access_token"], until=time.time() + int(out.get("expires_in", 3000)))
    return _google_cache["token"]


def google(method, url, body=None, raw=False, headers=None):
    return http(method, url, dict({"Authorization": "Bearer " + google_access()}, **({"Content-Type": "application/json"} if isinstance(body, dict) else {}), **(headers or {})), body, raw)


def github(method, path, body=None, raw=False, accept="application/vnd.github+json"):
    token = github_token()
    if not token: raise ToolError("GitHub is not set up. Run: python3 connectors.py setup-github")
    if not path.startswith("/"): raise ToolError("path must start with /")
    return http(method, "https://api.github.com" + path, {"Authorization": "Bearer " + token, "Accept": accept, "X-GitHub-Api-Version": "2022-11-28", "User-Agent": "MonoClone-connectors"}, body, raw)


# ---------- Gmail ----------
def header(msg, name):
    return next((h["value"] for h in msg.get("payload", {}).get("headers", []) if h["name"].lower() == name.lower()), "")


def text_of(part):
    """Plain text of a Gmail message part; falls back to HTML with tags removed."""
    found = {"plain": [], "html": []}
    def walk(p):
        mime, data = p.get("mimeType", ""), p.get("body", {}).get("data")
        if data and mime in ("text/plain", "text/html"):
            raw = base64.urlsafe_b64decode(data + "=" * (-len(data) % 4)).decode("utf-8", "replace")
            found["plain" if mime == "text/plain" else "html"].append(raw)
        for sub in p.get("parts", []) or []: walk(sub)
    walk(part)
    if found["plain"]: return "\n".join(found["plain"]).strip()
    stripped = re.sub(r"<(script|style)[\s\S]*?</\1>", "", "\n".join(found["html"]), flags=re.I)
    return html.unescape(re.sub(r"<[^>]+>", "", re.sub(r"<br\s*/?>|</p>", "\n", stripped, flags=re.I))).strip()


def gmail_search(query="", max_results=10):
    n = max(1, min(int(max_results), 25))
    listed = google("GET", "https://gmail.googleapis.com/gmail/v1/users/me/messages?" + urllib.parse.urlencode({"q": query, "maxResults": n}))
    rows = []
    for m in listed.get("messages", []):
        full = google("GET", "https://gmail.googleapis.com/gmail/v1/users/me/messages/%s?format=metadata&metadataHeaders=From&metadataHeaders=Subject&metadataHeaders=Date" % m["id"])
        rows.append({"id": m["id"], "threadId": m.get("threadId"), "from": header(full, "From"), "subject": header(full, "Subject"), "date": header(full, "Date"), "snippet": html.unescape(full.get("snippet", ""))})
    return rows or "No messages found."


def gmail_read(id):
    m = google("GET", "https://gmail.googleapis.com/gmail/v1/users/me/messages/%s?format=full" % urllib.parse.quote(id, safe=""))
    names = [p["filename"] for p in m.get("payload", {}).get("parts", []) or [] if p.get("filename")]
    return {"id": m["id"], "from": header(m, "From"), "to": header(m, "To"), "cc": header(m, "Cc"), "subject": header(m, "Subject"), "date": header(m, "Date"), "attachments": names, "body": text_of(m.get("payload", {}))}


def mime_message(to, subject, body, cc=""):
    for value in (to, subject, cc):
        if re.search(r"[\r\n]", value or ""): raise ToolError("Header values cannot contain line breaks.")
    lines = ["To: " + to] + (["Cc: " + cc] if cc else []) + ["Subject: " + subject if subject.isascii() else "Subject: =?utf-8?B?%s?=" % base64.b64encode(subject.encode()).decode(),
             "MIME-Version: 1.0", 'Content-Type: text/plain; charset="utf-8"', "Content-Transfer-Encoding: base64", "", base64.b64encode(body.encode()).decode()]
    return base64.urlsafe_b64encode("\r\n".join(lines).encode()).decode()


def gmail_create_draft(to, subject, body, cc=""):
    out = google("POST", "https://gmail.googleapis.com/gmail/v1/users/me/drafts", {"message": {"raw": mime_message(to, subject, body, cc)}})
    return {"draftId": out.get("id"), "note": "Draft saved in Gmail. Nothing was sent."}


def gmail_send(to, subject, body, cc=""):
    out = google("POST", "https://gmail.googleapis.com/gmail/v1/users/me/messages/send", {"raw": mime_message(to, subject, body, cc)})
    return {"id": out.get("id"), "note": "Sent."}


# ---------- Drive ----------
EXPORTS = {"application/vnd.google-apps.document": "text/plain", "application/vnd.google-apps.spreadsheet": "text/csv", "application/vnd.google-apps.presentation": "text/plain", "application/vnd.google-apps.drawing": "image/svg+xml"}


def drive_search(query, max_results=10):
    """`query` is plain words, or Drive's own syntax such as: name contains 'budget' and mimeType = 'application/pdf'."""
    q = query if re.search(r"\b(contains|=|!=|in|and|or|not)\b|'", query) else "fullText contains '%s'" % query.replace("\\", "\\\\").replace("'", "\\'")
    out = google("GET", "https://www.googleapis.com/drive/v3/files?" + urllib.parse.urlencode({"q": q + " and trashed = false", "pageSize": max(1, min(int(max_results), 50)), "fields": "files(id,name,mimeType,modifiedTime,owners(displayName),webViewLink)", "orderBy": "modifiedTime desc"}))
    return out.get("files") or "No files found."


def drive_read(file_id):
    fid = urllib.parse.quote(file_id, safe="")
    meta = google("GET", "https://www.googleapis.com/drive/v3/files/%s?fields=id,name,mimeType,size" % fid)
    mime = meta.get("mimeType", "")
    if mime in EXPORTS: data = google("GET", "https://www.googleapis.com/drive/v3/files/%s/export?mimeType=%s" % (fid, urllib.parse.quote(EXPORTS[mime])), raw=True)
    elif mime.startswith("text/") or mime in ("application/json", "application/xml", "application/javascript"):
        data = google("GET", "https://www.googleapis.com/drive/v3/files/%s?alt=media" % fid, raw=True)
    else: return {"name": meta.get("name"), "mimeType": mime, "note": "This file type cannot be shown as text. Open it from Drive."}
    return {"name": meta.get("name"), "mimeType": mime, "text": data.decode("utf-8", "replace")}


def drive_create_file(name, content, mime_type="text/plain", folder_id=""):
    meta = {"name": name, **({"parents": [folder_id]} if folder_id else {})}
    boundary = "monoclone" + str(int(time.time() * 1000))
    body = ("--%s\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n%s\r\n--%s\r\nContent-Type: %s\r\n\r\n%s\r\n--%s--" % (boundary, json.dumps(meta), boundary, mime_type, content, boundary)).encode()
    out = google("POST", "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,name,webViewLink", body, headers={"Content-Type": "multipart/related; boundary=" + boundary})
    return out


# ---------- GitHub ----------
def repo(value):
    if not re.fullmatch(r"[\w.-]+/[\w.-]+", value or ""): raise ToolError("repo must look like owner/name")
    return value


def github_get(path):
    """Read-only GET against api.github.com, for anything the other GitHub tools do not cover."""
    return github("GET", path)


def github_list_issues(repo_name, state="open", per_page=20):
    rows = github("GET", "/repos/%s/issues?state=%s&per_page=%d" % (repo(repo_name), urllib.parse.quote(state), max(1, min(int(per_page), 50))))
    return [{"number": r["number"], "title": r["title"], "state": r["state"], "user": r["user"]["login"], "pullRequest": "pull_request" in r, "url": r["html_url"]} for r in rows]


def github_get_issue(repo_name, number):
    i = github("GET", "/repos/%s/issues/%d" % (repo(repo_name), int(number)))
    comments = github("GET", "/repos/%s/issues/%d/comments?per_page=30" % (repo(repo_name), int(number)))
    return {"number": i["number"], "title": i["title"], "state": i["state"], "user": i["user"]["login"], "body": i.get("body") or "", "labels": [l["name"] for l in i.get("labels", [])], "url": i["html_url"],
            "comments": [{"user": c["user"]["login"], "body": c.get("body") or ""} for c in comments]}


def github_create_issue(repo_name, title, body=""):
    i = github("POST", "/repos/%s/issues" % repo(repo_name), {"title": title, "body": body})
    return {"number": i["number"], "url": i["html_url"]}


def github_comment(repo_name, number, body):
    c = github("POST", "/repos/%s/issues/%d/comments" % (repo(repo_name), int(number)), {"body": body})
    return {"url": c["html_url"]}


def github_list_pulls(repo_name, state="open"):
    rows = github("GET", "/repos/%s/pulls?state=%s&per_page=30" % (repo(repo_name), urllib.parse.quote(state)))
    return [{"number": r["number"], "title": r["title"], "user": r["user"]["login"], "head": r["head"]["ref"], "base": r["base"]["ref"], "draft": r.get("draft", False), "url": r["html_url"]} for r in rows]


def github_get_pull(repo_name, number, include_diff=False):
    r = github("GET", "/repos/%s/pulls/%d" % (repo(repo_name), int(number)))
    out = {"number": r["number"], "title": r["title"], "state": r["state"], "merged": r.get("merged"), "user": r["user"]["login"], "body": r.get("body") or "", "changedFiles": r.get("changed_files"), "url": r["html_url"]}
    if include_diff: out["diff"] = github("GET", "/repos/%s/pulls/%d" % (repo(repo_name), int(number)), raw=True, accept="application/vnd.github.diff").decode("utf-8", "replace")
    return out


def github_get_file(repo_name, path, ref=""):
    url = "/repos/%s/contents/%s%s" % (repo(repo_name), urllib.parse.quote(path.lstrip("/")), "?ref=" + urllib.parse.quote(ref) if ref else "")
    r = github("GET", url)
    if isinstance(r, list): return [{"name": e["name"], "type": e["type"], "path": e["path"]} for e in r]
    return {"path": r["path"], "size": r["size"], "text": base64.b64decode(r.get("content", "")).decode("utf-8", "replace") if r.get("encoding") == "base64" else ""}


def github_search_code(query):
    out = github("GET", "/search/code?q=" + urllib.parse.quote(query) + "&per_page=15")
    return [{"repo": i["repository"]["full_name"], "path": i["path"], "url": i["html_url"]} for i in out.get("items", [])]


def github_search_repos(query):
    out = github("GET", "/search/repositories?q=" + urllib.parse.quote(query) + "&per_page=10")
    return [{"name": i["full_name"], "description": i.get("description"), "stars": i["stargazers_count"], "url": i["html_url"]} for i in out.get("items", [])]


S = lambda desc, **props: {"type": "object", "description": desc, "properties": {k: {"type": v[0], "description": v[1]} for k, v in props.items()}, "required": [k for k, v in props.items() if len(v) < 3]}
# name: (function, google|github, writes, description, schema)
TOOLS = {
    "gmail_search": (gmail_search, "google", False, "Search Gmail with Gmail search syntax (from:, subject:, newer_than:2d, is:unread ...).", S("", query=("string", "Gmail search query"), max_results=("integer", "1 to 25", 1))),
    "gmail_read": (gmail_read, "google", False, "Read one Gmail message by id (from gmail_search).", S("", id=("string", "Message id"))),
    "gmail_create_draft": (gmail_create_draft, "google", True, "Save a draft email in Gmail. Nothing is sent.", S("", to=("string", "Recipient address"), subject=("string", "Subject"), body=("string", "Plain text body"), cc=("string", "Cc addresses", 1))),
    "gmail_send": (gmail_send, "google", True, "Send an email from the user's Gmail. Only use when the user asked to send.", S("", to=("string", "Recipient address"), subject=("string", "Subject"), body=("string", "Plain text body"), cc=("string", "Cc addresses", 1))),
    "drive_search": (drive_search, "google", False, "Search Google Drive by words, or by Drive query syntax.", S("", query=("string", "Words or Drive query"), max_results=("integer", "1 to 50", 1))),
    "drive_read": (drive_read, "google", False, "Read a Google Drive file as text (Docs, Sheets as CSV, Slides, text files).", S("", file_id=("string", "Drive file id"))),
    "drive_create_file": (drive_create_file, "google", True, "Create a new file in Google Drive.", S("", name=("string", "File name"), content=("string", "File content"), mime_type=("string", "Default text/plain", 1), folder_id=("string", "Parent folder id", 1))),
    "github_search_repos": (github_search_repos, "github", False, "Search GitHub repositories.", S("", query=("string", "Search query"))),
    "github_search_code": (github_search_code, "github", False, "Search code on GitHub (add repo:owner/name to limit).", S("", query=("string", "Search query"))),
    "github_list_issues": (github_list_issues, "github", False, "List issues (and pull requests) of a repository.", S("", repo_name=("string", "owner/name"), state=("string", "open, closed or all", 1), per_page=("integer", "1 to 50", 1))),
    "github_get_issue": (github_get_issue, "github", False, "Read an issue with its comments.", S("", repo_name=("string", "owner/name"), number=("integer", "Issue number"))),
    "github_create_issue": (github_create_issue, "github", True, "Open a new issue.", S("", repo_name=("string", "owner/name"), title=("string", "Title"), body=("string", "Text", 1))),
    "github_comment": (github_comment, "github", True, "Comment on an issue or pull request.", S("", repo_name=("string", "owner/name"), number=("integer", "Number"), body=("string", "Comment"))),
    "github_list_pulls": (github_list_pulls, "github", False, "List pull requests.", S("", repo_name=("string", "owner/name"), state=("string", "open, closed or all", 1))),
    "github_get_pull": (github_get_pull, "github", False, "Read a pull request, optionally with its diff.", S("", repo_name=("string", "owner/name"), number=("integer", "Pull request number"), include_diff=("boolean", "Include the diff", 1))),
    "github_get_file": (github_get_file, "github", False, "Read a file or list a folder in a repository.", S("", repo_name=("string", "owner/name"), path=("string", "Path in the repository"), ref=("string", "Branch, tag or commit", 1))),
    "github_get": (github_get, "github", False, "Read-only GET on api.github.com, for anything else, for example /repos/owner/name/actions/runs.", S("", path=("string", "Path starting with /"))),
}
READ_ONLY = sorted("mcp__monoclone__" + n for n, t in TOOLS.items() if not t[2])


def tool_list():
    have = configured()
    return [{"name": n, "description": t[3], "inputSchema": t[4]} for n, t in TOOLS.items() if have.get(t[1])]


def call(name, args):
    if name not in TOOLS: raise ToolError("Unknown tool " + name)
    fn, service = TOOLS[name][0], TOOLS[name][1]
    if not configured().get(service): raise ToolError("%s is not set up. Run python3 connectors.py setup-%s" % (service.title(), service))
    out = fn(**{k: v for k, v in (args or {}).items() if k in fn.__code__.co_varnames[:fn.__code__.co_argcount]})
    text = out if isinstance(out, str) else json.dumps(out, indent=1, ensure_ascii=False)
    return text if len(text) <= MAX_OUT else text[:MAX_OUT] + "\n[cut: %d more characters]" % (len(text) - MAX_OUT)


# ---------- MCP over stdio ----------
def handle(msg):
    method, mid = msg.get("method"), msg.get("id")
    if mid is None: return None  # notifications such as notifications/initialized
    def ok(result): return {"jsonrpc": "2.0", "id": mid, "result": result}
    if method == "initialize":
        return ok({"protocolVersion": msg.get("params", {}).get("protocolVersion", "2025-03-26"), "capabilities": {"tools": {}}, "serverInfo": {"name": "monoclone", "version": "1.61"}})
    if method == "ping": return ok({})
    if method == "tools/list": return ok({"tools": tool_list()})
    if method == "tools/call":
        p = msg.get("params", {})
        try: return ok({"content": [{"type": "text", "text": call(p.get("name"), p.get("arguments"))}]})
        except ToolError as e: return ok({"isError": True, "content": [{"type": "text", "text": str(e)}]})
        except (TypeError, KeyError, ValueError) as e: return ok({"isError": True, "content": [{"type": "text", "text": "Bad arguments: %s" % e}]})
    return {"jsonrpc": "2.0", "id": mid, "error": {"code": -32601, "message": "Method not found"}}


def serve():
    for line in sys.stdin:
        line = line.strip()
        if not line: continue
        try: reply = handle(json.loads(line))
        except ValueError: reply = {"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "Parse error"}}
        if reply is not None:
            sys.stdout.write(json.dumps(reply) + "\n"); sys.stdout.flush()


def mcp_config(python="python3"):
    """Server entry for `claude --mcp-config` and for Codex `-c mcp_servers.monoclone...`."""
    return {"command": python, "args": [os.path.abspath(__file__)]}


# ---------- setup ----------
def setup_github(token=None):
    token = token or os.environ.get("GITHUB_TOKEN") or github_token()
    if not token: sys.exit("Pass a token (a fine-grained personal access token), set GITHUB_TOKEN, or sign in with `gh auth login`.")
    data = load(); data["github"] = {"token": token}; save(data)
    me = github("GET", "/user")
    print("GitHub ready as", me["login"])


def setup_google(client_file):
    with open(client_file) as f: raw = json.load(f)
    c = raw.get("installed") or raw.get("web") or raw
    result = {}
    class Callback(http.server.BaseHTTPRequestHandler):
        def log_message(self, *a): pass
        def do_GET(self):
            q = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            result.update({k: v[0] for k, v in q.items()})
            self.send_response(200); self.send_header("Content-Type", "text/plain"); self.end_headers()
            self.wfile.write(b"MonoClone is connected to Google. You can close this tab.")
    srv = http.server.HTTPServer(("127.0.0.1", 0), Callback)
    redirect = "http://127.0.0.1:%d" % srv.server_port
    state = base64.urlsafe_b64encode(os.urandom(12)).decode()
    url = GOOGLE_AUTH + "?" + urllib.parse.urlencode({"client_id": c["client_id"], "redirect_uri": redirect, "response_type": "code", "scope": " ".join(GOOGLE_SCOPES), "access_type": "offline", "prompt": "consent", "state": state})
    print("Open this address and approve access:\n" + url)
    try: webbrowser.open(url)
    except Exception: pass
    srv.timeout = 5
    deadline = time.time() + 300
    while "code" not in result and "error" not in result and time.time() < deadline:
        srv.handle_request()
    srv.server_close()
    if result.get("state") != state or "code" not in result: sys.exit("Sign-in did not finish: %s" % result.get("error", "no code"))
    form = urllib.parse.urlencode({"code": result["code"], "client_id": c["client_id"], "client_secret": c["client_secret"], "redirect_uri": redirect, "grant_type": "authorization_code"}).encode()
    tok = http("POST", GOOGLE_TOKEN, {"Content-Type": "application/x-www-form-urlencoded"}, form)
    if not tok.get("refresh_token"): sys.exit("Google gave no refresh token. Remove MonoClone at myaccount.google.com/permissions and try again.")
    data = load(); data["google"] = {"client_id": c["client_id"], "client_secret": c["client_secret"], "refresh_token": tok["refresh_token"]}; save(data)
    print("Google ready (Gmail and Drive).")


def main(argv):
    cmd = argv[1] if len(argv) > 1 else "serve"
    if cmd == "serve": serve()
    elif cmd == "setup-github": setup_github(argv[2] if len(argv) > 2 else None)
    elif cmd == "setup-google":
        if len(argv) < 3: sys.exit("Usage: connectors.py setup-google client.json")
        setup_google(argv[2])
    elif cmd == "status":
        have = configured()
        print("GitHub:", "ready" if have["github"] else "not set up (setup-github)")
        print("Google (Gmail, Drive):", "ready" if have["google"] else "not set up (setup-google)")
    else: sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv)
