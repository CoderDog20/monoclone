"""Phone web page: projects as lead chats, and adding a photo from the three-dots menu, in real headless Chrome with the server mocked.
Needs the Playwright Python package (python3 -m venv /tmp/pw3 && /tmp/pw3/bin/pip install playwright)
and Google Chrome. Run:  /tmp/pw3/bin/python server/test_projects_browser.py"""
import base64, json, os, sys, tempfile
from playwright.sync_api import sync_playwright

WEB = os.path.join(os.path.dirname(os.path.abspath(__file__)), "web")
CHROME = os.environ.get("CHROME_PATH", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")
MODEL = {"id": "sonnet", "name": "Claude Sonnet", "provider": "claude"}


def main():
    seen = {"prefs": [], "uploads": [], "chats": [], "sessions": [], "stops": [], "steers": [], "cancels": [], "pings": 0}
    mode = {"chat": "ok", "cancel": {"ok": True, "removed": True}, "unauth": 0}
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=CHROME, headless=True)
        page = browser.new_page(viewport={"width": 390, "height": 844})
        errors = []
        page.on("pageerror", lambda e: errors.append(str(e)))

        def route(r):
            req = r.request
            path = req.url.split("localhost:8787", 1)[1].split("?")[0]
            if not path.startswith("/api/"):
                f = os.path.join(WEB, "index.html" if path == "/" else path.lstrip("/"))
                return r.fulfill(path=f) if os.path.isfile(f) else r.fulfill(status=404)
            if path == "/api/prefs":
                if req.method == "PUT": seen["prefs"].append(json.loads(req.post_data)); return r.fulfill(json={})
                return r.fulfill(json={"enabled": [], "favorites": [], "folders": ["/tmp"], "prompts": {}, "settings": {}, "projects": next((x["projects"] for x in reversed(seen["prefs"]) if "projects" in x), [])})
            if path == "/api/models": return r.fulfill(json={"claude": [MODEL], "codex": [], "ollama": [], "openrouter": [], "codexLevels": [], "planMode": True})
            if path.startswith("/api/images/file/") and req.method == "PUT": seen["uploads"].append((path.rsplit("/", 1)[1], len(req.post_data_buffer or b""))); return r.fulfill(json={"ok": True})
            if path.startswith("/api/images/file/"): return r.fulfill(body=PNG, content_type="image/png")
            if mode["unauth"] and path != "/api/ping" and req.headers.get("authorization") != "Bearer fresh-token": mode["unauth"] += 1; return r.fulfill(status=401, json={"error": "unauthorized"})
            if path == "/api/ping": seen["pings"] += 1; return r.fulfill(json={"authed": req.headers.get("authorization") == "Bearer fresh-token"})
            if path == "/api/steer": seen["steers"].append(json.loads(req.post_data)); return r.fulfill(json={"ok": True})
            if path == "/api/steer/cancel":
                seen["cancels"].append(json.loads(req.post_data))
                return r.fulfill(json=mode["cancel"]) if mode["cancel"] else r.fulfill(status=500, json={})
            if path == "/api/chat":
                seen["chats"].append(json.loads(req.post_data))
                if mode["chat"] == "hang":
                    mode["pending"] = r
                    return
                if mode["chat"] == "drop": return r.fulfill(body='data: {"t":"text","v":"Half a rep"}\n\n', content_type="text/event-stream")
                return r.fulfill(body='data: {"t":"text","v":"Looks good."}\n\ndata: {"t":"done"}\n\n', content_type="text/event-stream")
            if mode["chat"] == "drop" and seen["chats"]:
                sid = seen["chats"][-1]["sessionId"]
                if path == "/api/sessions":
                    return r.fulfill(json={"sessions": [{"id": sid, "working": False}], "now": 1})
                if path == "/api/sessions/" + sid and req.method == "GET":
                    return r.fulfill(json={"id": sid, "working": False, "model": MODEL, "messages": [
                        {"role": "user", "text": "tell me", "done": True},
                        {"role": "agent", "text": "Half a rep", "done": False, "interrupted": True}]})
            if path == "/api/sessions":
                if req.method == "PUT": seen["sessions"].append(json.loads(req.post_data))
                return r.fulfill(json={"sessions": [], "now": 1})
            if path.startswith("/api/sessions/"):
                if req.method == "PUT": seen["sessions"].append(json.loads(req.post_data)); return r.fulfill(json={"ok": True})
                return r.fulfill(json={})
            if path == "/api/workers/stop": seen["stops"].append(json.loads(req.post_data)); return r.fulfill(json={"ok": True})
            if path == "/api/slash": return r.fulfill(json=[])
            return r.fulfill(json={})

        page.route("http://localhost:8787/**", route)
        page.add_init_script("localStorage.setItem('mc.token', JSON.stringify('t'))")
        page.goto("http://localhost:8787/")
        page.wait_for_selector("#in")

        # attach a picture from the three-dots menu (Photo Library row opens the hidden file input)
        assert page.locator("[data-testid=image-orb]").count() == 0, "the old image orb is gone"
        shot = os.path.join(tempfile.mkdtemp(), "photo.png"); open(shot, "wb").write(PNG)
        page.click("[data-testid=more-button]")
        with page.expect_file_chooser() as chooser:
            page.click("[data-act='mm:photo']")
        chooser.value.set_files(shot)
        page.wait_for_selector(".box .strip .th img")
        assert len(seen["uploads"]) == 1 and seen["uploads"][0][0].endswith(".jpg"), seen["uploads"]
        assert not page.is_disabled(".send"), "a picture alone can be sent"

        # send picture + words: the message holds the link, the new chat joins the open project
        page.fill("#in", "What is this?")
        page.click(".send")
        page.wait_for_selector(".userpics img.pic")
        body = seen["chats"][-1]
        assert "![picture](mc-image:" in body["prompt"] and body["prompt"].startswith("What is this?"), body["prompt"]
        assert body["projectId"] is None, "plain chat stays outside a project"
        assert "mc-image" not in page.inner_text(".msg.user"), "links are not shown as text"
        assert page.locator(".top [data-act=model]").count() == 1, "plain chat keeps the model pill"
        page.click("[data-testid=more-button]")
        rows = page.locator(".menu .mrow .mn").all_inner_texts()
        assert "Permissions" in rows and "Plan mode" in rows, rows
        page.click("[data-act=closemenu]", position={"x": 5, "y": 5})
        assert page.locator("[data-act=autoroute], [data-act=jev]").count() == 0, "no autoroute switch anywhere"
        assert page.locator("[data-testid=incognito-button]").count() == 0, "incognito circle hides once the chat has messages"
        assert body["permission"] != "full" and not body.get("autoroute"), body

        # the Projects + button makes a project and its lead chat at once and opens it: no popup
        page.click("[data-act=drawer]")
        page.click("[data-act=newproject]")
        page.wait_for_function("() => (S.prefs.projects || []).length === 1 && isLead(cur())")
        assert page.locator(".sheet").count() == 0 and page.locator(".drawer").count() == 0, "no popup, drawer closed"
        project = page.evaluate("S.prefs.projects[0]")
        assert project["name"] == "Project 1" and project["folder"] == "/tmp" and project["leadChat"] == page.evaluate("S.sel"), project
        assert page.evaluate("cur().projectId") == project["id"] and page.evaluate("'autoRoute' in cur()") is False, "dead autoRoute field is gone"
        page.wait_for_function("() => true"); page.wait_for_timeout(200)
        assert seen["prefs"] and seen["prefs"][-1]["projects"][0]["leadChat"] == project["leadChat"], "project pushed to the server"

        # lead composer: glass box [dots][text][send]; no model pill, no incognito circle, menu holds only Photo Library
        for sel in [".top [data-act=model]", "[data-act=think]", "[data-act=effort]", "[data-act=jev]", "[data-act=autoroute]", "[data-act=web]", "[data-testid=lead-infinity]", "[data-testid=incognito-button]"]:
            assert page.locator(sel).count() == 0, sel + " should be hidden in a lead chat"
        assert page.locator(".box .crow [data-testid=more-button]").count() == 1 and page.locator("#in").count() == 1 and page.locator(".send").count() == 1
        page.click("[data-testid=more-button]")
        page.screenshot(path="/tmp/lead_phone.png")
        rows = page.locator(".menu .mrow .mn").all_inner_texts()
        assert rows[0] == "Photo Library" and "Working folder" not in rows and [r.split("\n")[0] for r in rows] == ["Photo Library", "Permissions", "Effort", "Plan mode", "Persistent mode"], rows
        dis = {r.inner_text().split("\n")[0]: (r.is_disabled(), r.inner_text()) for r in page.locator(".menu .mrow").all()}
        assert not dis["Permissions"][0] and "Full access" in dis["Permissions"][1], dis
        assert not dis["Plan mode"][0] and "Not available" not in dis["Plan mode"][1], dis
        assert not dis["Persistent mode"][0], dis
        assert page.locator('.menu .mrow:has-text("Persistent mode") .mc').count() == 1, "Persistent mode on by default in a lead"
        assert page.locator("[data-testid=finish-button]").count() == 1
        page.click("[data-act=closemenu]", position={"x": 5, "y": 5})

        # the lead always sends autoroute and full access, even if the global switches say otherwise
        page.fill("#in", "build the thing")
        page.click(".send")
        page.wait_for_function("() => S.sessions[S.sel].messages.length >= 2")
        body = seen["chats"][-1]
        assert body["autoroute"] is True and body["permission"] == "full" and body["projectId"] == project["id"] and not body["planMode"], body

        # fix 4: leads can toggle Plan mode (read-only request), /permissions is refused
        page.fill("#in", "/plan"); page.click(".send")
        page.wait_for_function("() => planning() === true")
        assert page.evaluate("S.sheet") is None and page.input_value("#in") == ""
        n = len(seen["chats"])
        page.fill("#in", "plan the thing"); page.click(".send")
        page.wait_for_timeout(1500)
        body = seen["chats"][-1]
        assert len(seen["chats"]) > n and body["planMode"] is True and body["permission"] == "readOnly", body
        page.fill("#in", "/plan"); page.click(".send")
        page.wait_for_function("() => planning() === false")
        page.fill("#in", "/permissions"); page.click(".send")
        page.wait_for_function("() => S.sheet && S.sheet.t === 'perm'")
        page.evaluate("() => { S.sheet = null; render(); }")
        page.evaluate("() => { S.planMode = false; render(); }")

        # workers strip: state, mm:ss, action, stop, tap to expand
        page.evaluate("""() => { const s = cur(); s.workers = [{id: "w1", name: "Fix tests", worker: "claude", state: "running", started: Date.now() - 65000, action: "Edit app.js", brief: "Make the tests pass", output: "All green"}]; updateWorkers(); }""")
        row = page.locator("#workers [data-worker=w1]")
        text = row.inner_text()
        assert "Fix tests" in text and "running" in text and "01:0" in text and "Edit app.js" in text, text
        assert "Make the tests pass" not in text
        row.locator("button").click()
        text = page.locator("#workers").inner_text()
        assert "Make the tests pass" in text and "All green" in text, text
        page.click("[data-act=stopworkers]")
        page.wait_for_timeout(200)
        assert seen["stops"] == [{"sessionId": project["leadChat"]}], seen["stops"]

        # lead chats stay out of the chat list; the project shows in the Projects list
        page.click("[data-act=drawer]")
        assert "Project 1" in page.inner_text(".drawer"), "project listed"
        assert "build the thing" not in page.inner_text("#drawer-chats"), "lead chat leaked into chats"
        assert page.locator("[data-act^=chatmenu]").count() == 1 and page.locator("[data-act^=setproject]").count() == 0
        page.click("[data-act^=chatmenu]")
        assert "Add to" not in page.inner_text(".sheet"), "old Add to project item is gone"
        page.click("[data-act=closeSheet]", position={"x": 5, "y": 5})

        # right-click a project: rename or edit notes
        page.locator("[data-project]").click(button="right")
        page.click("[data-act^=editproject]")
        page.fill("#p-name", "Alpha"); page.fill("#p-ins", "Keep it small.")
        page.click("[data-act^=saveproject]")
        page.wait_for_function("() => S.prefs.projects[0].name === 'Alpha'")
        assert page.evaluate("S.prefs.projects[0].instructions") == "Keep it small."
        assert page.evaluate("S.sessions[S.prefs.projects[0].leadChat].title") == "Alpha"

        # a missing lead chat is made again when the project is opened
        page.evaluate("() => { delete S.sessions[S.prefs.projects[0].leadChat]; S.sel = null; render(); }")
        page.evaluate("() => { S.drawer = true; render(); }")
        page.click("[data-act^=openproject]")
        page.wait_for_function("() => isLead(cur())")
        assert page.evaluate("cur().id") == page.evaluate("S.prefs.projects[0].leadChat")

        # old folder-style projects (no leadChat) are not shown
        page.evaluate("() => { S.prefs.projects.push({id: 'old', name: 'Old folder', instructions: ''}); S.drawer = true; render(); }")
        assert "Old folder" not in page.inner_text(".drawer")
        page.click("[data-act=closeDrawer]", position={"x": 385, "y": 400})

        # remove: project marked deleted, the lead chat stays as a plain chat
        lead = page.evaluate("S.prefs.projects[0].leadChat")
        page.evaluate("() => { S.drawer = true; render(); }")
        page.locator("[data-project]").click(button="right")
        page.click("[data-act^=delproject]")
        page.wait_for_function("() => S.prefs.projects[0].deleted === true")
        assert page.evaluate("(id) => S.sessions[id].projectId === undefined", lead), "lead chat kept as a plain chat"
        assert not page.evaluate("isLead(cur())")
        # fix 5: after sending a long draft the composer returns to the one-line layout as soon as the box is empty
        page.evaluate("() => { newChat(false); }")
        page.fill("#in", "word " * 60); page.wait_for_selector(".crow.tall")
        mode["chat"] = "hang"; n = len(seen["chats"])
        page.click(".send"); page.wait_for_function("() => S.text === '' && S.running[S.sel]")
        assert page.locator(".crow.tall").count() == 0, "composer back to one line right after sending"
        assert page.evaluate("document.querySelector('.crow').getBoundingClientRect().height") < 70

        # fix 2: queued messages. Remove asks the server; ok:false keeps the item and toasts; handed items lose the remove button
        page.fill("#in", "first queued"); page.click(".send")
        page.wait_for_selector(".queued"); page.wait_for_function("() => S.handed[S.sel]?.includes('first queued')")
        assert page.locator(".queued button").count() == 0, "no remove button once handed to the agent"
        page.fill("#in", "second queued"); page.click(".send")
        page.wait_for_function("() => S.queue[S.sel].length === 2")
        assert page.locator(".queued button").count() == 1, "only the not-yet-handed message can be removed"
        mode["cancel"] = {"ok": False, "removed": False}
        page.click("[data-act^=unqueue]"); page.wait_for_function("() => document.querySelector('.toast')?.textContent === 'Already sent to the agent'")
        assert seen["cancels"][-1]["text"] == "second queued" and page.evaluate("S.queue[S.sel].length") == 2, "kept after ok:false"
        assert page.locator(".queued").count() == 2 and page.locator(".queued button").count() == 0
        page.evaluate("() => { S.handed[S.sel] = []; render(); }")
        mode["cancel"] = None
        page.click("[data-act=unqueue\\:1]"); page.wait_for_function("() => document.querySelector('.toast')?.textContent === 'Already sent to the agent'")
        # The preceding toast has the same text. Wait for this request to settle.
        page.wait_for_function("() => S.handed[S.sel]?.includes('second queued')")
        assert page.evaluate("S.queue[S.sel].length") == 2, "kept after a failed response"
        page.evaluate("() => { S.handed[S.sel] = ['first queued']; render(); }")
        mode["cancel"] = {"ok": True, "removed": True}
        page.click("[data-act=unqueue\\:1]"); page.wait_for_function("() => S.queue[S.sel].length === 1")
        assert page.locator(".queued").count() == 1

        # fix 3: a stream that ends without a done event is interrupted, never complete; Reconnect stays
        page.evaluate("() => { S.running[S.sel] = false; S.queue[S.sel] = []; S.handed[S.sel] = []; stop = async () => {}; newChat(false); }")
        mode["chat"] = "drop"
        page.fill("#in", "tell me"); page.click(".send")
        page.wait_for_function("() => S.sessions[S.sel].messages.at(-1).text.includes('Half a rep')")
        mode["unauth"] = 0
        page.wait_for_selector(".card.interrupted"); assert "Reconnect" in page.inner_text(".card.interrupted")
        assert page.evaluate("cur().messages.at(-1).done") is False

        # fix 1 + 6: sign-in expires. One notice, no retry loop, a token pasted in Settings is not wiped, and the user can sign in again
        mode["unauth"] = 1; before = 0
        page.evaluate("() => { S.sheet = { t: 'settings', page: 'connection' }; render(); }")
        page.wait_for_selector("#s-token"); page.fill("#s-token", "fresh-token"); page.focus("#s-token")
        page.evaluate("() => reattach(cur(), cur().messages.at(-1))")
        page.wait_for_function("() => !S.token")
        calls = mode["unauth"]; page.wait_for_timeout(5200)
        assert mode["unauth"] - calls <= 1, "no retry loop after 401"
        assert page.input_value("#s-token") == "fresh-token", "token being pasted survives"
        assert page.evaluate("document.activeElement.id") == "s-token"
        page.evaluate("() => toast('x')"); page.wait_for_timeout(100)
        assert page.input_value("#s-token") == "fresh-token" and page.evaluate("document.activeElement.id") == "s-token", "a toast does not redraw Settings"
        mode["unauth"] = 0                                    # the server accepts the new token
        page.click("[data-act=saveconn]")
        page.wait_for_function("() => S.token === 'fresh-token'")
        assert page.evaluate("S.connNote") == "Connected." and seen["pings"] >= 1
        # signed out: send keeps the text and toasts
        page.evaluate("() => { S.sheet = null; S.token = ''; S.text = 'keep me'; render(); }")
        page.click(".send")
        page.wait_for_function("() => document.querySelector('.toast')?.textContent === 'Sign in under Settings to send'")
        assert page.input_value("#in") == "keep me"
        # Release the intentionally pending reply before shutting down Playwright.
        mode.pop("pending").fulfill(body='data: {"t":"done"}\n\n', content_type="text/event-stream")
        assert not errors, errors
        browser.close()
    print("phone web: projects as lead chats and the three-dots photo row passed")


if __name__ == "__main__":
    sys.exit(main())
