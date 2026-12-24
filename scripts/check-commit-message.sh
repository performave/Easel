#!/bin/bash
# Checks a commit's first line against Conventional Commits 1.0.0. See CONTRIBUTING.md.
#
#   scripts/check-commit-message.sh "feat(inbox): say who a reply goes to"
set -euo pipefail
subject=$1
case "$subject" in "Merge "*|"Revert \""*|"fixup! "*|"squash! "*) exit 0 ;; esac
pattern='^(feat|fix|perf|refactor|test|docs|style|build|ci|chore|revert)(\([a-z0-9-]+\))?!?: [^ ].*$'
if ! [[ "$subject" =~ $pattern ]]; then
  echo "Not a conventional commit: $subject" >&2
  echo "It should look like: feat(calendar): show events from your groups" >&2
  echo "CONTRIBUTING.md lists the types." >&2
  exit 1
fi
