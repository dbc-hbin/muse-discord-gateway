#!/bin/bash
# General Discord REST helper for gateway workers. ALL Discord REST calls go
# through this script — never hand-roll curl with the bot token.
#
# Usage:
#   discord-api.sh GET    /channels/<id>/messages?limit=15
#   discord-api.sh POST   /guilds/<id>/emojis @body.json
#   discord-api.sh POST   /channels/<id>/messages '{"content":"hi"}'
#   discord-api.sh DELETE /guilds/<id>/stickers/<id>
#   discord-api.sh GET    https://cdn.discordapp.com/avatars/<uid>/<hash>.png?size=512 --out /tmp/avatar.png
#
# The bot token is read from env/bot-token and passed to curl via a 0600
# config file inside a 0700 tmpdir; it is never in argv, never printed, and
# the tmpdir is removed on exit. Response body goes to stdout (or --out FILE);
# the HTTP status goes to stderr as "HTTP <code>". Exit 0 on 2xx, 1 otherwise.
set -u
GW=/home/hatch/workspace/discord-gateway
TOKEN_FILE="$GW/env/bot-token"
PROXY="${BRIDGE_HTTPS_PROXY:-http://hatch-egress-proxy:3128}"

METHOD="${1:-}"
TARGET="${2:-}"
BODY=""
OUT=""
shift 2 2>/dev/null || true
while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="$2"; shift 2 ;;
    *) BODY="$1"; shift ;;
  esac
done

[ -n "$METHOD" ] && [ -n "$TARGET" ] || { echo "usage: discord-api.sh METHOD PATH|URL [JSON|@file] [--out FILE]" >&2; exit 2; }

case "$TARGET" in
  /api/*) URL="https://discord.com$TARGET" ;;
  /*)     URL="https://discord.com/api/v10$TARGET" ;;
  https://cdn.discordapp.com/*) URL="$TARGET" ;;
  *) echo "refusing target: $TARGET" >&2; exit 2 ;;
esac

TMPD=$(mktemp -d)
chmod 700 "$TMPD"
trap 'rm -rf "$TMPD"' EXIT

CURL_ARGS=(-s --max-time 60 -x "$PROXY" -X "$METHOD")
case "$URL" in
  https://cdn.discordapp.com/*) ;;  # CDN downloads need no auth header
  *)
    [ -f "$TOKEN_FILE" ] || { echo "token file missing" >&2; exit 1; }
    TOKEN=$(cat "$TOKEN_FILE")
    printf 'header = "Authorization: Bot %s"\nheader = "Content-Type: application/json"\n' "$TOKEN" > "$TMPD/cfg"
    unset TOKEN
    chmod 600 "$TMPD/cfg"
    CURL_ARGS+=(-K "$TMPD/cfg")
    ;;
esac
[ -n "$BODY" ] && CURL_ARGS+=(--data-binary "$BODY")

if [ -n "$OUT" ]; then
  CODE=$(curl "${CURL_ARGS[@]}" -o "$OUT" -w '%{http_code}' "$URL")
  echo "HTTP $CODE" >&2
else
  RESP=$(curl "${CURL_ARGS[@]}" -w '\n%{http_code}' "$URL")
  CODE=$(printf '%s' "$RESP" | tail -n 1)
  PAYLOAD=$(printf '%s' "$RESP" | sed '$d')
  echo "HTTP $CODE" >&2
  printf '%s' "$PAYLOAD"
  [ -n "$PAYLOAD" ] && printf '\n'
fi

case "$CODE" in
  2*) exit 0 ;;
  *)  exit 1 ;;
esac
