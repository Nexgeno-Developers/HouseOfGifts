#!/bin/bash
# Compare a downloaded copy of production (public_html) against the commit
# production was deployed from, and record the result as a git branch.
#
#   bash cicd/compare-prod.sh <path-to-prod-folder> [base-commit]
#
# base-commit defaults to the HEAD of <prod>/.git if the download includes it,
# otherwise to 977f3ba (HEAD shown in cPanel Git Version Control).
#
# Result: branch `prod-snapshot` = base-commit + every hand edit found on prod.
# Nothing in your working tree or current branch is touched.
set -euo pipefail

PROD="${1:?Usage: bash cicd/compare-prod.sh <path-to-prod-folder> [base-commit]}"
PROD="$(cd "$PROD" && pwd)"
REPO="$(git rev-parse --show-toplevel)"
GIT_DIR_ABS="$(cd "$REPO" && cd "$(git rev-parse --git-dir)" && pwd)"

if [ -n "${2:-}" ]; then
  BASE="$2"
elif [ -f "$PROD/.git/HEAD" ]; then
  BASE="$(git --git-dir="$PROD/.git" rev-parse HEAD)"
  echo "Using prod's own .git HEAD: $BASE"
else
  BASE="977f3ba"
fi
BASE="$(git -C "$REPO" rev-parse --verify "$BASE^{commit}")"

test -f "$PROD/index.php" || { echo "No index.php in $PROD - is this public_html?"; exit 1; }

# Server-only noise that must never become part of the codebase
EXTRA_EXCLUDES="$(mktemp)"
cat > "$EXTRA_EXCLUDES" <<'EOF'
/cgi-bin/
/.well-known/
/.cpanel.yml
error_log
*.log
/application/logs/
/application/cache/
/temp/
/media/
/backups/
/.git/
EOF

TMP_INDEX="$(mktemp)"
rm -f "$TMP_INDEX"
trap 'rm -f "$TMP_INDEX" "$EXTRA_EXCLUDES"' EXIT

export GIT_INDEX_FILE="$TMP_INDEX"
G() { git --git-dir="$GIT_DIR_ABS" --work-tree="$PROD" -c core.autocrlf=false -c core.excludesFile="$EXTRA_EXCLUDES" "$@"; }

echo "Reading prod files (this can take a minute)..."
G read-tree "$BASE"
( cd "$PROD" && G add -A . )

# Files that differ only by CRLF/trailing spaces (FTP/zip artefacts) are kept
# at the base version so the snapshot carries real edits only.
REAL=""; EOL_ONLY=""
while IFS=$'\t' read -r status path; do
  [ -z "$status" ] && continue
  if [ "$status" = "M" ] && G diff --cached --quiet --ignore-cr-at-eol --ignore-space-at-eol "$BASE" -- "$path"; then
    EOL_ONLY+="$path"$'\n'
    G reset -q "$BASE" -- "$path"
  else
    REAL+="$status	$path"$'\n'
  fi
done <<< "$(G diff --cached --name-status "$BASE")"

TREE="$(G write-tree)"
SNAP="$(G commit-tree "$TREE" -p "$BASE" -m "Snapshot of production public_html ($(date +%Y-%m-%d))")"
unset GIT_INDEX_FILE
git -C "$REPO" branch -f prod-snapshot "$SNAP" >/dev/null

echo
echo "Base (deployed commit): $(git -C "$REPO" log -1 --oneline "$BASE")"
echo "Branch prod-snapshot  : $SNAP"
echo

if [ -z "$REAL" ]; then
  echo "Production matches $BASE (ignoring line endings). Nothing to sync."
  exit 0
fi

echo "=== Real changes on production (M=modified, A=added on prod, D=missing on prod) ==="
printf '%s' "$REAL"
if [ -n "$EOL_ONLY" ]; then
  echo
  echo "=== Line-ending/whitespace-only differences (left out of prod-snapshot) ==="
  printf '%s' "$EOL_ONLY"
fi

SUSPECT="$(printf '%s' "$REAL" | awk -F'\t' '$1=="A" && $2 ~ /\.(php|phtml|phar)$/ {print $2}')"
if [ -n "$SUSPECT" ]; then
  echo
  echo "!!! PHP files that exist only on prod - check each one is legitimate (not a web shell):"
  echo "$SUSPECT"
fi

cat <<EOF

Next steps:
  git diff $BASE prod-snapshot -- <file>          # inspect one change
  git difftool -d $BASE prod-snapshot             # side-by-side (WinMerge)
  git checkout -b chore/sync-prod-hotfixes main
  git merge prod-snapshot                         # brings hotfixes on top of current main
EOF
