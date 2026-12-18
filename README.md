# MonoClone

MonoClone is a native macOS workspace for coding agents. It puts several providers in one window: Claude Code, Codex, Antigravity, local models through Ollama, and cloud models through OpenRouter. You choose a folder, pick a model, and chat while the agent works in that folder.

It is an independent client. It is not made by, or affiliated with, the companies behind the tools it can start.

Version 1.62. The Mac app, the iPhone app and the web/server companion all share this one number (see `VERSION`).

Gmail, Google Drive and GitHub reads use the saved connector authorization. For writes, the iPhone, Mac and web clients display an approval in server-hosted chats. On Mac, Control-click **New** and select **New Server Chat**. See [Connector setup](docs/CONNECTORS.md).

## Quick start (Mac)

1. Install Xcode or the Command Line Tools: `xcode-select --install`.
2. Get the code: `git clone https://github.com/CoderDog20/monoclone.git && cd monoclone`
3. Build the app: `python3 scripts/package.py ~/Applications/MonoClone-1.62.app`
4. Open it from `~/Applications`. The first launch shows a short welcome sheet.
5. Install at least one agent CLI (see Recommended setup), sign in to it once in a terminal, then pick it in MonoClone's model picker.

If macOS says the app is from an unidentified developer, right-click it and choose Open once.

## Recommended setup

- **Start with one provider.** Claude Code or Codex gives the best result. Sign in on its own CLI first, then add it in Settings > Accounts.
- **Keep work in a git repository.** Agents can edit and delete files. Commit before a long run so you can undo.
- **Leave Full access off** until you trust a folder. Turn it on per chat, not globally.
- **Use a separate account entry per subscription** so limits and logins never mix.
- **Local models:** install Ollama, pull a model (`ollama pull <name>`), and it appears under Local.
- **Cloud models:** paste an OpenRouter key in Settings > Cloud models. It goes to the macOS Keychain.
- **Phone and web:** optional. See the next section.

## Three parts, one version

| Part | Where | Needs |
|---|---|---|
| Mac app | `Sources/`, `Package.swift` | macOS 26, Swift |
| iPhone app | `ios/` | Xcode, your own Apple developer team |
| Web and server companion | `server/` | Python 3 on a machine you own |

All three are 1.61. `VERSION` is the source of truth. The iPhone project's version fields are set to match.

## Screenshots

Placeholders, to be added under `docs/screenshots/`:

1. Main workspace with sidebar, chat and side panel
2. Settings > Accounts with several subscriptions
3. Settings > Appearance with a preset applied
4. Settings > Customize (menus, presets, export)
5. Model picker
6. First-run welcome sheet

## Requirements

- macOS 26 (Tahoe) or newer.
- A Swift toolchain that supports tools version 5.9 and macOS 26 (current Xcode or Command Line Tools).
- Optional, install only what you use:
  - `claude` (Claude Code CLI) for Claude subscriptions
  - `codex` (Codex CLI) for ChatGPT/Codex subscriptions
  - `agy` (Antigravity CLI) for Antigravity
  - Ollama for local models
  - An OpenRouter API key for cloud models

The app starts without any of these. Providers you have not set up are simply empty.

## Build, run and test

```
swift build            # debug build
swift test             # unit tests
python3 scripts/package.py ~/Applications/MonoClone-1.62.app   # signed .app bundle
```

`scripts/package.py` reads the version from `VERSION` and produces `MonoClone-<version>.app`. Run `swift run` only on a machine where opening a window is fine.

Server tests (optional companion): `python3 server/test_server.py` and the other `server/test_*.py` files.

## Providers and accounts

You can add any number of accounts to a provider. Open Settings > Accounts, add an account, and sign in. Each account keeps its own CLI configuration folder, so subscriptions never mix.

| Provider | How you sign in | What MonoClone stores |
|---|---|---|
| Claude | `claude` CLI login, run once per account in its own config folder | Account name and folder path |
| Codex | `codex` CLI login, once per account | Account name and folder path |
| Antigravity | `agy` run once in a terminal | Account entry; the argument preset is editable |
| Ollama | None, local server (default `http://127.0.0.1:11434`) | Address |
| OpenRouter | API key pasted in Settings > Cloud models | Key in the macOS Keychain |

MonoClone does not read, copy or send the sign-in tokens of the Claude, Codex or Antigravity CLIs. It starts the CLI you installed and lets it use its own login. Keys you type in (for example OpenRouter) go to the macOS Keychain, never to a file in the repository.

### Antigravity

1. Install the Antigravity CLI so `agy` is on your PATH, and sign in with `agy` in a terminal.
2. In Settings > Accounts, add an Antigravity account (the preset is always listed).
3. Choose an Antigravity model in the model picker.

If `agy` is not found, the provider shows as unavailable.

## Personalisation

Everything you can change lives in plain JSON files in:

```
~/Library/Application Support/MonoClone/personalization/
```

| File | Controls |
|---|---|
| `appearance.json` | Glass look, colours, text size, message width |
| `providers.json` | Accounts (any number) and command line provider descriptors |
| `menus.json` | What each menu contains and in what order |
| `labels.json` | Renamed titles of built-in menu items |
| `behavior.json` | Reserved for behaviour defaults |

Use Settings > Customize to edit these, reset an area, apply a preset, or export and import everything as one bundle. A bundle is a single JSON file you can share. Importing replaces only the areas that the bundle contains and then reloads the app live. See `docs/PERSONALIZATION.md` for the full schema.

You can also edit the files by hand while the app is closed. Unknown or broken files fall back to the defaults.

## Optional server, iPhone and web companion

The `server/` folder holds a small Python 3 server (standard library only) and a web client. `ios/` holds an iPhone app. Together they let you sync chats and run agents on a machine you own. This is optional and off by default.

- Bring your own host. Nothing points at a fixed address.
- The host address and access token are set in local configuration that is git-ignored, and the token is kept in the Keychain on the Mac.
- Use a private network or tunnel that you control.

See `server/README.md` for server details.

## Privacy

- No analytics and no accounts on a MonoClone service. There is none.
- Chats are saved on your Mac. With the companion enabled, they are also saved on your own host.
- Prompts go to the provider you pick, the same as using its own tool.
- Web search for local and OpenRouter models is off until you turn it on.
- No personal names, hostnames or addresses are built into the app or this repository.

## Contributing

See `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md` and `SECURITY.md`. Please read the licence first.

## Licence

See `LICENSE.md`. In short, as it is currently written: free to use for your own use, including at work, under a revocable licence granted to each individual. Copying, modifying, redistributing and selling are not allowed without written permission, and the licensor may revoke the licence at any time. It is not an open source licence.

## Trademarks

Claude, Claude Code, Anthropic, Codex, ChatGPT, OpenAI, Antigravity, Google, Ollama, OpenRouter and other names belong to their owners. MonoClone is an independent client and uses them only to say which tool it works with.
