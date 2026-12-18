"""Two small things added to chats: the note for messages sent from a phone (with screenshots), and keeping
confidence tags such as [confirmed] out of stories. Standard library only."""
import json, os, re, tempfile
import images

# ---------- messages sent from a phone ----------
PHONE_NOTE = ("<phone_user>\n"
    "The user is reading this on their phone and cannot see this computer's screen. When your work has something to "
    "look at (a page, an app, a game, a chart, a design, a layout fix), take a screenshot of the real result and show it "
    "in your reply as ![what it shows](/absolute/path/to/screenshot.png). Save it in /tmp. "
    "For web pages, google-chrome --headless=new --window-size=390,844 --screenshot=/tmp/shot.png <url> works. "
    "Only show screenshots you really took. If you could not take one, say so in one line.\n"
    "</phone_user>")

def can_screenshot(provider, permission):
    """Only agents that can run a command get the note; others would have to make a picture up."""
    if provider == "codex": return True
    if provider == "claude": return permission in ("auto", "autoEdits", "full")
    return permission == "full"

LOCAL_PICTURE = re.compile(r"!?\[([^\]\n]*)\]\((?:file://)?((?:/|~/)[^)\n]+?\.(?:png|jpe?g|webp|gif))\)", re.I)
MAGIC = (b"\x89PNG", b"\xff\xd8\xff", b"GIF8", b"RIFF")

def attach_pictures(text, folder):
    """Copies pictures a reply points to into the chat's picture store, so every device can show them.
    Only real picture files inside the chat's folder or the temp folder are taken."""
    roots = [os.path.realpath(r) + os.sep for r in (folder, tempfile.gettempdir(), "/tmp") if r and os.path.isdir(r)]
    # The home folder itself is too wide: a reply must not be able to pull any picture off the computer.
    roots = [r for r in roots if r != os.path.realpath(os.path.expanduser("~")) + os.sep]
    seen = set(images.LINK.findall(text))
    def swap(m):
        path = os.path.realpath(os.path.expanduser(m.group(2)))
        if not any(path.startswith(r) for r in roots): return m.group(0)
        try:
            if os.path.getsize(path) > 25 * 1024 * 1024: return m.group(0)
            with open(path, "rb") as f: data = f.read()
        except OSError: return m.group(0)
        if not data.startswith(MAGIC): return m.group(0)
        name = images.save(data, os.path.splitext(path)[1].lstrip("."))
        if name in seen: return ""
        seen.add(name)
        return "![%s](mc-image:%s)" % (m.group(1) or "screenshot", name)
    return LOCAL_PICTURE.sub(swap, text)

# ---------- stories ----------
STORY_NOTE = ("The user is asking for fiction. Write only the story itself, as plain prose. Do not add bracketed tags such as "
    "[confirmed], [likely], [speculation], [unverified] or [fictional], no labels, no placeholders in square brackets and no notes "
    "about accuracy. This replaces any earlier instruction to tag claims.")
FICTION = re.compile(r"\b(story|stories|storytime|tale|fiction|fictional|fictonal|role-?play|rp|fanfic(tion)?|poem|screenplay|once upon a time)\b", re.I)

def is_story(user_messages):
    """True when the newest message asks for fiction, or carries on one asked for a little earlier."""
    if not user_messages: return False
    latest = user_messages[-1].strip()
    if FICTION.search(latest): return True
    return not latest.endswith("?") and any(FICTION.search(t) for t in user_messages[-7:-1])

TAG = re.compile(r"[ \t]?\*{0,2}\[\s*(confirmed|likely|speculation|speculative|unverified|fiction|fictional|fictonal)\s*\]\*{0,2}[ \t]?", re.I)

class TagStripper:
    """Removes the tags from a reply as it streams in, even when one is split across pieces."""
    def __init__(self): self.held, self.last = "", "\n"
    def feed(self, piece):
        self.held += piece
        # Hold back anything that could still turn into a tag: from the last unclosed "[" (and the space or stars before it).
        cut = len(self.held)
        at = self.held.rfind("[")
        if at >= 0 and "]" not in self.held[at:] and len(self.held) - at <= 20: cut = at
        while cut and self.held[cut - 1] in " \t*": cut -= 1
        # A finished tag at the very end waits too: the stars or space after it belong to it.
        for m in TAG.finditer(self.held):
            if m.end() >= cut and m.start() < cut: cut = m.start()
            elif m.end() == len(self.held): cut = min(cut, m.start())
        ready, self.held = self.held[:cut], self.held[cut:]
        return self._clean(ready)
    def end(self):
        ready, self.held = self.held, ""
        return self._clean(ready)
    def _clean(self, text):
        if not text: return ""
        def swap(m):
            before = text[m.start() - 1] if m.start() else self.last
            after = text[m.end()] if m.end() < len(text) else ""
            # Keep one space when the tag sat between two words.
            return " " if (m.group(0)[0] in " \t" and m.group(0)[-1] in " \t" and before not in " \n" and after not in "\n") else ""
        out = TAG.sub(swap, text)
        if out: self.last = out[-1]
        return out

# ---------- questions from the model (same rules as AskUser.swift on the Mac) ----------
ASK_NOTE = ('If you need the user to decide something before you can continue, end your reply with exactly one block like '
    '<ask>{"question":"Which color?","options":["Red","Blue"]}</ask> and stop there. The app shows it as a popup and sends the choice back '
    'as the next message. For yes or no use options ["Yes","No"]. Give 2 to 4 short options. Ask only when you truly need the answer. '
    'If a sub-agent you started has a question for the user, ask it this way yourself.')
ASK_BLOCK = re.compile(r"<ask>(.*?)</ask>", re.S)

def strip_ask(text):
    """The text without question blocks, including one still being written."""
    if "<" not in text: return text
    out = ASK_BLOCK.sub("", text)
    at = out.find("<ask>")
    if at >= 0: out = out[:at]
    for n in range(4, 0, -1):          # "<a", "<as", "<ask" still arriving
        if out.endswith("<ask>"[:n]): out = out[:-n]; break
    return out.strip()

def parse_ask(body):
    body = body.strip()
    if body.startswith("```"): body = "\n".join(l for l in body.split("\n")[1:] if not l.startswith("```"))
    try:
        j = json.loads(body)
    except ValueError:
        j = None
    if isinstance(j, dict) and isinstance(j.get("question"), str) and j["question"].strip():
        raw = j.get("options") or j.get("choices") or []
        opts = [(o if isinstance(o, str) else (o.get("label") if isinstance(o, dict) else None)) for o in raw if o]
        opts = [o.strip()[:120] for o in opts if isinstance(o, str) and o.strip()]
        return {"question": j["question"].strip(), "options": opts[:6]}
    return {"question": body, "options": []} if body else None

def extract_ask(text):
    """(text without question blocks, the last complete question or None)."""
    found = ASK_BLOCK.findall(text or "")
    if not found or not found[-1].strip(): return text, None
    return strip_ask(text), parse_ask(found[-1])
