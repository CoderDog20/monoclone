# MonoClone server and web client (1.61)

An optional companion for the Mac app. It is plain Python 3 (standard library only) plus a web client in `web/`. Run it on a machine you own; the phone app and browser talk to it.

## Run

```
python3 server/server.py
```

Configuration comes from `~/.config/monoclone/server.env` (copy `.env.example` from the repository root and fill it in). The access token is generated on first start and stored on that machine only. Put the server behind a private network or tunnel you control. Do not expose it directly to the internet.

## Test

```
python3 server/test_server.py
```

The other `server/test_*.py` files cover individual parts. Some browser tests need Playwright and are optional.

## iPhone app

Open `ios/MonoClonePhone.xcodeproj` in Xcode, pick your own development team, and run it on your phone. Enter your server address and token in the app's settings.
