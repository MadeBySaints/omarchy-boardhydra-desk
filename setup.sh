#!/usr/bin/env bash
# Connect the BoardHydra desktop board to one of your real boards.
# Writes ~/.config/boardhydra-desk/config.json (mode 600). Uses 2 API requests.
#
# The API key is a credential, so it is only ever written to a file this script has just created:
# private (mode 600, mode 700 folder), with a name nobody can predict, then moved into place in one step.
# The folder and every parent of it are checked first, the same way the desk checks its own storage
# (Storage.js): no symlinks, owned by you or root, and not writable by anyone else.
set -euo pipefail
umask 077

CONF_DIR="$HOME/.config/boardhydra-desk"
CONF="$CONF_DIR/config.json"
API_URL="${BOARDHYDRA_API_URL:-https://boardhydra.com}"
API_URL="${API_URL%/}"
owner=$(id -u)

die() { echo "$*" >&2; exit 1; }

# Only an https address, or this computer, may receive the key.
case "$API_URL" in
  https://*) ;;
  http://localhost|http://localhost:*|http://127.0.0.1|http://127.0.0.1:*|http://\[::1\]|http://\[::1\]:*) ;;
  *) die "BOARDHYDRA_API_URL must start with https:// (plain http:// is only accepted for this computer)." ;;
esac

