# Changelog

## 1.62

- Search and read connected Gmail, Google Drive and GitHub accounts without a chat approval.
- Review connector writes in the active server chat on iPhone, Mac or web. Claude tool requests that require approval can also appear in the chat.
- Start a server-hosted chat from the Mac sidebar’s New menu. Claude and Codex see which MonoClone connectors are configured.
- Resumed Claude chats use the current system prompt.

## 1.61

- iPhone: paste a copied screenshot directly into the message field to attach it to your draft.
- iPhone: tighter spacing in the chat drawer, with history arrows beside New when chat history is available.

## 1.60

- Subscription handoff now keeps the strength of the model: Astra 6.3 and Opus 5.5 swap, Sonnet 5.5 and Sol 6.2 swap, Haiku 5.5 and Terra 6.1 swap.
- The "Keep going" button names the subscription and the model it will use, and the chat's model display switches to it right away (iPhone and web).
- Extra Claude logins on the server: list them in `~/.monoclone-server/claude_profiles.json` and they are tried after Claude and Codex. This is how a second person's Claude works from the phone.
- Connectors: MonoClone's own Gmail, Google Drive and GitHub tools (`server/connectors.py`). They work with every login, with no dependence on a Claude profile's connectors. See `docs/CONNECTORS.md`.
- Mac, iPhone and web/server are all 1.60.

## 1.59

- Agents panel: no longer sits under the top bar; finished subagents are collapsed under a "finished" toggle so only running ones show.

## 1.59

Public edition.

- Personalisation: appearance (liquid-glass look, colours, text size), providers, menu contents, labels and behaviour are stored as small JSON files under `~/Library/Application Support/MonoClone/personalization/`. Settings has a Customize page to edit, reset, export and import them, and to apply presets.
- Unlimited accounts: add as many Claude and Codex subscription accounts as you like, each with its own sign-in. Nothing is limited to two profiles.
- Antigravity (`agy`) is available as a provider when the CLI is installed.
- Privacy: no personal names, hostnames, addresses or accounts are built into the app or the repository. Server and phone companion addresses come from local, git-ignored configuration. Keys stay in the macOS Keychain; the app does not read or copy provider tokens.
- First-run welcome sheet with three optional steps (look, accounts, menus).
- Version now comes from the single `VERSION` file; `scripts/package.py` builds `MonoClone-<version>.app`.
- Added README, personalisation reference, publishing notes, contributing guide, security policy and GitHub templates and CI.
