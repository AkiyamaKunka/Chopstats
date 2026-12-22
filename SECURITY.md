# Security Notes

## Reporting a security issue

Do not open a public issue for anything security-sensitive. Use the email address in the [Contact section of the support page](docs/SUPPORT.md#contact).

## Server and fork checklist

This project is designed for a private personal deployment. Before publishing a fork or repository publicly, complete this checklist.

## Required Secrets

Store these in `.env` on the server and never commit them:

- `GEMINI_API_KEY`
- `TELEGRAM_BOT_TOKEN`
- `TELEGRAM_CHAT_ID`
- `ANDROID_API_KEY`
- `MEAL_RELAY_API_KEY`, if the legacy relay runs with its own key (defaults to `ANDROID_API_KEY`)
- `PUSHPLUS_TOKEN` and `PUSHPLUS_TOPIC`, if used

Generate `ANDROID_API_KEY` with a high-entropy random value, for example:

```bash
python3 -c "import secrets; print(secrets.token_urlsafe(32))"
```

Use the same `ANDROID_API_KEY` in the Android/iOS upload clients. A `replace-with-…` example value from the docs counts as no key: the server refuses to start on it, and neither the upload API nor the legacy relay accepts it.

## Public Repository Checklist

- Copy `.env.example` to `.env` locally and keep `.env` ignored.
- Copy `android/calorie_tracker_upload.example.json` to `~/.calorie_tracker_upload.json` on the phone and set file mode `600`.
- Keep `server.env` (the file `scripts/provision_phone.sh` reads), the Garmin token folder and every backup of these files outside the repository. `.gitignore` and `scripts/check_public_safety.sh` know the names above; a copy under another name is only stopped if the check knows the format or the name of the key in it.
- Do not commit exported iOS Shortcuts (`*.shortcut`, `*.wflow`); they may embed upload keys.
- Do not commit `logs/`, `reports/`, `*.db`, `__pycache__/`, or generated photo data.
- Use placeholder launchd plists from this repo; keep machine-specific plists local.
- Rotate any token, bot token, or API key that was ever committed or shared.

## Existing History Warning

This working tree has been cleaned for future commits, but earlier git history may contain runtime logs, reports, personal paths, chat IDs, server IPs, and credentials.

For a public GitHub repository, do one of these:

1. Create a fresh public repository from a clean export of the current working tree, without `.git`.
2. Or rewrite history with a tool such as `git filter-repo` or BFG, then force-push only after rotating every secret that appeared in history.

A normal commit that deletes secrets from the current tree does not remove them from existing git history.

## Network Notes

Phone upload endpoints use `X-API-Key` authentication. Prefer HTTPS or a trusted VPN in front of the server whenever possible; plain HTTP exposes metadata and the upload key to networks between the phone and server. The app sends nothing to a plain HTTP address, and neither does the Android upload watcher unless its config says `"allow_http": true` (for an address inside your own VPN).

Set `TRUSTED_PROXY_ENABLED=1` only when a trusted reverse proxy is the only way to reach the upload API (Flask bound to `127.0.0.1`; see [docs/SERVER_TLS.md](docs/SERVER_TLS.md#6-close-plain-http)). While the API can still be reached directly, for example on port 5000 next to the proxy, clients can spoof `X-Forwarded-For` to fake VPN evidence. The bot redacts the Telegram token from its logs and error messages, but treat log files as sensitive anyway.

The upload API drops a connection that sends or reads nothing for 30 seconds. A request must also send its request line and headers within 30 seconds in all, and a request without the key must be done within 30 seconds in all, however slowly it sends; only a request with the key may take longer (a slow upload, a long analysis). At most 256 connections are served at once: one more is closed at once, before the key is checked, and the log says so (at most once a minute). So idle or slow connections cannot hold the server's threads and file descriptors (the bot's database, Telegram and analyses share them) for longer than that, but a steady stream of new connections from anywhere can still keep the API busy; a reverse proxy or firewall in front is the defence against that.

The legacy `meal_relay.py` binds to `127.0.0.1` by default (override with `MEAL_RELAY_HOST`), requires `X-API-Key` (`MEAL_RELAY_API_KEY`, falling back to `ANDROID_API_KEY`), and rejects request bodies over 2 MB. It serves up to 64 connections at once with the same 30-second limits. Do not expose it publicly without a reverse proxy, TLS, and authentication.
