#!/usr/bin/env bash
# Rebuild builds.json from the releases themselves: every prod release and the
# newest ten dev builds, each as its own latest.json.
#
#   ./scripts/rebuild-build-list.sh             # print the list, change nothing
#   ./scripts/rebuild-build-list.sh --publish   # upload it to the `builds`
#                                               # release, and delete the dev
#                                               # builds past the ten kept
#
# For the first list, when every existing release predates it, and to recover
# when publish-release.sh could not update it. A release without a latest.json
# is skipped and named.
#
# Needs gh (read access is enough without --publish), jq, and the anton repo
# for make-build-list.sh: ANTON_REPO_ROOT, default ../anton.
set -euo pipefail

REPO="saadhu-xyz/anton-releases"
BUILDS_TAG="builds"
PUBLISH=false

case "${1:-}" in
  "")        ;;
  --publish) PUBLISH=true ;;
  -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *)         echo "unknown flag: $1" >&2; exit 2 ;;
esac

die() { echo "error: $*" >&2; exit 1; }

ANTON_REPO_ROOT="${ANTON_REPO_ROOT:-$(cd "$(dirname "$0")/../../anton" 2>/dev/null && pwd || true)}"
LIST_GEN="$ANTON_REPO_ROOT/packaging/make-build-list.sh"
[[ -x "$LIST_GEN" ]] || die "$LIST_GEN not found — set ANTON_REPO_ROOT to your anton checkout"
command -v gh >/dev/null || die "gh CLI not found"
command -v jq >/dev/null || die "jq is required"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Oldest first, so each build goes in ahead of the ones before it, as it did
# when it was published.
gh release list --repo "$REPO" --limit 1000 --json tagName,createdAt \
  --jq 'sort_by(.createdAt) | .[].tagName' > "$TMP/tags"

LIST="$TMP/builds.json"
: > "$TMP/pruned"
while IFS= read -r tag; do
  [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-dev\.[1-9][0-9]*)?$ ]] || continue
  mkdir -p "$TMP/$tag"
  if ! gh release download "$tag" --repo "$REPO" --pattern latest.json --dir "$TMP/$tag" 2>/dev/null; then
    echo "  $tag has no latest.json; left out" >&2
    continue
  fi
  "$LIST_GEN" --manifest "$TMP/$tag/latest.json" --list "$LIST" \
    --pruned "$TMP/pruned-one" --out "$LIST.next"
  mv "$LIST.next" "$LIST"
  cat "$TMP/pruned-one" >> "$TMP/pruned"
done < "$TMP/tags"

[[ -f "$LIST" ]] || die "no release has a latest.json"

if ! $PUBLISH; then
  jq . "$LIST"
  echo "prod: $(jq '.prod | length' "$LIST"), dev: $(jq '.dev | length' "$LIST")" >&2
  if [[ -s "$TMP/pruned" ]]; then
    echo "--publish would delete these dev builds: $(tr '\n' ' ' < "$TMP/pruned")" >&2
  fi
  exit 0
fi

if ! gh release view "$BUILDS_TAG" --repo "$REPO" >/dev/null 2>&1; then
  gh release create "$BUILDS_TAG" --repo "$REPO" --prerelease --latest=false \
    --title "Build list" \
    --notes "builds.json: every prod build and the newest ten dev builds, for the updaters. Rewritten by every publish; not a release of Anton."
fi
gh release upload "$BUILDS_TAG" --repo "$REPO" --clobber "$LIST"
echo "uploaded builds.json: prod $(jq '.prod | length' "$LIST"), dev $(jq '.dev | length' "$LIST")"

while IFS= read -r t; do
  [[ "$t" =~ ^v[0-9]+\.[0-9]+\.[0-9]+-dev\.[1-9][0-9]*$ ]] || continue
  echo "deleting $t, past the ten dev builds kept"
  gh release delete "$t" --repo "$REPO" --cleanup-tag --yes
done < "$TMP/pruned"
