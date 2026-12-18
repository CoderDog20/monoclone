# Personalisation reference

MonoClone keeps every personal choice in small JSON files, one per area, in:

```
~/Library/Application Support/MonoClone/personalization/
```

| Area (file) | What it holds |
|---|---|
| `appearance.json` | Look: glass, colours, type, density, dot field, presets |
| `providers.json` | Accounts and command line provider descriptors |
| `menus.json` | Order, visibility, icons and custom items of each menu |
| `labels.json` | Renamed titles of built-in menu items |
| `behavior.json` | Reserved for behaviour defaults (no keys read in this version) |

Rules that apply to all files:

- A missing or unreadable file means defaults. Deleting a file resets that area.
- Every key is optional. Unknown keys are ignored. Out-of-range numbers are clamped.
- Colours are `RRGGBB` hex strings, with or without a leading `#`.
- Edit with the app closed, or use Settings > Customize, which reloads live.

## Export, import and sharing

Settings > Customize can export all areas as one bundle:

```json
{ "monoclone": 2, "appearance": { }, "providers": { }, "menus": { }, "labels": { } }
```

Importing a bundle writes only the areas it contains, then the app reloads them. Share a bundle as a plain `.json` file. Review a bundle from someone else before importing it: `providers.json` can name commands, and `menus.json` can hold shell items (see below). Account `configDirectory` paths are specific to one Mac.

An appearance preset can also be exported on its own:

```json
{ "monoclonePreset": 1, "name": "My look", "config": { } }
```

A bare appearance config (just the keys of `config`) is accepted as a preset too. Built-in presets are Near-black, Clear glass, Frosted, Solid dark, Light and High contrast. Built-ins cannot be edited, but you can save a copy.

## appearance.json

Shape: `{ "config": {...}, "presets": [ {id, name, config} ], "activePreset": "near-black" }`. An older file that is just the config object is still read.

`config` keys, with defaults and ranges:

| Key | Type / values | Default | Meaning |
|---|---|---|---|
| `glassMode` | `regular`, `clear`, `off` | `regular` | Liquid Glass style, or none |
| `glassIntensity` | 0 to 100 | 100 | Lower values lay a shade over the glass |
| `glassFrost` | 0 to 100 | 0 | Blur material under the glass |
| `scheme` | `auto`, `dark`, `light` | `dark` | Colour scheme |
| `canvasShade` | 0 to 1 | 0.82 | Darkness of the window background |
| `sidebarOpacity` | 0 to 1 | 1 | Sidebar fill |
| `panelOpacity` | 0 to 1 | 0.04 | Panel fill |
| `raisedOpacity` | 0 to 1 | 0.065 | Raised surfaces |
| `menuOpacity` | 0 to 1 | 1 | Menu and popover fill |
| `hoverOpacity` | 0 to 1 | 0.045 | Hover highlight |
| `selectedOpacity` | 0 to 1 | 0.075 | Selected row |
| `lineOpacity` | 0 to 1 | 0.055 | Dividers |
| `textContrast` | 0 to 1 | 0 | Pushes text toward full contrast |
| `accentHex` | hex | `E87345` | Accent colour |
| `sourceColors` | object of key to hex | `{}` | Colour overrides. Keys: `claude`, `codex`, `ollama`, `openrouter`, a provider id, or `local`, `cloud`, `codex`, `offline`, `add`, `del`, `toggle`, `claude2`, `sendCloud` |
| `cornerScale` | 0.3 to 2 | 1 | Corner roundness |
| `density` | `compact`, `comfortable`, `spacious` | `comfortable` | Spacing (0.85, 1, 1.15) |
| `uiFont` | font name or empty | empty | Interface font |
| `uiScale` | 0.7 to 1.5 | 1 | Interface size |
| `chatTextScale` | 0.7 to 1.6 | 1 | Chat text size |
| `chatWidth` | 0 or 420 to 1400 | 0 | Message column width in points; 0 keeps the narrow/wide menu choice |
| `monoFont` | font name or empty | empty | Code font |
| `dotStyle` | `off`, `static`, `interactive` | `off` | Dot field background |
| `dotDensity` | 0 to 1 | 0.5 | Dots per area |
| `dotColorHex` | hex | `FFFFFF` | Dot colour |
| `dotTrailReach` | 0 to 1 | 0.5 | How far the pointer trail reaches |
| `dotBurst` | 0 to 1 | 0.5 | Click burst strength |
| `showMascot` | bool | true | Pixel mascot |
| `showBrandMarks` | bool | true | Provider marks |
| `animationSpeed` | 0.25 to 3 | 1 | Animation speed |
| `motion` | `system`, `reduce`, `full` | `system` | Motion preference |
| `sidebarWidth` | 180 to 420 | 240 | Sidebar width in points |

