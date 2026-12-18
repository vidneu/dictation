#!/bin/bash
# Used by the app's updater: fetch a tag, build it into a staging folder and sign it.
#
#   scripts/update.sh <tag>      (run from the source checkout; background priority is set by the app)
#
# All output (compiler log included) goes to stdout/stderr and is shown to the user if the update
# fails. On success the last line is APP_PATH=<path to the signed .app>.
# The whole script lives in one function: git checkout rewrites this file mid-run.
main() {
  set -euo pipefail
  local tag="${1:?usage: update.sh <tag>}"
  local root
  root="$(cd "$(dirname "$0")/.." && pwd)"
  local support="${DICTATION_SUPPORT_DIR:-$HOME/Library/Application Support/Dictation}"
  local staging="$support/Staging.noindex/$tag"   # .noindex: not listed by Spotlight

  cd "$root"
  echo "== git fetch"
  git fetch --tags --force origin
  echo "== checkout $tag"
  git -c advice.detachedHead=false checkout --force "$tag"

  rm -rf "$staging"
  mkdir -p "$staging"
  echo "== build $tag"
  OUT_DIR="$staging" bash "$root/scripts/build-app.sh" "$tag"
}
main "$@"
exit $?
