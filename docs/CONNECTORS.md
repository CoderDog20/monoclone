# Connectors: Gmail, Google Drive and GitHub

MonoClone ships its own connectors, so agents can use Gmail, Drive and GitHub with any login. They do not depend on the connectors of a Claude or Codex account. They run on the machine that runs your agents (the server). A small MCP server, `server/connectors.py`, is started next to Claude and Codex once at least one connector is set up. With none set up, nothing changes.

Credentials are kept in `~/.monoclone-server/connectors.json` (mode 0600). They are only used for requests to GitHub and Google.

## GitHub

```
python3 server/connectors.py setup-github            # uses GITHUB_TOKEN or your `gh` login
python3 server/connectors.py setup-github <token>    # or pass a fine-grained token
```

Tools: search repos and code, list and read issues and pull requests (with diff), read files, create issues, comment, and a read-only `github_get` for anything else. Use a token limited to the repositories you want agents to see.

## Gmail and Google Drive

1. In the Google Cloud console, create a project and enable the Gmail API and the Google Drive API.
2. In Google Auth Platform, configure the consent screen and add your Google account as a test user if the app uses an External audience in Testing. Create an OAuth client of type **Desktop app** and download its JSON. Keep the file outside Git.
3. As the OS user who runs MonoClone on the server, run `python3 connectors.py setup-google /path/to/client.json` from the deployed server folder (or use `python3 server/connectors.py` from the source checkout). Open the address it prints and approve access. If you use a browser on another computer, forward the OAuth redirect's localhost port over SSH to the server before opening the address.
4. Check `python3 connectors.py status` on the server, then start a fresh server-hosted Claude or Codex chat from your iPhone or web client. On Mac, Control-click **New** and choose **New Server Chat**, or open an existing server-hosted chat.

Scopes: read Gmail, create drafts and send mail, read Drive, create files MonoClone makes. Nothing else.

Tools: `gmail_search`, `gmail_read`, `gmail_create_draft`, `gmail_send`, `drive_search`, `drive_read` (Docs, Sheets as CSV, Slides, text), `drive_create_file`.

## Safety

- Search and read tools use the saved connection without asking again. In a server-hosted chat, sending, creating or commenting opens an approval in MonoClone. Read-only and Plan mode offer only read tools.
- Prefer `gmail_create_draft`. Agents are told only to send when you ask.
- `python3 server/connectors.py status` shows what is set up.

## A second person's Claude login on the server

List extra logins in `~/.monoclone-server/claude_profiles.json`:

```
[{"id": "dad", "label": "Dad's Claude", "configDir": "/home/you/.claude-dad"}]
```

Sign in once with `CLAUDE_CONFIG_DIR=/home/you/.claude-dad claude`. When Claude and Codex are both full, MonoClone moves on to this login with the same strength of model. The order is your Claude, Codex, then the extra logins.

## Model pairs used when a subscription is full

| Claude | Codex |
|---|---|
| Opus 5.5 | GPT-6.3-Astra |
| Sonnet 5.5 | GPT-6.2-Sol |
| Haiku 5.5 | GPT-6.1-Terra |
