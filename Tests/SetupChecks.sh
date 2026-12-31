#!/bin/bash
# A local plugin install and T3 grant, without a running app, real account or live key.
set -euo pipefail
cd "$(dirname "$0")/.."
testdir=$(mktemp -d)
trap 'rm -rf "$testdir"' EXIT
export HOME="$testdir/home" PATH="$testdir/bin:$PATH" XDG_DATA_HOME="$testdir/data"
mkdir -p "$HOME" "$testdir/bin"
cat > "$testdir/bin/claude" <<'MOCK'
#!/bin/bash
echo "$*" >> "$HOME/claude-calls"
MOCK
cat > "$testdir/bin/t3" <<'MOCK'
#!/bin/bash
case "$*" in
  "auth session issue --scope orchestration:read --scope orchestration:operate --ttl 365d --label Open Thread Tracker --json")
    echo issued >> "$HOME/t3-calls"
    printf '{"sessionId":"example","token":"example-only"}\n' ;;
  "auth session revoke example") echo revoked >> "$HOME/t3-calls" ;;
  *) exit 1 ;;
esac
MOCK
chmod +x "$testdir/bin/"*
bash scripts/setup.sh </dev/null
[[ ! -f "$HOME/claude-calls" && ! -f "$HOME/t3-calls" ]]
bash scripts/connect-answers.sh claude
data="$XDG_DATA_HOME/open-thread-tracker"
if [[ $OSTYPE == darwin* ]]; then data="$HOME/Library/Application Support/open-thread-tracker"; fi
[[ -f "$data/claude-mod/hooks/register.ts" && -d "$data/answers" ]]
grep -qx 'plugin install open-thread-tracker@open-thread-tracker' "$HOME/claude-calls"
bash scripts/connect-answers.sh --undo-claude
grep -qx 'plugin uninstall open-thread-tracker@open-thread-tracker' "$HOME/claude-calls"
if [[ $OSTYPE == darwin* ]]; then
  bash scripts/connect-answers.sh t3
  bash scripts/connect-answers.sh t3
  [[ $(stat -f %Lp "$data/t3-key") == 600 && $(<"$HOME/t3-calls") == issued ]]
  bash scripts/connect-answers.sh --undo-t3
  [[ ! -e "$data/t3-key" && ! -e "$data/t3-key-id" ]]
  grep -qx revoked "$HOME/t3-calls"
fi
echo 'Optional setup checks passed.'
