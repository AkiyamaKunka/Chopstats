#!/usr/bin/env bash
# One-click phone setup (2026-09-28).
#
# Builds the app's bitewise://setup link from a PRIVATE env file and hands
# it to a connected phone — iPhone via `devicectl --payload-url`, Android via
# adb — so nobody types a server address or a 48-character upload key on a
# phone. With no phone attached it prints a QR to scan with the camera.
#
# Env file (default ~/.bitewise/server.env, chmod 600, NOT in the repo):
#   SERVER_URL=https://your.server.example   # origin only, https only; the app appends /api/...
#   UPLOAD_KEY=...                       # the server's ANDROID_API_KEY
#   BACKEND=claude                       # claude | glm | doubao (optional; blank or left out = claude)
#
# Usage: scripts/provision_phone.sh [--qr | --print]
# The link carries the upload key: it is never echoed unless you ask (--print).
set -euo pipefail

ENV_FILE="${BITEWISE_SERVER_ENV:-$HOME/.bitewise/server.env}"
[[ -f "$ENV_FILE" ]] || { echo "missing $ENV_FILE — see the header of this script" >&2; exit 1; }
SERVER_URL=""; UPLOAD_KEY=""; BACKEND="claude"
# shellcheck disable=SC1090
source "$ENV_FILE"
# A blank BACKEND= line in the env file means the default, as a left-out
# one does: it overrode it with nothing, and the app refused the whole link
# as "not valid" (hunt r2setup-3). One the app does not know is refused here,
# where it can be named. No ${VAR,,}: macOS ships bash 3.2.
BACKEND="$(printf '%s' "${BACKEND:-}" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
BACKEND="${BACKEND:-claude}"
case "$BACKEND" in
  claude|glm|doubao) ;;
  *) echo "BACKEND in $ENV_FILE must be claude, glm or doubao (leave it out for claude)" >&2; exit 1 ;;
esac
# The app trims the server value before it reads it (setup_link.dart; Dart's
# String.trim(): Unicode White_Space and U+FEFF), so an invisible space at
# either end (a no-break space from a web copy, a full-width one from a
# Chinese IME, a Windows line end) sets the phone up. Trimmed the same way
# here, before the checks below, and the link carries the trimmed address.
SERVER_URL="$(python3 -c 'import os, sys; sys.stdout.buffer.write(os.fsencode(sys.argv[1].strip("\t\n\v\f\r \x85\xa0                　﻿")))' "$SERVER_URL")"
[[ -n "$SERVER_URL" && -n "$UPLOAD_KEY" ]] || { echo "SERVER_URL and UPLOAD_KEY are required in $ENV_FILE" >&2; exit 1; }
# From 1.7.0 the app refuses a setup link whose server is not https://
# (app/lib/core/server_transport.dart): such a link would set up nothing.
[[ "$SERVER_URL" == https://* ]] || { echo "SERVER_URL in $ENV_FILE must start with https:// — Chopstats refuses plain-http servers (docs/SERVER_TLS.md sets up https)" >&2; exit 1; }
# The app refuses a link whose port no socket can use, or whose key holds
# anything but printable ASCII or is not 8 to 256 characters long
# (app/lib/core/setup_link.dart), and the phone can only say "not valid".
# Refused here instead, where the line can be named; the key is never echoed.
HOSTPORT="${SERVER_URL#https://}"; HOSTPORT="${HOSTPORT%%/*}"
# After that trim, the app refuses a host holding a space or anything but
# printable ASCII (a zero-width space, a full-width ：．１ from a copy): Dart's Uri escapes
# it and no request can reach the result (serverAddressUnusable in
# app/lib/core/server_transport.dart). Bytewise, as the key's check is.
HOST_REST="$(printf '%s' "$HOSTPORT" | LC_ALL=C tr -d '!-~'; echo x)"
if [[ "$HOST_REST" != x ]]; then
  echo "SERVER_URL in $ENV_FILE has a space or a character that is not plain ASCII in its address (often an invisible or full-width one from a copy) — type the address again" >&2; exit 1
fi
case "$HOSTPORT" in
  \[*\]:*) PORT="${HOSTPORT##*\]:}" ;;
  \[*\]) PORT="" ;;
  *:*) PORT="${HOSTPORT##*:}" ;;
  *) PORT="" ;;
