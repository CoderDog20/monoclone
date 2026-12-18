"""Linux desktop page: projects as lead chats, in real Chrome with the server mocked.
Needs Playwright in a venv (python3 -m venv /tmp/pw3 && /tmp/pw3/bin/pip install playwright) and Google Chrome.
Run:  /tmp/pw3/bin/python server/test_projects_desktop_browser.py   (from outside server/)"""
import json, os, sys
from playwright.sync_api import sync_playwright

WEB = os.path.join(os.path.dirname(os.path.abspath(__file__)), "web")
CHROME = os.environ.get("CHROME_PATH", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
MODEL = {"id": "sonnet", "name": "Claude Sonnet", "provider": "claude"}
CHAT = """
(() => {
  const real = window.fetch.bind(window);
  window.__chats = [];
  window.fetch = (url, opt = {}) => {
    if (String(url).startsWith("/api/chat")) {
      window.__chats.push(JSON.parse(opt.body));
      return Promise.resolve(new Response('data: {"t":"text","v":"ok"}\\n\\ndata: {"t":"done"}\\n\\n', { headers: { "Content-Type": "text/event-stream" } }));
    }
    return real(url, opt);
  };
})();
"""


def main():
    seen = {"prefs": [], "stops": [], "projects": [], "puts": []}

    def route(r):
        req = r.request
        path = req.url.split("localhost:8787", 1)[1].split("?")[0]
        if not path.startswith("/api/"):
            f = os.path.join(WEB, "desktop.html" if path == "/" else path.lstrip("/"))
            return r.fulfill(path=f) if os.path.isfile(f) else r.fulfill(status=404)
        if path == "/api/prefs":
            base = {"enabled": [], "favorites": [], "folders": ["/tmp"], "prompts": {}, "settings": {}}
            if req.method == "PUT":
                seen["prefs"].append(json.loads(req.post_data)); seen["projects"] = seen["prefs"][-1]["projects"]
            return r.fulfill(json={**base, "projects": seen["projects"]})
        if path == "/api/models": return r.fulfill(json={"claude": [MODEL], "codex": [], "ollama": [], "openrouter": [], "codexLevels": [], "planMode": True})
        if path == "/api/workers/stop": seen["stops"].append(json.loads(req.post_data)); return r.fulfill(json={"ok": True})
        if path == "/api/sessions": return r.fulfill(json={"sessions": [], "now": 1})
        if path.startswith("/api/sessions/"):
            if req.method == "PUT": seen["puts"].append(json.loads(req.post_data)); return r.fulfill(json={"kept": "client"})
            return r.fulfill(status=404, json={"error": "no such session"})
        if path == "/api/slash": return r.fulfill(json=[])
        if path == "/api/desktop/info": return r.fulfill(json={"home": "/home/user"})
        return r.fulfill(json={})

    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=CHROME, headless=True)
        page = browser.new_page(viewport={"width": 1280, "height": 820})
        errors = []
        page.on("pageerror", lambda e: errors.append(str(e)))
        page.route("http://localhost:8787/**", route)
        page.add_init_script("localStorage.setItem('mcd.token', JSON.stringify('t'))")
        page.add_init_script(CHAT)
        page.goto("http://localhost:8787/desktop.html")
        page.wait_for_selector("#text")
        page.wait_for_selector('[data-act="newproject"]')
        assert page.locator("#chips").count() == 0, "old chip row is gone"
        assert page.locator('#tabs #modelpill').count() == 1, "plain chat keeps the model pill"
        assert page.locator('#lbtns #dotsbtn').count() == 1 and page.locator('#lbtns [data-act="incognito"]').count() == 1, "plain empty chat: dots + incognito circle"

        page.click('[data-act="newproject"]')
        page.wait_for_function("() => (S.prefs.projects || []).length === 1 && isLead(cur())")
        assert page.locator("#modal:not([hidden])").count() == 0, "no popup"
        proj = page.evaluate("S.prefs.projects[0]")
        assert proj["name"] == "Project 1" and proj["leadChat"] == page.evaluate("S.sel") and proj["folder"], proj
        assert seen["prefs"] and seen["prefs"][-1]["projects"][0]["leadChat"] == proj["leadChat"]
        assert "Project 1" in page.inner_text("#side")

        # lead composer: [dots][text][send], no incognito circle, menu without Permissions or Persistent mode
        for sel in ['[data-act="jev"]', '[data-act="autoroute"]', "[data-testid=lead-infinity]", '#lbtns [data-act="incognito"]']:
            assert page.locator(sel).count() == 0, sel + " should be hidden in a lead chat"
        assert page.locator("#box #dotsbtn").count() == 1 and page.locator("#box .send").count() == 1
        page.click("#dotsbtn")
        page.screenshot(path="/tmp/lead_desk.png")
        menu = page.inner_text("#pop")
        assert "Add photo" in menu and "Add photo or file" not in menu and "Permissions" in menu and "Persistent mode" in menu and "Plan mode" in menu, menu
        assert "Project chats run with full access" not in menu and "Always on in project chats" not in menu, menu
        assert not page.locator('#pop [data-act="plan"]').is_disabled(), "plan must be an enabled toggle in a lead"
        for act in ("perms", "persistent"):
            assert not page.locator(f'#pop [data-act="{act}"]').is_disabled(), act + " must be usable in a lead"
        assert page.locator('#pop [data-act="persistent"] .ck').count() == 1, "Persistent mode is on by default in a lead"
        page.evaluate("S.planMode = true; drawComposer()"); page.keyboard.press("Escape"); page.click("body", position={"x": 700, "y": 300})
        assert "Plan mode" in page.inner_text("#under"), "Plan mode label missing in a lead chat"
        page.evaluate("S.planMode = false")
        page.keyboard.press("Escape"); page.click("body", position={"x": 700, "y": 300})

        page.fill("#text", "do the thing")
        page.press("#text", "Enter")
        page.wait_for_function("() => window.__chats.length === 1")
        body = page.evaluate("window.__chats[0]")
        assert body["autoroute"] is True and body["permission"] == "full" and body["planMode"] is False and body["projectId"] == proj["id"], body
        page.evaluate("S.planMode = true"); page.fill("#text", "plan it"); page.press("#text", "Enter")
        page.wait_for_function("() => window.__chats.length === 2")
        body = page.evaluate("window.__chats[1]")
        assert body["planMode"] is True and body["permission"] == "readOnly", body
        page.evaluate("S.planMode = false")
        assert "autoRoute" not in page.evaluate("S.prefs.projects[0] && cur()"), "dead autoRoute field on the lead chat"

        page.evaluate("""() => { const c = cur(); c.workers = [{id: "w1", name: "Fix tests", worker: "claude", state: "running", started: Date.now() - 65000, action: "Edit app.js", brief: "Make the tests pass", output: "All green"}]; drawWorkers(); }""")
        text = page.inner_text("#workers")
        assert "Fix tests" in text and "running" in text and "01:0" in text and "Edit app.js" in text and "Make the tests pass" not in text, text
        page.click('#workers [data-act="workertoggle"]')
        text = page.inner_text("#workers")
        assert "Make the tests pass" in text and "All green" in text, text
        assert page.inner_text('#workers [data-act="stopworkers"]') == "Stop all workers"
        page.click('#workers [data-act="stopworkers"]')
        page.wait_for_timeout(200)
        assert seen["stops"] == [{"sessionId": proj["leadChat"]}], seen["stops"]

        # plain new chat: normal controls come back
        page.click('#side [data-act="new"]')
        assert page.locator('#tabs #modelpill').count() == 1 and page.locator('#lbtns [data-act="incognito"]').count() == 1

        # right-click: rename or edit notes
        page.locator('[data-menu="project"]').click(button="right")
        page.click('#pop [data-act="editproject"]')
        page.fill("#pj-name", "Alpha"); page.fill("#pj-notes", "Keep it small.")
        page.click('[data-act="saveproject"]')
        page.wait_for_function("() => S.prefs.projects[0].name === 'Alpha'")
        page.wait_for_timeout(300)
        assert seen["prefs"][-1]["projects"][0]["instructions"] == "Keep it small."

        # old folder-style project is ignored; a missing lead chat is made again
        page.evaluate("() => { S.prefs.projects.push({id: 'old', name: 'Old folder'}); delete S.chats[S.prefs.projects[0].leadChat]; S.sel = null; draw(); }")
        assert "Old folder" not in page.inner_text("#side")
        page.click('#side [data-act="openproject"]')
        page.wait_for_function("() => isLead(cur())")

        # remove: marked deleted, lead chat stays as a plain chat
        page.locator('[data-menu="project"]').click(button="right")
        page.click('#pop [data-act="removeproject"]')
        page.wait_for_function("() => S.prefs.projects[0].deleted === true")
        assert not page.evaluate("isLead(cur())") and page.evaluate("cur().projectId === undefined")
        assert not errors, errors
        browser.close()
    print("desktop web: projects as lead chats passed")


if __name__ == "__main__":
    sys.exit(main())
