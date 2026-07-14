#!/usr/bin/env bash
# Installer for awsf - sources awsf.zsh from your ~/.zshrc.
set -euo pipefail

NAME="awsf"
SRC_FILE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/${NAME}.zsh"

# bin:brew-package pairs
DEPS=("aws:awscli" "fzf:fzf" "jq:jq" "bat:bat")

echo "==> Installing ${NAME}"

missing_brew=()
for pair in "${DEPS[@]}"; do
  bin="${pair%%:*}"; pkg="${pair##*:}"
  if ! command -v "$bin" >/dev/null 2>&1; then
    echo "!! missing: $bin"
    missing_brew+=("$pkg")
  fi
done
if [ ${#missing_brew[@]} -gt 0 ]; then
  echo "   install (macOS): brew install ${missing_brew[*]}"
  echo "   awscli install docs: https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html"
fi

RC="${ZDOTDIR:-$HOME}/.zshrc"
MARK_BEGIN="# >>> ${NAME} >>>"
MARK_END="# <<< ${NAME} <<<"

if grep -qF "$MARK_BEGIN" "$RC" 2>/dev/null; then
  echo "==> already sourced in $RC"
else
  {
    echo ""
    echo "$MARK_BEGIN"
    echo "source \"$SRC_FILE\""
    echo "$MARK_END"
  } >> "$RC"
  echo "==> added source line to $RC"
fi

echo "==> done. run:  source \"$RC\"   (or open a new shell)"
