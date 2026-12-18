# File info

What each file does, from the header comment of each file. Files without a header show a dash. Regenerate when files change.


## Mac app (Sources/MonoClone)

| File | Purpose |
|---|---|
| `Sources/MonoClone/AgentActions.swift` | What local and cloud models may do beyond reading and writing files, by permission level. |
| `Sources/MonoClone/AgentTeam.swift` | A team like Berry's: an orchestrator splits the goal, workers do the parts one after another, |
| `Sources/MonoClone/Alerts.swift` | Settings > General > Alerts. Both options are off by default. |
| `Sources/MonoClone/App.swift` | - |
| `Sources/MonoClone/AppearanceConfig.swift` | Everything visual a user can change. Stored as the "appearance" personalization area. |
| `Sources/MonoClone/AppearanceDesigner.swift` | Settings > Appearance: presets, a live preview and every visual setting, each section resettable. |
| `Sources/MonoClone/AppearanceDotField.swift` | Optional dot-grid background driven by the Appearance settings. Off draws nothing. |
| `Sources/MonoClone/AppearanceStore.swift` | The resolved colours for one config. Pure, so tests can check it without a window. |
| `Sources/MonoClone/AskUser.swift` | A question a model wants answered before it goes on. |
| `Sources/MonoClone/AutoRoute.swift` | Internal routing keeps a project lead chat going when a subscription runs out. |
| `Sources/MonoClone/BrandMarks.swift` | The real Claude and OpenAI marks (Simple Icons, CC0), drawn from SVG by the system and tinted like text. |
| `Sources/MonoClone/ChangesPanel.swift` | - |
| `Sources/MonoClone/ChatAppearance.swift` | Chat look the user can change from the composer's three-dots menu. Stored in UserDefaults (@AppStorage) and read live. |
| `Sources/MonoClone/ChatChanges.swift` | What changed in a chat's folder since the chat's first message, with or without Git. |
| `Sources/MonoClone/ChatImages.swift` | Pictures that are part of a chat. A reply holds `![picture](mc-image:<name>)`; the file lives in |
| `Sources/MonoClone/CloudModelChooser.swift` | The OpenRouter list: tick the cloud models you want in the model picker. Claude, Codex and |
| `Sources/MonoClone/Compact.swift` | How much of the interface a small window keeps. |
| `Sources/MonoClone/CompactionMonitor.swift` | Observe local rollout boundaries because codex exec omits them from its JSON stream. |
| `Sources/MonoClone/Composer.swift` | Each chat keeps its own unsent text, so switching chats never loses it. |
| `Sources/MonoClone/ComposerLayout.swift` | Lays out [controls, field, send]. Narrow: one row, field in the middle. |
| `Sources/MonoClone/Connections.swift` | Only provider API keys live here. Subscription credentials remain owned by the CLIs. |
| `Sources/MonoClone/DraftBuffer.swift` | Only editors and the blank-chat greeting subscribe to typing. |
| `Sources/MonoClone/Dropdown.swift` | Arrowless dropdown menus, closer to the reference app's menus than SwiftUI popovers. |
| `Sources/MonoClone/DuetLinks.swift` | Sidebar rows that open Claude Duet. Nothing is embedded; each opens its own app, or the website if the app is missing. |
| `Sources/MonoClone/Entry.swift` | - |
| `Sources/MonoClone/Equality.swift` | A row that is drawn again only when its key changes, so rows that did not change are skipped while another one streams. |
| `Sources/MonoClone/GlassKit.swift` | Shared Liquid Glass look for the side panel, settings and sheets. Neutral colors only. |
| `Sources/MonoClone/HomeRepos.swift` | Repositories for the composer's folder menu and sidebar groups. |
| `Sources/MonoClone/JevRouter.swift` | Optional per-message model router. TypeSafe's Jev (a hosted decision model, reached through |
| `Sources/MonoClone/LegacyIdentity.swift` | The app's neutral identifiers, and a one-time bridge from the identifiers older builds used, |
| `Sources/MonoClone/LiveReply.swift` | Claude Code style status line while a reply is running: a turning star, a playful word that |
| `Sources/MonoClone/LiveText.swift` | Collects a streaming local reply and hands it to the screen a few times a second. |
| `Sources/MonoClone/LocalThinking.swift` | Turning thinking off for local models. What works depends on the model (measured 2026-12-07). |
| `Sources/MonoClone/Mascot.swift` | Pixel mascots drawn from string bitmaps ("#" = filled). Own designs. |
| `Sources/MonoClone/MenuConfig.swift` | What a custom menu item does when it is clicked. Nothing runs until then. |
| `Sources/MonoClone/MenuRegistry.swift` | One built-in menu item. `canHide: false` keeps Settings and Customize reachable. |
| `Sources/MonoClone/MenuRender.swift` | Draws one configured menu. `row` draws each built-in item; separators and custom items are drawn here. |
| `Sources/MonoClone/Mirror.swift` | Copies the project folders your chats work in to your server, and brings back changes made there. |
| `Sources/MonoClone/ModelAgent.swift` | Local/cloud models share a small tool harness. What they may do depends on the permission level (AgentActions). |
| `Sources/MonoClone/ModelDiscovery.swift` | Discovers models from metadata already cached by the installed Codex CLI. |
| `Sources/MonoClone/ModelFacts.swift` | What is known about a model beyond its name. Cloud and subscription details come from your server's |
| `Sources/MonoClone/ModelPicker.swift` | - |
| `Sources/MonoClone/Models.swift` | Antigravity CLI (`agy`) and user-defined command line tools run through the same Runner path (see ProviderConfig.swift). |
| `Sources/MonoClone/MonocodeImport.swift` | One-time port of chats from Monocode Native. It copies Monocode's database to a temporary |
| `Sources/MonoClone/Ollama.swift` | Ollama server API used by Settings > Local models and the local agent loop. |
| `Sources/MonoClone/OnboardingSheet.swift` | First-run welcome: three skippable steps that each open the matching Settings page. |
| `Sources/MonoClone/Orchestrator.swift` | The project lead pattern (after Anthropic's orchestrator-worker design): you talk to one lead chat in plain words, |
| `Sources/MonoClone/Persistent.swift` | Persistent mode: after each finished reply the app sends a follow-up turn until the user says finish or done. |
| `Sources/MonoClone/PersonalConfig.swift` | MonoClone 2.0: everything a user can personalise lives in small JSON files under |
| `Sources/MonoClone/ProjectSearch.swift` | The two file tools the phone's models have besides list, read and write. |
| `Sources/MonoClone/Projects.swift` | A project is one lead chat. You talk to the lead in plain words; it writes precise briefs, hands them to |
| `Sources/MonoClone/ProviderConfig.swift` | How a command line provider writes its answer. |
| `Sources/MonoClone/RemoteOllama.swift` | Models that run on your server. The Mac talks to that computer's Ollama through the MonoClone |
| `Sources/MonoClone/RemoteRun.swift` | Where a chat's replies are produced. A chat that was started on your server is always served there, |
| `Sources/MonoClone/ReplyBudget.swift` | Soft limits on how long a local model may think and how long its answer may be (0 = no limit). |
| `Sources/MonoClone/ReplyText.swift` | A reply's words, lists, quotes, code and tables in one native text view, so a drag (or Command-A) |
| `Sources/MonoClone/Runner.swift` | Set for Antigravity and custom CLI providers: how their output is read and whether the prompt goes in on stdin. |
| `Sources/MonoClone/RunnerCapability.swift` | - |
| `Sources/MonoClone/SessionSearch.swift` | Search over chats by title, folder, project name and the words said inside them. |
| `Sources/MonoClone/SettingsSync.swift` | The choices that follow you between this Mac and the phone: model, effort, permission, thinking, |
| `Sources/MonoClone/SidePanel.swift` | The right side of the window: what changed, the folder's files, and the agent team. |
| `Sources/MonoClone/Sidebar.swift` | Sidebar: New and the session list. Drag its right edge to resize or hide it. |
| `Sources/MonoClone/SidebarHandle.swift` | The draggable wall between the sidebar and the chat, as a real AppKit view. |
| `Sources/MonoClone/SlashCommands.swift` | One entry in the "/" menu above the composer. |
| `Sources/MonoClone/Speed.swift` | Tokens per second of local models on this Mac, measured from real replies and kept in ~/.monoclone/tps.json. |
| `Sources/MonoClone/Split.swift` | How the chats of a split view are laid out. Every pane in a row is the same width and every row the same height, |
| `Sources/MonoClone/Store.swift` | Set when it was handed to the running reply: exactly what was sent. |
| `Sources/MonoClone/StoreExtras.swift` | Split view, project lead routing and question popups. The state lives in `Store`; the behavior is here. |
| `Sources/MonoClone/StoryTags.swift` | Keeps confidence tags such as [confirmed] out of stories written by local models. The system prompt may ask for |
| `Sources/MonoClone/Sync.swift` | Converts chats to and from the JSON the MonoClone server on your server stores. |
| `Sources/MonoClone/TableLayout.swift` | A table whose columns are sized by their text. Short columns keep their natural width; |
| `Sources/MonoClone/Theme.swift` | Dark palette (2026-12-05 pass 5). The user found the earlier gray theme too light, so |
| `Sources/MonoClone/Ticking.swift` | Whether the app is in front and visible. Animated tickers stop while it is not, so a hidden window costs nothing. |
| `Sources/MonoClone/Transcript.swift` | Keep only the latest revision of each reply in the mounted transcript. |
| `Sources/MonoClone/TranscriptWindow.swift` | Split only the requested page. A restored transcript may have no user row. |
| `Sources/MonoClone/Usage.swift` | One rate-limit window (for example Claude's 5-hour window). `percent` is 0...100. |
| `Sources/MonoClone/UsageHistory.swift` | Cached reads are included in input. |
| `Sources/MonoClone/UsageHistoryView.swift` | - |
| `Sources/MonoClone/WebFacts.swift` | Model details this Mac can get by itself, so they do not depend on reaching your server: |
| `Sources/MonoClone/WebTools.swift` | Web search for local and OpenRouter models. Off unless you turn it on. |
| `Sources/MonoClone/Window.swift` | Tells the layout how far the window's own traffic-light buttons reach, so the sidebar toggle never |

## Tests (Tests/MonoCloneTests)

Swift unit tests, one file per area: AppearanceTests, AskUserTests, AutoRouteTests, AwayPasswordTests, AwayTests, ChatImagesTests, ChatKeepingTests, ChatSurfaceTests, CloudChooserTests, CloudCostTests, CompactTests, DraftPublicationTests, DraftTests, IntegrationTests, JevRouterTests, LagFixTests, LiveTextTests, LocalServerConfigTests, LocalThinkingTests, LoopAndClockTests, MacAuditTests, MacUIRegressionTests, OllamaTests, OnboardingTests, PCListTests, ParityTests, PersistentTests, PhoneRepairTests, ProjectTests, PromptDeliveryTests, RemoteOllamaTests, ReplyAndAttachTests, ReplyBudgetTests, ReplyOrderTests, RunnerCapabilityTests, ServedByTests, SidePanelTests, SidebarDragTests, SidebarHandleTests, SplitViewTests, SteerTests, StoryAndSettingsTests, StreamingPerfTests, SyncTests, TableLayoutTests, TranscriptWindowTests, UsageHistoryTests, UsageTests, VisualTests, WebFactsTests, WebToolsTests, WindowResizeTests, WorkerFollowUpTests.

## Server companion (server)

| File | Purpose |
|---|---|
| `server/away.py` | Cloudflare access: local-model execution and authenticated transcript/picture sync. |
| `server/chat_search.py` | Search inside saved chats, so a phrase you said finds the chat even when its title does not say so. |
| `server/connectors.py` | The Gmail, Google Drive and GitHub MCP tools and the connector approval client. |
| `server/desktop.py` | Desktop routes for files, changes and the agent team, plus the shared tool approval endpoint. |
| `server/extras.py` | Two small things added to chats: the note for messages sent from a phone (with screenshots), and keeping |
| `server/images.py` | Pictures in chats. A reply holds ![picture](mc-image:<name>); the file lives in ~/.monoclone-server/images. |
| `server/jev.py` | Compatibility for older server entry points that still call the retired picker. |
| `server/localimage.py` | Pictures made on this PC: stable-diffusion.cpp + Z-Image-Turbo with an abliterated Qwen3 4B text encoder. |
| `server/orchestrator.py` | Project lead chats on the server: the same pattern as the Mac app's Orchestrator.swift. |
| `server/prompt_policy.py` | Migrate the old separate cloud/subscription prompts without dropping custom instructions. |
| `server/public_web.py` | Read-only public web tools for MonoClone's local model runner. |
| `server/server.py` | MonoClone sync + agent server. Standard library only. |
| `server/session_sync.py` | Shared transcript checks and incremental session listing for both transports. |
| `server/usage_history.py` | Usage History for GET /api/usage/history. Mirrors the 1.03 Mac UsageHistory semantics. |
| `server/web/app.js` | MonoClone phone app. Talks only to the MonoClone server on your server. |
| `server/web/chat_history.js` | Keep only ids in memory. Recheck eligibility after sync, archive or deletion. |
| `server/web/desktop.html` | - |
| `server/web/desktop.js` | MonoClone desktop screen for your server. Same layout as the Mac app; talks only to the local server. |
| `server/web/desktop_home.js` | Home-screen pieces shared with desktop.js: usage rings, the dollars-over-cents balance and the walking pixel mascot. |
| `server/web/index.html` | - |
| `server/web/local_options.js` | - |
| `server/web/picture_upload.js` | A draft belongs to the chat it was attached to, even if the user switches chats during upload. |
| `server/web/picture_viewer.js` | - |
| `server/web/usage_history.js` | Usage History for Settings, shared by the phone page (app.js) and the desktop page (desktop.js). |

Server tests are the `server/test_*` files; run them with `python3 server/<name>.py`.

## Scripts (scripts)

| File | Purpose |
|---|---|
| `scripts/apply-update.sh` | Runs on your server every 2 minutes (monoclone-update.timer). Installs the staged server once nothing is using it. |
| `scripts/away_watch.py` | Runs on your server every few minutes (monoclone-away-watch.timer, set up by monoclone-away.sh on). |
| `scripts/build-and-open.command` | - |
| `scripts/config.sh` | Sourced by the other scripts. Reads your own server details from a file that is never committed: |
| `scripts/copy-away-link.sh` | Run on the Mac while at home: puts the full away link (address and token) on the clipboard without showing it. |
| `scripts/copy-token.sh` | Copies the MonoClone server access token from your server to this Mac's clipboard without printing it. |
| `scripts/deploy.sh` | Copies the server to your server, restarts it, and installs the phone app over Wi-Fi. |
| `scripts/download-gemma4-26b.sh` | Run on your server. Downloads weights without loading the model or changing GPU settings. |
| `scripts/fix-codex-sandbox.sh` | Lets Codex's sandbox work on Ubuntu 24.04. Run on your server; asks for your password. |
| `scripts/icon-glass.swift` | Run from the repository root: swift scripts/icon-glass.swift |
| `scripts/icon.swift` | usage: swift icon.swift out.png [ios] |
| `scripts/install-phone-when-seen.sh` | Installs the iPhone app the next time the phone is reachable (cable or same Wi-Fi), then removes itself. |
| `scripts/mock_server.py` | A stand-in MonoClone server for screenshots and tests of the iPhone app in the Simulator (and of the web pages). |
| `scripts/monoclone-away.sh` | Runs on your server. Turns the Cloudflare tunnel to MonoClone's local-models-only port on or off. |
| `scripts/package.py` | Build a signed archive. Versioned releases in ~/Applications also update the stable launcher. |
| `scripts/point-ai-folder.py` | Point the Dock Folders "AI" folder at the stable MonoClone launcher. |
| `scripts/price_refresh.py` | Runs on your server (systemd user timer). Reads live OpenRouter prices for the models saved in |
| `scripts/queue-update.sh` | Sends the server to your server now and installs it there by itself as soon as nothing is using it. |
| `scripts/restart-after-turn.swift` | Run outside MonoClone so closing its old process cannot cancel the relaunch. |
| `scripts/set-away-password.sh` | Runs on your server as the normal user (no sudo). Sets, removes or reports the away password. |
| `scripts/setup-mac-sync.sh` | Gives the Mac app the server access token directly (Keychain), so nothing has to be pasted. |

## iPhone app (ios/MonoClonePhone)

| File | Purpose |
|---|---|
| `ios/MonoClonePhone/API.swift` | - |
| `ios/MonoClonePhone/ChatSearch.swift` | Finds words said inside a chat, so search is not limited to titles. |
| `ios/MonoClonePhone/Composer.swift` | Local models only: whether they reason before answering. Off keeps replies quick. |
| `ios/MonoClonePhone/LocalOptions.swift` | Settings for local models, kept on this phone. A setting that is not stored is "Default": nothing is sent for it. |
| `ios/MonoClonePhone/MainView.swift` | Unsent text per chat, so switching chats does not lose it. |
| `ios/MonoClonePhone/Markdown.swift` | - |
| `ios/MonoClonePhone/ModelInfo.swift` | - |
| `ios/MonoClonePhone/Models.swift` | - |
| `ios/MonoClonePhone/MonoClonePhoneApp.swift` | if DEBUG |
| `ios/MonoClonePhone/Pictures.swift` | Pictures travel inside the message text as ![picture](mc-image:<name>), the same form the server uses for replies. |
| `ios/MonoClonePhone/ProjectModel.swift` | Any JSON value, so fields this app does not know about survive a decode and encode unchanged. |
| `ios/MonoClonePhone/Projects.swift` | A chat's title from its first message: the words only, never the picture links. |
| `ios/MonoClonePhone/PromptModels.swift` | - |
| `ios/MonoClonePhone/ReplyNotifications.swift` | - |
| `ios/MonoClonePhone/Sheets.swift` | Same glass look as the Mac's GlassKit: big continuous cards, quiet wells inside them, no outlines. |
| `ios/MonoClonePhone/Store.swift` | - |
| `ios/MonoClonePhone/Theme.swift` | Same palette as the desktop app (Sources/MonoClone/Theme.swift). |
| `ios/MonoClonePhone/UsageHistoryPage.swift` | Reply of GET /api/usage/history. Only token counts and names: no chat text, no account ids. |
| `ios/MonoClonePhone/WorkspaceSheet.swift` | - |

## Top level

| File | Purpose |
|---|---|
| `Package.swift` | Swift package: one executable target and one test target, macOS 26. |
| `VERSION` | Single source of the app version, read by `scripts/package.py`. |
| `CHANGELOG.md` | Release notes. |
| `LICENSE.md` | Licence terms. |
| `docs/PERSONALIZATION.md` | Schema reference for the personalisation JSON files. |
| `docs/PUBLISHING.md` | Owner checklist for publishing. |