esac
if [[ -n "$PORT" ]]; then
  DIGITS="${PORT#"${PORT%%[!0]*}"}"   # leading zeros dropped, as the app reads them
  if [[ "$PORT" == *[!0-9]* || ${#DIGITS} -gt 5 ]] \
      || (( 10#${DIGITS:-0} < 1 || 10#${DIGITS:-0} > 65535 )); then
    echo "SERVER_URL in $ENV_FILE has the port :$PORT — a port must be a number from 1 to 65535, or left out for https's own" >&2; exit 1
  fi
fi
# Anything left after deleting printable ASCII (bytewise, LC_ALL=C); the x
# keeps a trailing newline from being dropped by the substitution.
KEY_REST="$(printf '%s' "$UPLOAD_KEY" | LC_ALL=C tr -d '!-~'; echo x)"
if [[ "$KEY_REST" != x || ${#UPLOAD_KEY} -lt 8 || ${#UPLOAD_KEY} -gt 256 ]]; then
  echo "UPLOAD_KEY in $ENV_FILE must be 8 to 256 printable ASCII characters with no spaces — copy the server's ANDROID_API_KEY again" >&2; exit 1
fi

urlenc() { python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$1"; }
LINK="bitewise://setup?server=$(urlenc "$SERVER_URL")&key=$(urlenc "$UPLOAD_KEY")&backend=$(urlenc "$BACKEND")"
IOS_BUNDLE="dev.calorietracker.calorieTracker"
ANDROID_PKG="dev.calorietracker.calorie_tracker"

print_qr() {
  if python3 -c 'import qrcode' 2>/dev/null; then
    python3 -c 'import qrcode, sys; q = qrcode.QRCode(border=1); q.add_data(sys.argv[1]); q.make(); q.print_ascii(invert=True)' "$LINK"
    echo "Scan with the phone camera, then tap the banner to open it in the app."
  else
    echo "No python 'qrcode' module (pip install qrcode). Re-run with --print to get the link text." >&2
    exit 2
  fi
}

case "${1:-auto}" in
  --print) echo "$LINK"; exit 0 ;;
  --qr) print_qr; exit 0 ;;
esac

# iPhone: the first paired iOS device devicectl can see.
if command -v xcrun >/dev/null 2>&1; then
  TMP=$(mktemp); xcrun devicectl list devices --json-output "$TMP" >/dev/null 2>&1 || true
  UDID=$(python3 - "$TMP" <<'PYEOF'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(0)
for dev in d.get("result", {}).get("devices", []):
    hw = dev.get("hardwareProperties", {}); cp = dev.get("connectionProperties", {})
    if hw.get("platform") == "iOS" and cp.get("pairingState") == "paired":
        print(dev.get("identifier", "")); break
PYEOF
)
  rm -f "$TMP"
  if [[ -n "${UDID:-}" ]]; then
    echo "iPhone $UDID: opening the app with the setup link (confirm on the phone)…"
    xcrun devicectl device process launch --device "$UDID" --payload-url "$LINK" "$IOS_BUNDLE" >/dev/null
    echo "Done — tap 使用这台服务器 / Use this server on the phone."
    exit 0
  fi
fi

# Android: the first adb device.
if command -v adb >/dev/null 2>&1 && adb devices | awk 'NR>1 && $2=="device"{f=1} END{exit !f}'; then
  echo "Android: opening the app with the setup link (confirm on the phone)…"
  # adb joins its arguments into one command line for the phone's shell
  # without quoting them, so the link goes in single quotes there: unquoted,
  # the phone's sh cut it at the first '&' and the app got no key. The link
  # is percent-encoded (urlenc, safe=""), so it holds no single quote.
  if ! OUT=$(adb shell "am start -a android.intent.action.VIEW -d '$LINK' $ANDROID_PKG" 2>&1) \
      || printf '%s' "$OUT" | grep -q '^Error'; then
    printf '%s\n' "$OUT" | sed -E 's/(key=)[^&[:space:]]*/\1…/g' >&2
    echo "Android: the phone did not open the link." >&2
    exit 1
  fi
  echo "Done — tap 使用这台服务器 / Use this server on the phone."
  exit 0
fi

echo "No phone attached — scan this instead:"
print_qr
