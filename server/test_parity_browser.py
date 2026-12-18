"""Phone web page and your server desktop page, liquid-glass UI: the glass composer [dots][text][send], the one
three-dots menu, the centered model pill, incognito circle only on empty chats, thumbnails inside the box, the home
greeting, no Auto-pick/Autoroute anywhere, phone Settings as rows with sub pages, signed-out send keeps the text.
Also the older parity features (question card, messages joining a running reply, /btw, clipboard pictures).
Real headless Chrome, server mocked, nothing leaves the machine.
Needs Playwright (python3 -m venv /tmp/pw3 && /tmp/pw3/bin/pip install playwright) and Google Chrome (channel path below).
Run:  /tmp/pw3/bin/python server/test_parity_browser.py   (screenshots go to /tmp/mc-parity-*.png)"""
import json, os, sys
from playwright.sync_api import sync_playwright

WEB = os.path.join(os.path.dirname(os.path.abspath(__file__)), "web")
CHROME = os.environ.get("CHROME_PATH", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
MODEL = {"id": "sonnet", "name": "Claude Sonnet", "provider": "claude"}
LOCAL = {"id": "gpt-oss:20b", "name": "gpt-oss:20b", "provider": "ollama", "thinkingValues": ["low", "medium", "high"]}

# /api/chat answers with a stream the test feeds by hand (window.__feed / window.__end), so a reply can stay "running".
CONTROLLED_CHAT = """
(() => {
  const real = window.fetch.bind(window);
  window.__chats = []; window.__steers = [];
  window.__feed = ev => window.__ctl.enqueue(new TextEncoder().encode("data: " + JSON.stringify(ev) + "\\n\\n"));
  window.__end = () => { window.__feed({ t: "done" }); window.__ctl.close(); };
  window.fetch = (url, opt = {}) => {
    const path = String(url);
    if (path.startsWith("/api/chat")) {
      window.__chats.push(JSON.parse(opt.body));
      const body = new ReadableStream({ start(c) { window.__ctl = c; } });
      return Promise.resolve(new Response(body, { headers: { "Content-Type": "text/event-stream" } }));
    }
    if (path.startsWith("/api/jobs/")) {
      (window.__attaches = window.__attaches || []).push(path);
      const body = new ReadableStream({ start(c) { window.__ctl = c; } });
      return Promise.resolve(new Response(body, { headers: { "Content-Type": "text/event-stream" } }));
    }
    if (path.startsWith("/api/steer/cancel")) { window.__steers.push(JSON.parse(opt.body)); return Promise.resolve(new Response(JSON.stringify({ ok: !!window.__cancelOk }), { headers: { "Content-Type": "application/json" } })); }
    if (path.startsWith("/api/steer")) { window.__steers.push(JSON.parse(opt.body)); return Promise.resolve(new Response(JSON.stringify({ ok: !!window.__steerOk }), { headers: { "Content-Type": "application/json" } })); }
    return real(url, opt);
  };
})();
"""


def serve(seen):
    def route(r):
        req = r.request
        path = req.url.split("localhost:8787", 1)[1].split("?")[0]
        if not path.startswith("/api/"):
            f = os.path.join(WEB, "index.html" if path == "/" else path.lstrip("/"))
            return r.fulfill(path=f) if os.path.isfile(f) else r.fulfill(status=404)
        if path == "/api/prefs":
            if req.method == "PUT": seen["prefs"].append(json.loads(req.post_data)); return r.fulfill(json={"enabled": [], "favorites": [], "folders": ["/tmp"], "prompts": {}, "projects": []})
            return r.fulfill(json={"enabled": [], "favorites": [], "folders": ["/tmp"], "prompts": {}, "settings": {}, "projects": seen.get("projects", [])})
        if path == "/api/models": return r.fulfill(json={"claude": [MODEL], "codex": [], "ollama": [LOCAL], "openrouter": [], "codexLevels": [], "planMode": True, "webSearch": True})
        if path == "/api/search": seen.setdefault("searches", []).append(req.url); return r.fulfill(json={"hits": [{"id": "orphan", "speaker": "You", "snippet": "feed the pigeons"}]})
        if path == "/api/sessions": return r.fulfill(json={"sessions": seen.get("list", []), "now": 1})
        if path.startswith("/api/sessions/"):
            if req.method == "PUT": seen["puts"].append(json.loads(req.post_data)); return r.fulfill(json={"kept": "client"})
            sid = path.rsplit("/", 1)[1]
            return r.fulfill(json=seen["server"].get(sid, {})) if sid in seen["server"] else r.fulfill(status=404, json={"error": "no such session"})
        if path == "/api/desktop/files":
            return r.fulfill(json=[{"name": "Read me & notes.md", "dir": False}])
        if path == "/api/desktop/file":
            if "path=Read%20me%20%26%20notes.md" not in req.url:
                return r.fulfill(status=400, json={"error": "Path was not encoded correctly"})
            return r.fulfill(json={"text": "Workspace preview"})
        if path == "/api/desktop/approve":
            seen.setdefault("approvals", []).append(json.loads(req.post_data))
            return r.fulfill(json={"ok": True})
        if path == "/api/desktop/info": return r.fulfill(json={"home": "/home/user"})
        if path == "/api/desktop/team": return r.fulfill(json=[])
        if path == "/api/credits": return r.fulfill(json={"left": 7.5, "total": 10})
        if path.startswith("/api/images/file/"):
            if req.method == "PUT":
                seen.setdefault("pictures", []).append((path.rsplit("/", 1)[1], req.post_data_buffer))
                return r.fulfill(json={"ok": True})
            return r.fulfill(path=os.path.join(WEB, "monoclone-icon.png"), content_type="image/png")
        if path == "/api/usage": return r.fulfill(json=seen.get("usage", {}))
        if path == "/api/usage/accounts": return r.fulfill(json={"accounts": seen.get("accounts", [])})
        if path == "/api/slash": return r.fulfill(body="[]", content_type="application/json")
        return r.fulfill(json={})
    return route


def paste_picture(page, check, seen, field, preview, submit):
    page.focus(field)
    text_paste_allowed = page.evaluate("""selector => {
        const clipboard = new DataTransfer();
        clipboard.setData("text/plain", "Plain text");
        return document.querySelector(selector).dispatchEvent(new ClipboardEvent("paste", {
            clipboardData: clipboard, bubbles: true, cancelable: true
        }));
    }""", field)
    check(text_paste_allowed, "ordinary text paste was intercepted")
    image_paste_allowed = page.evaluate("""async selector => {
        const asset = await (await fetch("/monoclone-icon.png")).blob();
        const clipboard = new DataTransfer();
        clipboard.items.add(new File([asset], "clipboard.png", {type: "image/png"}));
        return document.querySelector(selector).dispatchEvent(new ClipboardEvent("paste", {
            clipboardData: clipboard, bubbles: true, cancelable: true
        }));
    }""", field)
    check(not image_paste_allowed, "image paste was not handled")
    page.wait_for_selector(preview)
    check(len(seen.get("pictures", [])) == 1, "clipboard image wasn't uploaded")
    name, data = seen["pictures"][0]
    check(data.startswith(bytes.fromhex("ffd8")), "uploaded clipboard image was not a JPEG")
    next_request = page.evaluate("window.__chats.length") + 1
    page.locator(submit).click()
    page.wait_for_function(f"window.__chats.length === {next_request}")
    check(page.evaluate("window.__chats.at(-1).prompt") == f"![picture](mc-image:{name})", "clipboard image wasn't sent on its own")
    page.evaluate("window.__end()")
    page.wait_for_function("!S.running[S.sel]")


def phone(p, problems):
    seen = {"prefs": [], "puts": [], "server": {}}
    browser = p.chromium.launch(executable_path=CHROME, headless=True)
    page = browser.new_page(viewport={"width": 390, "height": 844}, has_touch=True)
    errors = []
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.route("http://localhost:8787/**", serve(seen))
    page.add_init_script("localStorage.setItem('mc.token', JSON.stringify('t')); localStorage.setItem('mc.look', JSON.stringify({trail:false}))")
    page.add_init_script(CONTROLLED_CHAT)
    page.goto("http://localhost:8787/")
    page.wait_for_selector("#in")
    check = lambda ok, what: ok or problems.append("phone: " + what)

    # new UI: glass box [dots][text][send], model pill centered in the top bar, incognito circle beside the dots
    check(page.locator(".box.glass .crow > .lb [data-act=menu]").count() == 1 and page.locator(".box.glass .crow > #in").count() == 1 and page.locator(".box.glass .crow > .send").count() == 1, "composer is not one glass box [dots][text][send]")
    order = page.evaluate("""() => { const x = s => document.querySelector(s).getBoundingClientRect(); return [x('[data-act=menu]').left, x('#in').left, x('.send').left]; }""")
    check(order == sorted(order), "composer order is not dots, text, send")
    check(page.locator('.crow [data-act="incogtoggle"]').count() == 1, "incognito circle missing on an empty chat")
    check(page.locator(".send:disabled").count() == 1, "send is not dim on an empty box")
    pill = page.evaluate("""() => { const r = document.querySelector('.top [data-act=model]').getBoundingClientRect(); return [r.left + r.width / 2, innerWidth / 2]; }""")
    check(abs(pill[0] - pill[1]) < 3, f"model pill is not centered in the top bar {pill}")
    check(page.locator("#chips, .chips, [data-act=jev], [data-act=autoroute], [data-act=incognito]").count() == 0, "removed chips or routing controls are back")
    check("Auto" not in page.inner_text("#app"), "the word Auto is shown on the empty phone page")
    page.click('[data-act="menu"]')
    names = page.locator(".menu .mrow .mn").all_inner_texts()
    check(names[:1] == ["Photo Library"] and "Permissions" in names and "Plan mode" in names and not any("uto" in n for n in names), f"phone three-dots menu rows wrong: {names}")
    check(page.locator(".menu").count() == 1, "the three-dots button should open exactly one menu")
    check("Persistent mode" in names and page.locator('.menu [data-act="mm:persistent"]').is_enabled(), f"phone menu needs a working Persistent mode row: {names}")
    page.screenshot(path="/tmp/mc-parity-phone-menu.png")
    page.click('.menu [data-act="mm:persistent"]')
    check(page.evaluate("!!S.persistent[S.sel]") and page.locator("[data-testid=finish-button]").count() == 1, "Persistent mode did not turn on with a Finish pill")
    page.click('[data-act="menu"]')
    check(page.locator('.menu [data-act="mm:persistent"] .mc').count() == 1, "Persistent mode row has no checkmark while on")
    page.screenshot(path="/tmp/mc-parity-phone-persistent.png")
    page.click('[data-act="closemenu"]', position={"x": 5, "y": 5})
    page.click("[data-testid=finish-button]")
    check(not page.evaluate("!!S.persistent[S.sel]") and page.locator("[data-testid=finish-button]").count() == 0, "Finish did not end Persistent mode")
    page.wait_for_function("() => document.querySelector('.toast')?.textContent.includes('Persistent mode off')")
    page.click('[data-act="menu"]')
    page.click('.menu [data-act="mm:persistent"]')
    page.fill("#in", "finish"); page.dispatch_event("#in", "input"); page.click(".send")
    check(not page.evaluate("!!S.persistent[S.sel]"), "typing finish did not end Persistent mode")
    page.wait_for_selector(".toast", state="detached")
    page.click('[data-act="menu"]')
    page.click('[data-act="closemenu"]', position={"x": 5, "y": 5})
    page.fill("#in", "x"); page.dispatch_event("#in", "input")
    check(page.locator(".send:not(:disabled)").count() == 1 and "ready" in page.get_attribute(".send", "class"), "send does not light up with words")
    page.fill("#in", ""); page.dispatch_event("#in", "input")

    # settings: a list of rows with sub pages (Workspace is one of the rows)
    page.click('[data-act="drawer"]')
    page.click('.drawer [data-act="settings"]')
    check(page.locator(".srow").count() >= 8 and page.locator(".sheet .srow", has_text="Text size").count() == 1 and page.locator("#s-sub, #s-folders").count() == 0, "phone Settings is not a list of rows")
    page.click('[data-act="setpage:textsize"]')
    check(page.locator(".sheet .back").count() == 1 and page.locator('[data-act="textsize:l"]').count() == 1, "settings sub page has no Back or text size")
    page.screenshot(path="/tmp/mc-parity-phone-settings.png")
    page.click('[data-act="setback"]')
    check(page.locator(".srow").count() >= 8, "Back did not return to the settings list")
    page.click('[data-act="closeSheet"]', position={"x": 5, "y": 5})

    page.click('[data-act="drawer"]')
    page.fill("#chat-search", "missing chat")
    page.wait_for_selector("#drawer-chats >> text=No matching chats.")
    page.select_option("#chat-filter", "archived")
    check(page.locator("#chat-search").input_value() == "missing chat", "chat filter dropped the search")
    page.click('.drawer [data-act="settings"]')
    page.click('[data-act="openworkspace"]')
    page.get_by_role("button", name="Read me & notes.md").click()
    page.wait_for_selector(".workspace-preview >> text=Workspace preview")
    page.click('[data-act="worktab:Notes"]')
    page.fill("#workspace-notes", "Remember this")
    page.get_by_role("button", name="Done", exact=True).click()
    page.click('[data-act="drawer"]')
    page.click('.drawer [data-act="settings"]')
    page.click('[data-act="openworkspace"]')
    page.click('[data-act="worktab:Notes"]')
    check(page.locator("#workspace-notes").input_value() == "Remember this", "workspace note did not persist")
    page.get_by_role("button", name="Done", exact=True).click()

    page.fill("#in", "Pick a colour")
    page.click('[data-act="send"]')
    page.wait_for_function("window.__chats.length === 1")
    check(page.evaluate("!window.__chats[0].jev && !window.__chats[0].autoroute"), "ordinary chat requested automatic routing")
    check(page.locator('#lbtns [data-act="incogtoggle"], #lbtns [data-act="incognito"]').count() == 0, "incognito circle still shown once the chat has messages")
    check(page.locator('.crow [data-act="incogtoggle"]').count() == 0, "incognito circle still shown once the chat has messages")
    check(page.evaluate("window.__chats[0].canApprove") is True, "phone didn't advertise write review")
    page.evaluate("window.__feed({t:'approve', id:'test-write', path:'file.txt', content:'new contents'})")
    page.get_by_role("button", name="Decline", exact=True).click()
    check(seen.get("approvals") == [{"id": "test-write", "ok": False}], "decline sent the wrong approval decision")
    page.evaluate("window.__feed({t:'approve', id:'test-mcp', title:'Review connector action', path:'Save Gmail draft', content:'Test draft'})")
    page.get_by_text("Review connector action", exact=True).wait_for()
    page.get_by_role("button", name="Approve", exact=True).click()
    check(seen["approvals"][-1] == {"id": "test-mcp", "ok": True}, "phone connector approval sent the wrong decision")

    # live status note, then a message typed while it runs joins the running reply
    page.evaluate("window.__feed({t:'status', v:'Loading the model'})")
    page.wait_for_selector("text=Loading the model")
    check(page.locator('.send.stop').count() == 1, "no Stop button while running")
    page.fill("#in", "Also make it blue")
    page.dispatch_event("#in", "input")
    check(page.locator('.send.stop').count() == 0, "typing while running should turn Stop into Send")
    page.click('[data-act="send"]')
    page.wait_for_function("window.__steers.length === 1")
    check(page.evaluate("window.__steers[0].text") == "Also make it blue", "steer text wrong")
    check(page.locator(".queued").count() == 1, "queued message not shown")
    # the running reply reads it
    page.evaluate("window.__feed({t:'text', v:'Red it is.'}); window.__feed({t:'delivered', v:'Also make it blue'})")
    page.wait_for_function("document.querySelectorAll('.queued').length === 0")
    check(page.locator(".msg.user", has_text="Also make it blue").count() == 1, "delivered message not shown in the chat")

    # a question block streams in hidden, then becomes a card
    page.evaluate("""window.__feed({t:'text', v:'Blue too.\\n<ask>{"question":"Which blue?","options":["Navy","Sky"]}'})""")
    page.wait_for_timeout(150)
    check("<ask>" not in page.inner_text("#msgs") and "Which blue" not in page.inner_text("#msgs"), "half-written question block shown")
    page.evaluate("""window.__feed({t:'text', v:'</ask>'}); window.__feed({t:'replace', v:'Blue too.'}); window.__feed({t:'ask', v:{question:'Which blue?', options:['Navy','Sky']}}); window.__end()""")
    page.wait_for_selector(".ask .ask-opt")
    page.screenshot(path="/tmp/mc-parity-phone-ask.png")
    check(page.locator(".ask-opt").count() == 2, "question options missing")
    page.click(".ask-opt >> nth=1")
    page.wait_for_function("window.__chats.length === 2")
    check(page.evaluate("window.__chats[1].prompt") == "Sky", "answer not sent as the next message")
    page.evaluate("window.__feed({t:'text', v:'Sky blue.'}); window.__end()")
    page.wait_for_selector(".send:not(.stop)")
    check(page.locator(".ask").count() == 0, "question card still shown after answering")

    page.evaluate("Object.defineProperty(navigator, 'clipboard', { configurable: true, value: { writeText: async text => { window.__copied = text; } } })")
    page.locator('[data-act^="copyreply:"]').last.click()
    check(page.evaluate("window.__copied") == "Sky blue.", "copy reply did not copy the latest reply")

    # /btw: a side question in a throwaway incognito chat, shown in a card, never added to the chat
    before = page.locator("[data-message]").count()
    page.fill("#in", "/btw what is 2+2")
    page.dispatch_event("#in", "input")
    page.click('[data-act="send"]')
    page.wait_for_function("window.__chats.length === 3")
    btw = page.evaluate("window.__chats[2]")
    check(btw["incognito"] is True and btw["permission"] == "readOnly" and "Side question: what is 2+2" in btw["prompt"], "btw request wrong")
    page.evaluate("window.__feed({t:'text', v:'Four.'}); window.__end()")
    page.wait_for_selector(".btw >> text=Four.")
    check(page.locator("[data-message]").count() == before, "btw answer was added to the chat")
    page.click('[data-act="endbtw"]')
    check(page.locator(".btw").count() == 0, "btw card did not close")

    # thinking levels for a local model: a menu of levels, the chosen one is sent
    page.click('.top [data-act="model"]')
    page.click('[data-act="ptab:ollama"]')
    page.click('[data-act="pick:ollama:gpt-oss:20b"]')
    page.click('[data-act="menu"]')
    names = page.locator(".menu .mrow .mn").all_inner_texts()
    check("Thinking" in names and "Local model settings" in names, f"local model menu rows wrong: {names}")
    page.click('[data-act="mm:think"]')
    check(page.locator('[data-act^="setthink:"]').count() == 3, "thinking levels missing for a local model with levels")
    page.click('[data-act="closeSheet"]', position={"x": 5, "y": 5})
    page.click('[data-act="menu"]')
    page.click('[data-act="mm:plan"]')
    check(page.evaluate("planning()"), "Plan mode didn't turn on")
    paste_picture(page, check, seen, "#in", ".box .strip .th img", '[data-act="send"]')
    check(page.evaluate("window.__chats.at(-1).planMode && window.__chats.at(-1).permission === 'readOnly'"), "Plan mode sent writable permissions")
    check(not errors, "page errors: " + "; ".join(errors))
    browser.close()
    signed_out(p, problems)


def signed_out(p, problems):
    """No token: Send keeps the words in the box and says so; nothing is sent."""
    browser = p.chromium.launch(executable_path=CHROME, headless=True)
    page = browser.new_page(viewport={"width": 390, "height": 844}, has_touch=True)
    page.route("http://localhost:8787/**", serve({"prefs": [], "puts": [], "server": {}}))
    page.add_init_script(CONTROLLED_CHAT)
    page.goto("http://localhost:8787/")
    page.wait_for_selector("#in")
    check = lambda ok, what: ok or problems.append("phone signed out: " + what)
    page.fill("#in", "Keep these words"); page.dispatch_event("#in", "input")
    page.click('[data-act="send"]')
    page.wait_for_selector(".toast >> text=Sign in under Settings to send")
    check(page.input_value("#in") == "Keep these words", "signed-out send cleared the text")
    check(page.evaluate("window.__chats.length") == 0, "signed-out send reached the server")
    page.screenshot(path="/tmp/mc-parity-phone-signedout.png")
    browser.close()


def desktop_signed_out(p, problems):
    """Desktop with no token: the composer stays, Send keeps the words and points at Settings, Settings can sign in."""
    browser = p.chromium.launch(executable_path=CHROME, headless=True)
    page = browser.new_page(viewport={"width": 1280, "height": 820})
    errors = []
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.route("http://localhost:8787/**", serve({"prefs": [], "puts": [], "server": {}}))
    page.add_init_script(CONTROLLED_CHAT)
    page.goto("http://localhost:8787/desktop.html")
    page.wait_for_selector("#text")
    check = lambda ok, what: ok or problems.append("desktop signed out: " + what)
    check(page.is_visible("#app") and page.locator("#sbtn .send").count() == 1, "composer is not usable while signed out")
    page.fill("#text", "Keep these words"); page.dispatch_event("#text", "input")
    page.press("#text", "Enter")
    page.wait_for_selector("#toast:not([hidden]) >> text=Sign in under Settings to send")
    check(page.input_value("#text") == "Keep these words", "signed-out send cleared the text")
    page.click('[data-act="submit"]')
    check(page.input_value("#text") == "Keep these words" and page.evaluate("window.__chats.length") == 0, "signed-out Send click cleared the text or reached the server")
    page.click('#tabs [data-act="settings"]')
    check(page.locator("#modal #s-token").count() == 1 and "Signed out" in page.inner_text("#modal") and page.locator('#modal [data-act="connect"]').count() == 1, "Settings has no place to sign in")
    page.screenshot(path="/tmp/mc-parity-desktop-signedout.png")
    check(not errors, "page errors: " + "; ".join(errors))
    browser.close()


def desktop(p, problems):
    seen = {
        "prefs": [], "puts": [], "server": {},
        "usage": {"claude": {"5h": {"percent": 30, "resetsAt": 9999999999999}, "week": {"percent": 10, "resetsAt": 9999999999999}}, "codex": {"5h": {"percent": 55, "resetsAt": 9999999999999}}},
        "accounts": [{"label": "Dad", "5h": {"percent": 70, "resetsAt": 9999999999999}, "week": {"percent": 20, "resetsAt": 9999999999999}}],
        "projects": [{"id": "project-a", "name": "Project A", "leadChat": "lead-a", "folder": "/tmp"}, {"id": "old-folder", "name": "Old folder project"}],
        "list": [
            {"id": "lead-a", "title": "Project A", "projectId": "project-a", "count": 1, "updated": 10},
            {"id": "orphan", "title": "Orphaned chat", "projectId": "deleted-project", "count": 1, "updated": 9},
        ],
    }
    browser = p.chromium.launch(executable_path=CHROME, headless=True)
    page = browser.new_page(viewport={"width": 1280, "height": 820})
    errors = []
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.route("http://localhost:8787/**", serve(seen))
    page.add_init_script("localStorage.setItem('mcd.token', JSON.stringify('t')); localStorage.setItem('mcd.look', JSON.stringify({trail:false}))")
    page.add_init_script(CONTROLLED_CHAT)
    page.goto("http://localhost:8787/desktop.html")
    page.wait_for_selector("#text")
    check = lambda ok, what: ok or problems.append("desktop: " + what)

    # new UI: greeting bottom left above the meters, glass box [dots][text][send], pill centered in the top bar
    page.wait_for_selector("#dotsbtn")
    check(page.inner_text("#hero") == "What should we work on today?", "home greeting text wrong")
    hero = page.evaluate("""() => { const h = document.querySelector('#hero'), u = document.querySelector('#usage'); const r = h.getBoundingClientRect(), m = u.getBoundingClientRect(), main = document.querySelector('#main').getBoundingClientRect();
        return {left: r.left - main.left, above: r.bottom <= m.top + 1, weight: +getComputedStyle(h).fontWeight, align: getComputedStyle(h).textAlign}; }""")
    check(hero["above"] and hero["left"] < 120 and hero["weight"] >= 600 and hero["align"] in ("left", "start"), f"greeting is not bold, bottom left and above the meters: {hero}")
    check(page.locator("#meters .ringbtn").count() == 1, "usage meters missing")
    # three rings: Jonathan's Claude, the father's Claude in its own colour, Codex (also when the extra login is missing)
    page.wait_for_function("document.querySelectorAll('#meters .ring').length === 3")
    ring_info = lambda: page.evaluate("[...document.querySelectorAll('#meters .ring')].map(r => [r.title, r.querySelector('circle').getAttribute('stroke'), r.querySelector('b').textContent])")
    check(ring_info() == [["Jonathan's Claude", "#e87345", "30"], ["Dad's Claude", "#f55ca3", "70"], ["Codex", "#40adff", "55"]], f"usage rings wrong: {ring_info()}")
    page.evaluate("S.usageAccounts = []; drawBottom()")
    check([r[0] for r in ring_info()] == ["Jonathan's Claude", "Dad's Claude", "Codex"] and ring_info()[0][2] == "30" and ring_info()[1][2] == "-", f"rings without the extra login: {ring_info()}")
    page.evaluate("S.usageAccounts = [{label: 'Dad', '5h': {percent: 70, resetsAt: 9999999999999}}]; drawBottom()")
    check(page.get_attribute("#text", "placeholder") == "What's on your mind?", "placeholder wrong")
    check(page.locator("#box #lbtns #dotsbtn").count() == 1 and page.locator("#box #sbtn .send").count() == 1 and page.locator("#box #text").count() == 1, "composer is not one box [dots][text][send]")
    order = page.evaluate("[...document.querySelectorAll('#dotsbtn,#text,.send')].map(e => e.getBoundingClientRect().left)")
    check(order == sorted(order), "composer order is not dots, text, send")
    check(page.locator('#lbtns [data-act="incognito"]').count() == 1, "incognito circle missing on an empty chat")
    check(page.locator("#chips, [data-act=jev], [data-act=autoroute], [data-act=models]:not(#modelpill), [data-act=perms], [data-act=effort]").count() == 0, "removed chips or routing controls are back")
    pill = page.evaluate("""() => { const r = document.querySelector('#tabs #modelpill').getBoundingClientRect(), t = document.querySelector('#tabs').getBoundingClientRect(); return [r.left + r.width / 2, t.left + t.width / 2]; }""")
    check(abs(pill[0] - pill[1]) < 40, f"model pill is not centered in the top bar {pill}")
    check("Auto" not in page.inner_text("body"), "the word Auto is shown on the home page")
    page.click("#dotsbtn")
    menu = page.inner_text("#pop")
    for row in ("Add photo", "Permissions", "Plan mode", "Persistent mode"):
        check(row in menu, f"three-dots menu is missing {row}")
    check("Add photo or file" not in menu, "desktop menu still promises files, but only pictures upload")
    check("Auto" not in menu and "Local model settings" not in menu, "three-dots menu has an Auto row or local-only row on a cloud model")
    check(page.locator("#pop .menu, #pop").count() == 1 and page.locator("#pop:not([hidden])").count() == 1, "dots should open exactly one popover")
    page.screenshot(path="/tmp/mc-parity-desktop-menu.png")
    page.keyboard.press("Escape"); page.click("body", position={"x": 700, "y": 300})
    page.click("#modelpill")
    check(page.locator("#pop:not([hidden])").count() == 1, "model pill did not open the picker")
    page.keyboard.press("Escape"); page.click("body", position={"x": 700, "y": 300})
    page.fill("#text", "x"); page.dispatch_event("#text", "input")
    check(page.locator("#hero").is_hidden() and page.locator(".send.go").count() == 1, "greeting should hide and send light up once there are words")
    page.fill("#text", ""); page.dispatch_event("#text", "input")
    page.screenshot(path="/tmp/mc-parity-desktop-home.png")
    # Settings > Appearance holds Chat text
    page.click('#side [data-act="settings"], #tabs [data-act="settings"]')
    page.click('.snav [data-v="Appearance"]')
    check("Chat text" in page.inner_text("#modal") and page.locator('[data-act="setsize"]').count() == 3, "Settings > Appearance does not hold Chat text")
    page.screenshot(path="/tmp/mc-parity-desktop-appearance.png")
    page.keyboard.press("Escape"); page.evaluate("closeModal()")

    page.wait_for_selector('#side [data-act="openproject"]')
    check(page.locator("#list", has_text="Project A").count() == 0, "lead chat leaked into normal recents")
    check(page.locator("#side", has_text="Old folder project").count() == 0, "old folder project without a lead chat was shown")
    check(page.locator("#list", has_text="Orphaned chat").count() == 1, "chat from a missing project is inaccessible")
    page.select_option("#recents-filter", "working")
    check(page.locator("#list", has_text="Orphaned chat").count() == 0, "working filter showed an idle chat")
    page.select_option("#recents-filter", "all")
    page.click('#side [data-act="search"], #tabs [data-act="search"]')
    page.fill("#sq", "pigeons")
    page.wait_for_selector('#sresults >> text=You: feed the pigeons', timeout=4000)
    check(page.locator("#sresults .item").count() == 1 and "pigeons" in "".join(seen.get("searches", [])), "words said inside a chat did not find it")
    page.keyboard.press("Escape"); page.evaluate("closeModal()")
    page.click('#side [data-act="new"]')
    check(page.evaluate("cur().projectId === undefined"), "a plain new chat joined a project")

    page.fill("#text", "/model"); page.dispatch_event("#text", "input")
    page.click('[data-act="submit"]')
    page.wait_for_selector("#pop:not([hidden])")
    check(page.evaluate("window.__chats.length") == 0 and page.input_value("#text") == "", "clicking Send on /model posted the literal command")
    page.keyboard.press("Escape"); page.click("body", position={"x": 700, "y": 300})
    page.fill("#text", "Pick a colour")
    page.press("#text", "Enter")
    page.wait_for_function("window.__chats.length === 1")
    check(page.evaluate("!window.__chats[0].jev && !window.__chats[0].autoroute"), "ordinary chat requested automatic routing")
    page.fill("#text", "Also make it blue")
    page.press("#text", "Enter")
    page.wait_for_function("window.__steers.length === 1")
    check(page.locator(".queued").count() == 1, "queued message not shown")
    # the steer was refused (ok:false): removing it asks the server, which says it was already handed over: keep it
    page.click('.queued [data-act="unqueue"]')
    page.wait_for_function("window.__steers.length === 2")
    check(page.evaluate("window.__steers[1].text") == "Also make it blue", "remove did not call /api/steer/cancel with the text")
    page.wait_for_selector("#toast:not([hidden]) >> text=Already sent to the agent")
    check(page.locator(".queued").count() == 1 and page.locator('.queued [data-act="unqueue"]').count() == 0, "handed-over message was dropped or still has a remove button")
    # a second queued message was never handed over: the server removes it (ok:true) and it leaves the list
    page.fill("#text", "Never mind this"); page.press("#text", "Enter")
    page.wait_for_function("document.querySelectorAll('.queued').length === 2")
    page.evaluate("window.__cancelOk = true")
    page.locator('.queued [data-act="unqueue"]').click()
    page.wait_for_function("document.querySelectorAll('.queued').length === 1")
    page.evaluate("window.__cancelOk = false")
    page.evaluate("window.__feed({t:'approve', id:'test-mcp', title:'Review connector action', path:'Save Gmail draft', content:'Test draft'})")
    page.get_by_text("Review connector action", exact=True).wait_for()
    page.get_by_role("button", name="Decline", exact=True).click()
    page.locator("#modal").wait_for(state="hidden")
    check(seen.get("approvals") == [{"id": "test-mcp", "ok": False}], "desktop connector decline sent the wrong decision")
    page.evaluate("window.__feed({t:'text', v:'Red it is.'}); window.__feed({t:'delivered', v:'Also make it blue'})")
    page.wait_for_function("document.querySelectorAll('.queued').length === 0")
    check(page.locator(".user", has_text="Also make it blue").count() == 1, "delivered message not shown")
    page.evaluate("""window.__feed({t:'text', v:'Blue.\\n<ask>{"question":"Which blue?","options":["Navy","Sky"]}</ask>'}); window.__feed({t:'replace', v:'Blue.'}); window.__feed({t:'ask', v:{question:'Which blue?', options:['Navy','Sky']}}); window.__end()""")
    page.wait_for_selector(".ask .ask-opt")
    page.screenshot(path="/tmp/mc-parity-desktop-ask.png")
    check(page.evaluate("S.handed[S.sel]?.size || 0") == 0, "handed state leaked after delivery")
    page.click('[data-act="skipask"]')
    page.wait_for_function("!document.querySelector('#ask .ask')")
    page.fill("#text", "/btw what is 2+2")
    page.press("#text", "Enter")
    page.wait_for_function("window.__chats.length === 2")
    check(page.evaluate("window.__chats[1].incognito") is True, "btw not incognito")
    page.evaluate("window.__feed({t:'text', v:'Four.'}); window.__end()")
    page.wait_for_selector("#btw >> text=Four.")
    page.click('[data-act="endbtw"]')
    check(page.locator("#btw .ask").count() == 0, "btw card did not close")

    sid = page.evaluate("cur().id")
    seen["list"].append({"id": sid, "title": "Device sync check", "count": 2, "updated": 9999999999999})
    message = {"id": "latest-reply", "role": "agent", "text": "![Demo](mc-image:" + "a" * 32 + ".png)",
               "done": True, "ask": {"question": "Which layout?", "options": ["Compact", "Large"]}}
    seen["server"][sid] = {"id": sid, "title": "Device sync check", "messages": [message], "model": MODEL, "updated": 9999999999999}
    page.evaluate("poll()")
    page.wait_for_selector("#ask >> text=Which layout?")
    page.locator("img[data-pic]").click()
    page.wait_for_selector("dialog.picture-viewer[open]")
    page.screenshot(path="/tmp/monoclone-108-full-screen.png")
    page.keyboard.press("Escape")
    page.wait_for_selector("dialog.picture-viewer[open]", state="hidden")

    message.pop("ask")
    message["continuation"] = {"provider": "codex", "tried": ["claude"]}
    seen["list"][-1]["updated"] += 1
    seen["server"][sid]["updated"] += 1
    page.evaluate("poll()")
    page.get_by_role("button", name="Keep going with Codex").click()
    page.wait_for_function("window.__chats.length === 3")
    check(page.evaluate("window.__chats[2].continueReply") == "latest-reply", "continuation sent the wrong reply ID")
    page.evaluate("window.__end()")
    page.wait_for_function("!S.running[S.sel]")
    check(page.locator('[data-act="voice"]').count() == 0, "voice control is still exposed")
    paste_picture(page, check, seen, "#text", "#box #picture-draft img", '[data-act="submit"]')
    # a dropped stream is not a finished reply: Reply interrupted + Reconnect
    page.wait_for_function("!S.running[S.sel]")
    page.click('#side [data-act="new"]')
    n = page.evaluate("window.__chats.length")
    page.fill("#text", "Drop test"); page.press("#text", "Enter")
    page.wait_for_function(f"window.__chats.length === {n + 1}")
    page.evaluate("window.__feed({t:'text', v:'Half a sentence'}); window.__ctl.close()")
    page.wait_for_selector(".card.interrupted")
    check("Reply interrupted" in page.inner_text(".card.interrupted") and page.locator('.interrupted [data-act="reconnect"]').count() == 1, "interrupted card or Reconnect missing")
    check(page.evaluate("cur().messages.at(-1).done") is False, "interrupted reply was marked complete")
    page.screenshot(path="/tmp/mc-parity-desktop-interrupted.png")
    page.click('.interrupted [data-act="reconnect"]')
    page.wait_for_function("(window.__attaches || []).length === 1")
    page.evaluate("window.__feed({t:'text', v:'All of it.'}); window.__end()")
    page.wait_for_function("document.querySelectorAll('.card.interrupted').length === 0 && cur().messages.at(-1).done === true && document.querySelector('#log').innerText.includes('All of it.')")
    check("All of it." in page.inner_text("#log"), "reconnect did not show the full reply")
    check(not errors, "page errors: " + "; ".join(errors))
    browser.close()


if __name__ == "__main__":
    problems = []
    with sync_playwright() as p:
        phone(p, problems)
        if "--phone" not in sys.argv: desktop(p, problems); desktop_signed_out(p, problems)
    if problems: print("\n".join(problems)); sys.exit(1)
    print("phone and desktop web: tool approvals, questions, queue, manual model selection, glass composer, three-dots menu, signed-out toast, clipboard upload and full-screen pictures passed")