## providers.json

Shape: `{ "accounts": [ ... ], "specs": [ ... ] }`.

`accounts`: any number of sign-ins. Defaults are one Claude Code and one Codex account.

| Key | Meaning |
|---|---|
| `id` | Unique id (letters, digits, dashes) |
| `name` | Name you see |
| `kind` | `Claude Code`, `Codex`, `Antigravity` or `Custom CLI` |
| `configDirectory` | Folder passed to the CLI as its config home (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`, or the spec's variable). Omit to use the CLI's normal login |
| `cliID` | For Antigravity and custom kinds, the `id` of the spec it runs |
| `colorHex` | Optional account colour |
| `enabled` | false hides the account without deleting it |

`specs`: how to run a command line tool through the same path as Claude Code and Codex. The Antigravity preset (`agy`) is always present.

| Key | Meaning |
|---|---|
| `id`, `name`, `command` | Identity and the executable to run |
| `args` | Argument template, split on spaces with quotes grouping words. Placeholders: `{model}` `{prompt}` `{effort}` `{resume}` `{cwd}` `{system}`. A token with an empty placeholder is dropped with the flag before it. If `{prompt}` is absent the prompt goes to stdin |
| `resumeArgs` | Added when continuing a conversation |
| `permissionArgs` | Extra arguments per permission level |
| `env` | Extra environment variables |
| `configEnvVar` | Variable that holds an account's config folder |
| `output` | `plain` or `stream-json` |
| `symbol`, `colorHex` | SF Symbol name and colour |
| `models`, `efforts` | Offered model ids and effort words |
| `statusArgs`, `loginArgs` | Arguments that report or start sign-in |
| `note`, `verified` | Help text, and whether the preset has been run |

Only add commands you trust: a spec runs a program on your Mac.

## menus.json

Shape: `{ "menus": { "<menu id>": [ entry, ... ] } }`. Only menus you changed are stored. An entry:

| Key | Meaning |
|---|---|
| `id` | A built-in item id, a `sep:` separator, or a custom id |
| `visible` | false hides the item (items marked unhideable stay) |
| `icon` | SF Symbol name override |
| `customTitle` | Title of a custom item |
| `custom` | `{ "kind": "prompt" \| "shell" \| "link", "value": "...", "command": "..." }` |

Custom items do nothing until clicked. `prompt` adds text to the message box, `link` opens an http, https or mailto URL, `shell` runs the command with `/bin/zsh -c` in the chat's folder. `command` is the word typed after `/` for slash-menu items.

Menu ids: `sidebar.header`, `sidebar.sections`, `sidebar.filter`, `sidebar.session`, `composer.options`, `composer.controls`, `composer.slash`, `topbar.leading`, `topbar.trailing`, `sidepanel.tabs`, `settings.pages`, `settings.keys`, `app.file`, `app.view`. Items missing from your saved list are added back at their default position, so new app versions show new items. Settings, Send and Customize cannot be hidden.

## labels.json

A flat object of `"<menu id>/<item id>": "New title"`, for renamed built-in items. Empty titles are ignored.

```json
{ "sidebar.sections/chats": "Conversations" }
```

## behavior.json

Reserved. This version reads no keys from it, but it is exported and imported with the rest.

## Reset

Delete a file, or use the reset buttons in Settings > Customize. Deleting the whole `personalization` folder returns every area to defaults.
