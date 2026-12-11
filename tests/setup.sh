#!/usr/bin/env bash
# Runs the real setup.sh against a mock BoardHydra API and checks how it saves the API key.
# Needs bash, curl, jq and python3. Run as a normal user: bash tests/setup.sh
set -euo pipefail
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
fixture=$(mktemp -d)
server_pid=''
cleanup() {
  if [[ -n $server_pid ]]; then kill "$server_pid" 2>/dev/null || true; fi
  chmod -R u+rwx -- "$fixture" 2>/dev/null || true
  rm -rf -- "$fixture"
}
trap cleanup EXIT

python3 "$repo/tests/setup-api.py" "$fixture" &
server_pid=$!
for ((i=0; i<50; i++)); do [[ -f $fixture/port ]] && break; sleep 0.1; done
api="http://127.0.0.1:$(cat "$fixture/port")"

KEY=bh_live_testkey12345678
fail() { echo "FAIL: $*" >&2; exit 1; }
conf_dir() { echo "$fixture/home/.config/boardhydra-desk"; }
fresh_home() {
  rm -rf -- "$fixture/home" "$fixture/decoy" "$fixture/other"
  mkdir -p "$fixture/home/.config" "$fixture/decoy" "$fixture/other"
  chmod 700 "$fixture/home" "$fixture/home/.config"
  printf 'untouched' > "$fixture/decoy/file"; chmod 644 "$fixture/decoy/file"
}
# run_setup <api url>: answers the prompts (key, board, lists, minutes); output goes to $fixture/out
run_setup() {
  printf '%s\n1\n1 2\n5\n' "$KEY" | HOME="$fixture/home" BOARDHYDRA_API_URL="${1:-$api}" bash "$repo/setup.sh" >"$fixture/out" 2>&1
}
no_key_anywhere() { ! grep -rqs -- "$KEY" "$fixture/decoy" "$fixture/other"; }

# 1. a normal run
fresh_home
run_setup || { cat "$fixture/out"; fail "a normal run failed"; }
conf=$(conf_dir)/config.json
[[ $(stat -c %a "$conf") = 600 ]] || fail "config.json is not mode 600"
[[ $(stat -c %a "$(conf_dir)") = 700 ]] || fail "the config folder is not mode 700"
[[ $(jq -r .apiKey "$conf") = "$KEY" && $(jq -r .boardId "$conf") = board1 ]] || fail "config.json has the wrong content"
[[ $(jq -c .lists "$conf") = '["To do","Done"]' && $(jq .refreshMinutes "$conf") = 5 ]] || fail "lists or refresh interval wrong"
[[ $(ls -A "$(conf_dir)") = config.json ]] || fail "temporary files were left behind: $(ls -A "$(conf_dir)")"

# 2. files planted at the names the old script used, and a stale world-readable config
fresh_home
mkdir -p "$(conf_dir)"; chmod 700 "$(conf_dir)"
ln -s "$fixture/decoy/file" "$(conf_dir)/config.json.tmp"
printf 'old' > "$(conf_dir)/.config.json.tmp"; chmod 666 "$(conf_dir)/.config.json.tmp"
printf '{"stale":true}' > "$(conf_dir)/config.json"; chmod 644 "$(conf_dir)/config.json"
run_setup || { cat "$fixture/out"; fail "setup failed with planted files"; }
[[ $(cat "$fixture/decoy/file") = untouched ]] || fail "the key was written through a planted symlink"
[[ $(stat -c %a "$(conf_dir)/config.json") = 600 && $(jq -r .apiKey "$(conf_dir)/config.json") = "$KEY" ]] || fail "a stale config.json was not replaced by a private one"

# 3. the config folder is a symlink to somewhere else
fresh_home
ln -s "$fixture/other" "$(conf_dir)"
run_setup && fail "setup used a symlinked config folder"
grep -q "symlink" "$fixture/out" || fail "no clear message for a symlinked folder"
no_key_anywhere || fail "the key reached the symlink target"
[[ -z $(ls -A "$fixture/other") ]] || fail "files were created in the symlink target"

# 4. a parent folder other users can write to
fresh_home
chmod 777 "$fixture/home/.config"
run_setup && fail "setup used a folder others can write to"
[[ ! -e $(conf_dir) ]] || fail "the config folder was created under a writable parent"
no_key_anywhere || fail "the key was written"

# 5. config.json is itself a symlink
fresh_home
mkdir -p "$(conf_dir)"; chmod 700 "$(conf_dir)"
ln -s "$fixture/decoy/file" "$(conf_dir)/config.json"
run_setup && fail "setup followed a symlinked config.json"
[[ $(cat "$fixture/decoy/file") = untouched ]] || fail "the decoy was modified"

# 6. config.json has another hard link
fresh_home
mkdir -p "$(conf_dir)"; chmod 700 "$(conf_dir)"
printf 'old' > "$(conf_dir)/config.json"; ln "$(conf_dir)/config.json" "$fixture/other/linked"
run_setup && fail "setup replaced a hard-linked config.json"
[[ $(cat "$fixture/other/linked") = old ]] || fail "the other link was modified"

# 7. the key only goes to https, or to this computer
fresh_home
run_setup http://example.com && fail "setup accepted a plain http address for another computer"
grep -q "https://" "$fixture/out" || fail "no clear message for an http address"
[[ ! -e $(conf_dir) ]] || fail "something was saved for a refused address"
fresh_home
run_setup "$api/" || fail "a trailing slash on a local address was refused"

echo "PASS: key saved privately and atomically; planted files, symlinks, writable parents, hard links and plain http refused"
