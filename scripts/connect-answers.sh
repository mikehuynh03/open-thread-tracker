#!/bin/bash
# Only the connections selected by the user. The desktop app runs without either.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
if [[ $OSTYPE == darwin* ]]; then
  data="$HOME/Library/Application Support/open-thread-tracker"
else
  data="${XDG_DATA_HOME:-$HOME/.local/share}/open-thread-tracker"
fi
plugin=open-thread-tracker@open-thread-tracker

connect_claude() {
  command -v claude >/dev/null || { echo "Install Claude Code first." >&2; exit 1; }
  mkdir -p "$data/answers" "$data/claude-mod"
  chmod 700 "$data/answers"
  cp -R claude-mod/.claude-plugin claude-mod/hooks "$data/claude-mod/"
  if [[ $OSTYPE != darwin* ]]; then
    sed -i 's|${home}/Library/Application Support/|${(await $.env.get("XDG_DATA_HOME")) ?? `${home}/.local/share`}/|' "$data/claude-mod/hooks/register.ts"
  fi
  claude plugin marketplace add "$data/claude-mod"
  claude plugin install "$plugin"
  echo "Claude replies enabled. Use /reload-plugins in sessions already open."
}

disconnect_t3() {
  if [[ -f "$data/t3-key-id" ]]; then
    t3 auth session revoke "$(<"$data/t3-key-id")" >/dev/null
    rm -f "$data/t3-key" "$data/t3-key-id"
  fi
}

connect_t3() {
  [[ $OSTYPE == darwin* ]] || { echo "T3 replies currently require macOS." >&2; exit 1; }
  command -v t3 >/dev/null || { echo "Install the T3 CLI first." >&2; exit 1; }
  mkdir -p "$data"
  if [[ -s "$data/t3-key" || -s "$data/t3-key-id" ]]; then
    echo "T3 is already configured. To replace its key, run bash scripts/connect-answers.sh --undo-t3 first."
    return
  fi
  local work
  work=$(mktemp -d "$data/.connect.XXXXXX")
  trap 'rm -rf "$work"' EXIT
  t3 auth session issue --scope orchestration:read --scope orchestration:operate --ttl 365d --label "Open Thread Tracker" --json > "$work/session"
  plutil -extract sessionId raw -o "$work/id" "$work/session"
  plutil -extract token raw -o "$work/key" "$work/session"
  [[ -s "$work/id" && -s "$work/key" ]] || { echo "T3 returned an incomplete key." >&2; exit 1; }
  chmod 600 "$work/key" "$work/id"
  mv "$work/id" "$data/t3-key-id"
  mv "$work/key" "$data/t3-key"
  rm -rf "$work"
  trap - EXIT
  echo "T3 replies enabled for one year on this Mac."
}

case ${1:-} in
  claude) connect_claude ;;
  t3) connect_t3 ;;
  --undo-t3) disconnect_t3 ;;
  --undo-claude) claude plugin uninstall "$plugin"; claude plugin marketplace remove open-thread-tracker ;;
  *) echo "usage: bash scripts/connect-answers.sh claude|t3|--undo-claude|--undo-t3" >&2; exit 2 ;;
esac
