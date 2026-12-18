"""Connector tools against fake Gmail, Drive and GitHub replies. Nothing touches the network."""
import base64, json, os, tempfile, threading, unittest
from unittest.mock import patch

home = tempfile.mkdtemp()
os.environ["MONOCLONE_CONNECTORS_HOME"] = home
import connectors


def b64(text):
    return base64.urlsafe_b64encode(text.encode()).decode().rstrip("=")


class ConnectorTests(unittest.TestCase):
    def setUp(self):
        connectors.save({"github": {"token": "t"}, "google": {"client_id": "c", "client_secret": "s", "refresh_token": "r"}})
        for target, value in (("google_access", lambda: "access"),):
            p = patch.object(connectors, target, value); p.start(); self.addCleanup(p.stop)

    def rpc(self, method, params=None, mid=1):
        return connectors.handle({"jsonrpc": "2.0", "id": mid, "method": method, "params": params or {}})

    def test_config_file_is_private(self):
        self.assertEqual(os.stat(connectors.CONFIG).st_mode & 0o777, 0o600)

    def test_handshake_and_tool_list(self):
        self.assertEqual(self.rpc("initialize", {"protocolVersion": "2025-03-26"})["result"]["serverInfo"]["name"], "monoclone")
        self.assertIsNone(connectors.handle({"jsonrpc": "2.0", "method": "notifications/initialized"}))
        names = {t["name"] for t in self.rpc("tools/list")["result"]["tools"]}
        self.assertTrue({"gmail_search", "drive_read", "github_list_issues"} <= names)

    def test_only_configured_services_are_listed(self):
        connectors.save({})
        with patch.object(connectors, "github_token", lambda: None):
            self.assertEqual(self.rpc("tools/list")["result"]["tools"], [])
            out = self.rpc("tools/call", {"name": "gmail_search", "arguments": {"query": "x"}})["result"]
            self.assertTrue(out["isError"])

    def test_gmail_read_decodes_the_body(self):
        msg = {"id": "m1", "payload": {"headers": [{"name": "Subject", "value": "Hi"}, {"name": "From", "value": "a@example.com"}],
               "parts": [{"mimeType": "text/plain", "body": {"data": b64("Hello there")}}, {"filename": "x.pdf", "mimeType": "application/pdf", "body": {}}]}}
        with patch.object(connectors, "google", return_value=msg):
            out = json.loads(self.rpc("tools/call", {"name": "gmail_read", "arguments": {"id": "m1"}})["result"]["content"][0]["text"])
        self.assertEqual((out["subject"], out["body"], out["attachments"]), ("Hi", "Hello there", ["x.pdf"]))

    def test_draft_does_not_send_and_rejects_header_injection(self):
        with patch.object(connectors, "google", return_value={"id": "d1"}) as g:
            out = connectors.gmail_create_draft("a@example.com", "Hello", "Body")
        self.assertIn("Nothing was sent", out["note"])
        self.assertIn("/drafts", g.call_args[0][1])
        with self.assertRaises(connectors.ToolError):
            connectors.gmail_create_draft("a@example.com\nBcc: x@example.com", "s", "b")

    def test_drive_search_wraps_plain_words(self):
        with patch.object(connectors, "google", return_value={"files": [{"id": "1"}]}) as g:
            connectors.drive_search("tax return")
        self.assertIn("fullText+contains", g.call_args[0][1])

    def test_github_repo_names_are_checked(self):
        with self.assertRaises(connectors.ToolError):
            connectors.github_list_issues("../../etc")
        with patch.object(connectors, "github", return_value=[{"number": 1, "title": "t", "state": "open", "user": {"login": "u"}, "html_url": "x"}]):
            self.assertEqual(connectors.github_list_issues("o/r")[0]["number"], 1)

    def test_github_path_must_be_absolute(self):
        with patch.object(connectors, "github_token", lambda: "t"), self.assertRaises(connectors.ToolError):
            connectors.github("GET", "https://evil.example")

    def test_long_output_is_cut(self):
        with patch.object(connectors, "github", return_value={"x": "a" * 100000}):
            text = connectors.call("github_get", {"path": "/x"})
        self.assertIn("[cut:", text)


class WiringTests(unittest.TestCase):
    def test_agents_get_the_connectors_only_when_one_is_set_up(self):
        import server
        model = {"id": "claude-sonnet-5-5", "provider": "claude"}
        with patch.object(connectors, "configured", lambda: {"github": False, "google": False}):
            args, _ = server.cli_command(model, "auto", None, None, "", False)
            self.assertNotIn("--mcp-config", args)
        with patch.object(connectors, "configured", lambda: {"github": True, "google": False}):
            args, _ = server.cli_command(model, "auto", None, None, "", False)
            self.assertIn("--mcp-config", args)
            self.assertIn("mcp__monoclone__github_list_issues", args)
            self.assertNotIn("mcp__monoclone__gmail_send", args)  # writes still need approval
            codex, _ = server.cli_command({"id": "gpt-6.2-sol", "provider": "codex"}, "auto", None, None, "", False)
            self.assertTrue(any(a.startswith("mcp_servers.monoclone.command=") for a in codex))


class ApprovalTests(unittest.TestCase):
    def test_reads_are_annotated_and_write_tools_require_a_review_channel(self):
        with patch.object(connectors, "configured", return_value={"google": True, "github": True}):
            reads = connectors.tool_list()
            all_tools = {tool["name"]: tool for tool in connectors.tool_list(can_approve=True)}
            self.assertTrue(reads)
            self.assertTrue(all(tool["annotations"]["readOnlyHint"] for tool in reads))
            self.assertFalse(all_tools["gmail_send"]["annotations"]["readOnlyHint"])
            with self.assertRaisesRegex(connectors.ToolError, "reads only"):
                connectors.call("gmail_send", {"to": "a@example.com", "subject": "Fixture", "body": "Test"})

    def test_connector_waits_for_the_review_and_decline_has_no_side_effect(self):
        import server
        inputs = {"to": "a@example.com", "subject": "Fixture", "body": "Test"}
        for approved in (False, True):
            with self.subTest(approved=approved):
                job = server.Job("test")
                with server.connector_review_socket(job, True) as path, \
                     patch.object(connectors, "configured", return_value={"google": True}), \
                     patch.object(connectors, "google", return_value={"id": "test"}) as provider:
                    result = []
                    def call():
                        try: result.append(connectors.call("gmail_send", inputs, path))
                        except connectors.ToolError as error: result.append(str(error))
                    worker = threading.Thread(target=call, daemon=True)
                    worker.start()
                    with job.cond:
                        self.assertTrue(job.cond.wait_for(lambda: job.events, timeout=3))
                        review = job.events[0]
                    self.assertEqual(review["title"], "Review connector action")
                    self.assertEqual(json.loads(review["content"]), inputs)
                    provider.assert_not_called()
                    self.assertTrue(server.desktop.approve(review["id"], approved))
                    self.assertFalse(server.desktop.approve(review["id"], True))
                    worker.join(3)
                    self.assertFalse(worker.is_alive())
                    self.assertEqual(provider.call_count, int(approved))
                    if not approved: self.assertIn("declined", result[0])


if __name__ == "__main__":
    unittest.main()
