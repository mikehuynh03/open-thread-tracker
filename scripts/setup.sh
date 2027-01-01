#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
[[ -t 0 ]] || exit 0

offer() {
  local answer
  printf '%s [y/N] ' "$1"
  shift
  if read -r answer && [[ $answer == [yY] || $answer == [yY][eE][sS] ]]; then
    "$@" || echo "Setup failed. Retry with $*" >&2
  fi
}

echo "Optional integrations. Press Return to skip each one."
if command -v codex >/dev/null; then
  echo "Codex detected. Tracking needs no plugin. For replies in Orca, include session-id in Codex's status line."
fi
if command -v opencode >/dev/null; then
  echo "OpenCode detected. Tracking needs no plugin."
fi
if command -v gemini >/dev/null; then
  echo "Gemini CLI detected. Tracking needs no plugin."
fi
if command -v claude >/dev/null; then
  offer "Enable Claude Code replies in terminals with the local plugin?" bash scripts/connect-answers.sh claude
fi
if [[ $OSTYPE == darwin* ]]; then
  if command -v t3 >/dev/null; then
    offer "Enable Claude and Codex replies in T3 Code? This grants local orchestration read and operate access for one year." bash scripts/connect-answers.sh t3
  fi
  for name in "Visual Studio Code" "Visual Studio Code - Insiders" Cursor Kiro "Antigravity IDE" Antigravity Windsurf VSCodium; do
    for folder in /Applications "$HOME/Applications"; do
      app="$folder/$name.app"
      if [[ -f "$app/Contents/Resources/app/product.json" ]]; then
        offer "Connect $name for terminal selection and resume?" bash scripts/connect-editor.sh "$app"
        break
      fi
    done
  done
else
  for editor in code code-insiders cursor kiro antigravity-ide antigravity windsurf codium; do
    if command -v "$editor" >/dev/null; then
      offer "Connect $editor for terminal selection and resume?" node scripts/connect-editor.mjs "$editor"
    fi
  done
fi
