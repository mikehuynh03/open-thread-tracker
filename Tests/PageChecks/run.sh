#!/bin/bash
# Checks the page in headless browsers with invented states. Prints what fails, and exits with 1 if anything did.
# Each width and motion has a browser of its own for each part of row.js, and they all run at the same time.
# With names of parts, like `run.sh row popup`, only those run.
cd "$(dirname "$0")/../.."
parts=($(awk '/^  \/\/ ---- part/ { print $4 }' Tests/PageChecks/row.js))
for name in "$@"; do
  [[ $name != *[[:space:]]* && " ${parts[*]} " == *" $name "* ]] || { echo "No part '$name'. There are: ${parts[*]}" >&2; exit 2; }
done
out=$(mktemp -d)
printf '%s' '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><circle cx="16" cy="16" r="12"/></svg>' > "$out/icon.svg"
setups=()
for part in "${parts[@]}"; do
  [[ $# == 0 || " $* " == *" $part "* ]] || continue
  setups+=("1280 no-preference $part" "1280 reduced-motion $part" "1920 no-preference $part" "1920 reduced-motion $part")
done
jobs=()
ab() { npx -y agent-browser@0.42.0 --session "$session" "$@"; }
session_of() { echo "thread-icons-$$-${1// /-}"; }
# What all parts share, then the one part, then the end.
part_of_checks() { awk -v part="$1" '/^  \/\/ ---- part/ { at = $4; next } /^  \/\/ ---- end/ { at = part } !at || at == part' Tests/PageChecks/row.js; }
cleanup() {
  # With their children, or one could open its browser again after it was closed here.
  for job in "${jobs[@]}"; do kill -- "-$job" 2>/dev/null; done
  for setup in "${setups[@]}"; do session=$(session_of "$setup"); ab close >/dev/null 2>&1 & done
  wait
  rm -rf "$out"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

check() {
  read -r width motion part <<<"$1"
  session=$(session_of "$1")
  ab set viewport "$width" 620 >/dev/null || return 1
  ab set media dark "$motion" >/dev/null
  ab open "file://$PWD/Sources/TrackerApp/Web/row.html" >/dev/null || return 1
  ab eval "window.testIcon = 'file://$out/icon.svg'; window.sample = $(cat Tests/PageChecks/row.json); 1" >/dev/null
  # The browser gives one command 30 s, and the checks take about that long. So they run on their own.
  ab eval "window.outcome = null; $(part_of_checks "$part").then(r => outcome = r, e => outcome = String(e)); 1" >/dev/null
  for _ in {1..150}; do
    sleep 2
    result=$(ab eval outcome 2>&1)
    [[ $result == null ]] || break
  done
  errors=$(ab errors 2>&1)
  echo "== $width $motion $part: $result $errors"
  # Anything but a plain count is a failure, also a browser that never answered.
  [[ $result =~ ^\"[0-9]+\ passed\"$ && -z $errors ]]
}

# Gives each job a process group, so it can be ended with its children.
set -m
for setup in "${setups[@]}"; do
  check "$setup" >"$out/${setup// /-}" &
  jobs+=($!)
done
set +m
failed=0
for index in "${!setups[@]}"; do
  wait "${jobs[$index]}" || failed=1
  cat "$out/${setups[$index]// /-}"
done
exit $failed
