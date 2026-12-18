# Security

## Reporting a problem

Please do not open a public issue for a security problem. Use the repository's private vulnerability reporting (Security tab, "Report a vulnerability"). If that is not enabled, open an issue asking for a private contact route, without details.

Include the version (see `VERSION`), what you did, and what you expected.

## What the app handles

- API keys (for example OpenRouter) are stored in the macOS Keychain.
- MonoClone does not read or copy the sign-in tokens of the Claude, Codex or Antigravity CLIs. Each CLI keeps its own login.
- The optional server companion uses a bearer token you create. Keep it private and use a private network or tunnel you control.

If you find a way to leak a key or token, or to run a command without the permission level the user chose, that is in scope.
