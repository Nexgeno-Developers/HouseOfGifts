#!/bin/bash
# Copies the checked-out repo into public_html.
# Run from the repo root. Used by both .cpanel.yml (cPanel "Deploy HEAD Commit")
# and .github/workflows/deploy.yml (automatic deploy on merge to main).
#
#   bash cicd/deploy.sh           deploy
#   bash cicd/deploy.sh --check   dry run: list live files that differ from this
#                                 commit (hand edits on the server). Exit 1 if any.
set -euo pipefail

DEPLOYPATH=/home2/hognexgeno/public_html/

# Safety check: stop if the target isn't the live site
test -f "${DEPLOYPATH}index.php"

EXCLUDES=(
  --exclude '/.git*'
  --exclude '/.github/'
  --exclude '/.cpanel.yml'
  --exclude '/.agents/'
  --exclude '/cicd/'
  --exclude '/application/config/app-config.php'
  --exclude '/application/vendor/'
  --exclude '/.htaccess*'
  --exclude '/uploads/'
  --exclude '/modules/*/uploads/'
  --exclude '/media/'
  --exclude '/temp/'
  --exclude '/ci_sessions/'
  --exclude '/application/cache/'
  --exclude '/application/logs/'
)

if [ "${1:-}" = "--check" ]; then
  # Compare file contents only; list files that would be overwritten.
  DRIFT=$(/bin/rsync -rlc --dry-run --no-t --omit-dir-times --itemize-changes \
    "${EXCLUDES[@]}" ./ "$DEPLOYPATH" | grep -E '^>f' | cut -c13- || true)
  if [ -n "$DRIFT" ]; then
    echo "Live files edited on the server (differ from $(git rev-parse --short HEAD)):"
    echo "$DRIFT"
    exit 1
  fi
  echo "No server-side edits found."
  exit 0
fi

/bin/rsync -a --no-p --no-g --no-o --chmod=D755,F644 \
  "${EXCLUDES[@]}" \
  --itemize-changes \
  ./ "$DEPLOYPATH"

find "${DEPLOYPATH}application/cache/" -type f ! -name 'index.html' ! -name '.htaccess' -delete 2>/dev/null || true

echo "Deployed $(git log -1 --oneline 2>/dev/null || echo 'commit')"