# The same ancestry rule as Storage.js: every existing part of the path is a real directory owned by
# you or root, and nobody else can write to it (root-owned sticky folders such as /tmp are fine).
trusted_path() {
  local path=$1 info uid mode
  case "$path" in /*) ;; *) return 1 ;; esac
  case "$path/" in */../*|*/./*|*//*) return 1 ;; esac
  while [ "$path" != / ]; do
    [ ! -L "$path" ] || return 1
    if [ -e "$path" ]; then
      [ -d "$path" ] || return 1
      info=$(stat -c '%u %a' -- "$path") || return 1
      uid=${info%% *}; mode=${info#* }
      [ "$uid" = "$owner" ] || [ "$uid" = 0 ] || return 1
      if [ $((0$mode & 0022)) -ne 0 ]; then
        [ "$uid" = 0 ] && [ $((0$mode & 01000)) -ne 0 ] || return 1
      fi
    fi
    path=${path%/*}
    [ -n "$path" ] || path=/
  done
}

trusted_path "$CONF_DIR" ||
  die "Can't save the key: $CONF_DIR, or a folder above it, is a symlink or can be changed by another user. Fix that first; nothing was saved."
if [ -e "$CONF" ] || [ -L "$CONF" ]; then
  [ ! -L "$CONF" ] && [ -f "$CONF" ] && [ "$(stat -c '%u %h' -- "$CONF")" = "$owner 1" ] ||
    die "Can't save the key: $CONF is a link, or not yours. Remove it and run this again; nothing was saved."
fi

echo "BoardHydra desktop board setup"
echo "Create an API key in the app (Settings → API keys) if you don't have one."
echo
read -rsp "API key (bh_live_…, input hidden): " KEY; echo
if [[ ! "$KEY" =~ ^bh_live_[A-Za-z0-9_-]{8,200}$ ]]; then
  echo "That doesn't look like a BoardHydra API key (it should start with bh_live_)." >&2; exit 1
fi

TMP=$(mktemp -d); STAGE=""
trap 'rm -rf "$TMP"; [ -z "$STAGE" ] || rm -f -- "$STAGE"' EXIT
call() { # path -> body in $TMP/out, prints HTTP status
  # Headers go in on stdin (printf is a builtin), so the key never shows in a process list.
  printf 'Authorization: Bearer %s\nAccept: application/json\n' "$KEY" |
    curl -sS --max-time 15 --max-filesize 10485760 -o "$TMP/out" -w '%{http_code}' -H @- -- "$API_URL$1"
}
# Printable text only, cut to $2 characters.
CLEAN='def clean($n): tostring | gsub("[[:cntrl:]]"; "") | .[0:$n];'

status=$(call /api/v1/boards)
if [[ "$status" != 200 ]]; then
  echo "Couldn't list boards (HTTP $status): $(jq -r '.error? // ""' "$TMP/out" 2>/dev/null)" >&2
  exit 1
fi

jq -r "$CLEAN"' .[:50][] | select(.id | type == "string" and test("^[A-Za-z0-9_-]{1,64}$"))
  | [.id, (.name // "" | clean(60)), (.teamName // "" | clean(40)), (.cardCount // 0 | tostring)] | @tsv' \
  "$TMP/out" > "$TMP/boards.tsv"
if [[ ! -s "$TMP/boards.tsv" ]]; then echo "No boards on this account yet." >&2; exit 1; fi

echo; echo "Your boards:"
awk -F'\t' '{ printf "  %2d) %s%s  (%s cards)\n", NR, $2, ($3 != "" ? "  · " $3 : ""), $4 }' "$TMP/boards.tsv"
echo
read -rp "Show which board on the desktop? [1]: " PICK; PICK=${PICK:-1}
BOARD_ID=$(awk -F'\t' -v n="$PICK" 'NR==n {print $1}' "$TMP/boards.tsv")
[[ -n "$BOARD_ID" ]] || { echo "No board number $PICK." >&2; exit 1; }

status=$(call "/api/v1/boards/$BOARD_ID")
[[ "$status" == 200 ]] || { echo "Couldn't open that board (HTTP $status)." >&2; exit 1; }
mapfile -t LISTS < <(jq -r "$CLEAN"' .lists // [] | map(select(.closed | not)) | sort_by(.pos // 0)[] | .name // "" | clean(100)' "$TMP/out")

echo; echo "Lists on that board:"
for i in "${!LISTS[@]}"; do printf "  %2d) %s\n" $((i+1)) "${LISTS[$i]}"; done
echo
echo "The desktop has four columns. Pick up to four lists by number, e.g. \"1 2 3 4\"."
echo "(You can change them later by clicking the board name at the top of the desktop board.)"
read -rp "Lists [first four]: " -a PICKS
CHOSEN=()
for p in "${PICKS[@]:-}"; do
  [[ "$p" =~ ^[0-9]+$ ]] && (( p >= 1 && p <= ${#LISTS[@]} )) && CHOSEN+=("${LISTS[$((p-1))]}")
done
CHOSEN=("${CHOSEN[@]:0:4}")

read -rp "Background refresh every how many minutes? [10]: " MINS; MINS=${MINS:-10}
[[ "$MINS" =~ ^[0-9]+$ ]] && (( MINS >= 2 )) || MINS=10

# Check again right before writing, then create the folder if it is new.
trusted_path "$CONF_DIR" || die "Can't save the key: $CONF_DIR changed while this was running. Nothing was saved."
mkdir -p -- "$CONF_DIR"
[ "$(stat -c %u -- "$CONF_DIR")" = "$owner" ] || die "Can't save the key: $CONF_DIR is not yours. Nothing was saved."
chmod 700 -- "$CONF_DIR"
# A fresh file nobody could have prepared: mktemp creates it with O_EXCL, mode 600, under a random name.
STAGE=$(mktemp "$CONF_DIR/.config.json.XXXXXXXX")
# The key goes in on stdin; only non-secret values are arguments.
printf '%s' "$KEY" | jq -Rs --arg url "$API_URL" --arg board "$BOARD_ID" --argjson mins "$MINS" \
  '{apiUrl: $url, apiKey: ., boardId: $board, lists: $ARGS.positional, refreshMinutes: $mins}' \
  --args "${CHOSEN[@]}" > "$STAGE"
chmod 600 -- "$STAGE"
# One atomic replace (-T: never into a directory); a link at the destination is replaced, not followed.
mv -fT -- "$STAGE" "$CONF"; STAGE=""

echo
echo "Saved $CONF. The desktop board switches to this board within a few seconds."
