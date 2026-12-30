#!/usr/bin/env bash
# Publish an Anton release: checksum the artifacts, create the tag + release,
# and upload everything as release assets.
#
# Each artifact is passed with the target OS it was built for. The target decides
# the published filename, so you can hand it build output under whatever name the
# toolchain produced:
#
#   ./scripts/publish-release.sh v1.0.1 \
#       --targetos linux-x86   ../anton/packaging/linux/dist/anton-linux-amd64.tar.gz \
#       --targetos macos-arm64 ../anton/packaging/macos/dist/Anton-arm64.dmg
#
# Platforms rarely finish building together — the Mac build can land hours after
# the Android one, and each toolchain runs on its own machine. `--add` puts a
# late artifact into a release that already exists, leaving the published assets
# untouched and reissuing SHA256SUMS so it covers old and new alike:
#
#   ./scripts/publish-release.sh --add v1.0.1 \
#       --targetos linux-x86 ../anton/packaging/linux/dist/anton-linux-amd64.tar.gz
#
# A dev build (vX.Y.Z-dev.N, plan/FEATURE-release-channels.md in the anton
# repo) is published with --prerelease, so `releases/latest` and the download
# site keep pointing at prod:
#
#   ./scripts/publish-release.sh --prerelease v1.0.2-dev.1 \
#       --targetos linux-x86 ../anton/packaging/linux/dist/anton-linux-amd64.tar.gz
#
# After every publish the build list (builds.json, an asset of the fixed
# pre-release `builds`) gains this build, keeps the newest ten dev builds, and
# the dev builds that fell off are deleted.
#
# Requires the `gh` CLI, authenticated with write access to this repo.
set -euo pipefail

REPO="saadhu-xyz/anton-releases"

# Target OS -> the filename the website links to via `latest/download/<name>`.
# These names are load-bearing; changing one breaks the site's download button.
target_asset() {
  case "$1" in
    android-arm64)  echo "anton-arm64.apk" ;;
    android-armv7)  echo "anton-armv7.apk" ;;
    android-x86_64) echo "anton-x86_64.apk" ;;
    android)     echo "anton.apk" ;;
    ios)         echo "anton.ipa" ;;
    macos-arm64) echo "Anton-arm64.dmg" ;;
    macos-intel) echo "Anton-x86_64.dmg" ;;
    linux-x86)   echo "anton-linux-amd64.tar.gz" ;;
    linux-arm64) echo "anton-linux-arm64.tar.gz" ;;
    linux-desktop-x86) echo "anton-desktop-linux-amd64.tar.gz" ;;
    *)           return 1 ;;
  esac
}

TARGETS="android-arm64 android-armv7 android-x86_64 android ios macos-arm64 macos-intel linux-x86 linux-arm64 linux-desktop-x86"

die() { echo "error: $*" >&2; exit 1; }

usage() {
  cat >&2 <<EOF
usage: $0 [--add] [--prerelease] <tag> [--notes-file <path>] --targetos <os> <file> [--targetos <os> <file>...]

  --add          upload into an existing release instead of creating one, for a
                 platform whose build finished later
  --prerelease   a dev build (tag vX.Y.Z-dev.N): published as a pre-release, so
                 it never becomes the latest release. Required for a dev tag,
                 refused for a prod one
  --notes-file   markdown to publish as the release body, above the
                 verification steps. Not accepted with --add: that release's
                 notes already exist

target os values:
  android-arm64 published as anton-arm64.apk (64-bit phones: nearly all of them)
  android-armv7 published as anton-armv7.apk (older 32-bit phones)
  android-x86_64
                published as anton-x86_64.apk (emulators and Chromebooks)
  android       published as anton.apk (every CPU type, for installs from before
                the split; carried forward once a prod release has shipped it)
  ios           published as anton.ipa
  macos-arm64   published as Anton-arm64.dmg
  macos-intel   published as Anton-x86_64.dmg
  linux-x86     published as anton-linux-amd64.tar.gz
  linux-arm64   published as anton-linux-arm64.tar.gz (64-bit ARM: a Raspberry Pi)
  linux-desktop-x86
                published as anton-desktop-linux-amd64.tar.gz (the desktop window)

examples:
  $0 v1.0.1 --targetos linux-x86 ../anton/packaging/linux/dist/anton-linux-amd64.tar.gz
  $0 --add v1.0.1 --targetos macos-arm64 ../anton/packaging/macos/dist/Anton-arm64.dmg
EOF
  exit 1
}

[[ $# -ge 1 ]] || usage
case "$1" in --help|-h) usage ;; esac

# Only accepted ahead of the tag. Later it would sit inside the `--targetos <os>
# <file>` triples, where a stray flag is a typo worth rejecting rather than a
# mode switch.
ADD=false
PRERELEASE=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --add)        ADD=true; shift ;;
    --prerelease) PRERELEASE=true; shift ;;
    *)            break ;;
  esac
done

[[ $# -ge 4 ]] || usage

TAG="$1"; shift
[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+ ]] || die "tag must look like v1.2.3 (got: $TAG)"

# A dev tag on a full release would become `latest`, and every prod install
# would be offered a dev build; a prod tag as a pre-release would never be
# offered at all. --add extends a release that already has its kind.
IS_DEV=false
[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+-dev\.[1-9][0-9]*$ ]] && IS_DEV=true
if ! $ADD; then
  if $IS_DEV && ! $PRERELEASE; then
    die "$TAG is a dev build's tag — publish it with --prerelease"
  fi
  if ! $IS_DEV && $PRERELEASE; then
    die "--prerelease is for dev builds (vX.Y.Z-dev.N), not $TAG"
  fi
fi

# Parse repeated `--targetos <os> <file>` triples.
OSES=(); FILES=(); ASSETS=()
NOTES_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)  usage ;;
    # The release body, written by whoever cut the release. Accepted among the
    # triples because that is where release.sh passes it, and consumed here so
    # the rest of the loop still sees only --targetos.
    --notes-file)
      [[ $# -ge 2 ]] || die "--notes-file needs a path"
      NOTES_FILE="$2"; shift 2
      [[ -f "$NOTES_FILE" ]] || die "not a file: $NOTES_FILE"
      [[ -s "$NOTES_FILE" ]] || die "empty notes file: $NOTES_FILE"
      continue ;;
    --targetos) ;;
    *)          die "expected --targetos, got '$1'" ;;
  esac

  [[ $# -ge 3 ]] || die "--targetos needs an os and a file path"
  os="$2"; file="$3"; shift 3

  asset=$(target_asset "$os") || die "unknown target os '$os'. One of: $TARGETS"

  [[ "$file" != --* ]] || die "--targetos $os needs a file path, got flag '$file'"
  [[ -f "$file" ]]     || die "not a file: $file"
  [[ -s "$file" ]]     || die "empty file: $file"

  for seen in ${OSES[@]+"${OSES[@]}"}; do
    [[ "$seen" == "$os" ]] && die "--targetos $os given twice — one file per target"
  done

  OSES+=("$os"); FILES+=("$file"); ASSETS+=("$asset")
done

[[ ${#FILES[@]} -gt 0 ]] || die "no artifacts given. Target os values: $TARGETS"

# A release's notes are written when it is cut. An --add arrives hours later
# with the same story behind it, and taking notes here would overwrite whatever
# the release says now, including edits made on GitHub since.
if $ADD && [[ -n "$NOTES_FILE" ]]; then
  die "--notes-file cannot be used with --add; edit the release's notes on GitHub"
fi

command -v gh >/dev/null || die "gh CLI not found — https://cli.github.com"
gh auth status >/dev/null 2>&1 || die "gh is not authenticated; run: gh auth login"

# sha256sum is GNU coreutils. Linux has it; macOS ships `shasum` instead and
# only recent builds carry a sha256sum at all, so pick whichever exists rather
# than assuming. Both write and verify the same "<hash>  <file>" format, so the
# SHA256SUMS produced here is checkable with either tool on either platform.
# Resolved before any work happens, so a missing tool fails immediately instead
# of after the artifacts are staged.
if command -v sha256sum >/dev/null 2>&1; then
  sha256() { sha256sum "$@"; }
elif command -v shasum >/dev/null 2>&1; then
  sha256() { shasum -a 256 "$@"; }
else
  die "need sha256sum or shasum to checksum the artifacts"
fi

if $ADD; then
  gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1 \
    || die "release $TAG does not exist — publish it first, without --add."

  # Adding is strictly additive. Replacing a file people may already have
  # downloaded is a deliberate act, not something that should happen as a side
  # effect of uploading a sibling platform.
  PUBLISHED=$(gh release view "$TAG" --repo "$REPO" --json assets --jq '.assets[].name')
  for asset in "${ASSETS[@]}"; do
    if grep -qxF "$asset" <<<"$PUBLISHED"; then
      die "release $TAG already publishes $asset — delete that asset first, or pick a new tag."
    fi
  done
else
  # Refuse to overwrite a published release by accident.
  if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
    die "release $TAG already exists. Delete it first, add to it with --add, or pick a new tag."
  fi
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Holds exactly what gets uploaded, so the upload can glob the directory. Working
# files stay in $TMP alongside it, never in here.
STAGE="$TMP/assets"
mkdir "$STAGE"

echo "Staging artifacts…"
for i in "${!FILES[@]}"; do
  cp "${FILES[$i]}" "$STAGE/${ASSETS[$i]}"
  printf '  %-17s %-32s %s\n' \
    "${OSES[$i]}" "${ASSETS[$i]}" "$(du -h "${FILES[$i]}" | cut -f1)"
done

echo "Computing checksums…"
# SHA256SUMS must name every asset in the release, not just the ones uploaded in
# this run, or `-c` stops covering the platforms published earlier. Under --add
# the existing file is the starting point: this script wrote it, so its lines are
# already in the right format under the published asset names.
PREVIOUS="$TMP/published.sums"
: > "$PREVIOUS"
if $ADD; then
  # Whether the file is there is decided from the asset list already fetched, not
  # from the exit status of the download. A network or auth failure would
  # otherwise be indistinguishable from "this release has no SHA256SUMS", and the
  # run would quietly publish a checksum file listing only the new artifact —
  # dropping every platform released earlier.
  if grep -qxF SHA256SUMS <<<"$PUBLISHED"; then
    gh release download "$TAG" --repo "$REPO" --pattern SHA256SUMS --dir "$TMP" \
      || die "could not download the published SHA256SUMS for $TAG"
    mv "$TMP/SHA256SUMS" "$PREVIOUS"
  else
    echo "  no published SHA256SUMS to extend — writing a fresh one"
  fi
fi

# Hashed from inside $STAGE so the file column is a bare asset name, and written
# outside it so the output can never list itself. The `./` prefix guards a
# filename that begins with a dash; sed strips it back off so the published
# SHA256SUMS names the assets plainly. Matched after the two-space separator,
# never anchored to the line start — each line begins with the hash, so `^\./`
# matches nothing and the prefix ships to users. Not `sed -i` either: BSD sed
# (macOS) reads the expression as a backup suffix and fails with "invalid
# command code", aborting under `set -e` after staging but before any upload.
( cd "$STAGE" && sha256 ./* > "$TMP/staged.sums" )
sed 's|  \./|  |' "$TMP/staged.sums" > "$TMP/staged.clean"

# Drop any published line naming a file being uploaded now, so the merge cannot
# emit two lines for one asset. The guard above already rejects re-uploading a
# published asset; this covers repairing a release whose asset was deleted by
# hand while its checksum line stayed behind. A leading `./` is normalised away
# first, so a line written by an older version of this script is still matched.
# Asset names never contain spaces, which is what makes the membership test safe.
awk -v staged=" ${ASSETS[*]} " '
  { name = $2; sub(/^\.\//, "", name)
    if (index(staged, " " name " ") == 0) print }
' "$PREVIOUS" > "$TMP/previous.kept"

sort -k2 "$TMP/previous.kept" "$TMP/staged.clean" > "$STAGE/SHA256SUMS"
cat "$STAGE/SHA256SUMS"

# ---------------------------------------------------------------------------
# latest.json — the manifest the in-app updater reads
# ---------------------------------------------------------------------------
#
# Generated by the anton repo, because that is where the artifact-name mapping
# and the version rules live; duplicating them here would give them two places
# to drift apart. ANTON_REPO_ROOT points at that checkout — release.sh sets it,
# and it defaults to the sibling directory for a hand-run publish.
#
# Skipped with a warning rather than failing the run if the generator is not
# reachable: a release that ships artifacts but no manifest is recoverable (the
# updater reports "no manifest available" and nothing breaks), while a release
# that dies partway through upload is not.
ANTON_REPO_ROOT="${ANTON_REPO_ROOT:-$(cd "$(dirname "$0")/../../anton" 2>/dev/null && pwd || true)}"
MANIFEST_GEN="$ANTON_REPO_ROOT/packaging/make-release-manifest.sh"

if [[ -x "$MANIFEST_GEN" ]]; then
  echo "Generating latest.json…"

  MANIFEST_ARGS=(--tag "$TAG" --assets "$STAGE" --out "$STAGE/latest.json"
                 --notes-url "https://github.com/$REPO/releases/tag/$TAG")

  # The manifest is always extended, never replaced: platforms this run did not
  # rebuild keep the version and digest they were last published with. Without
  # that, a release publishing one platform would drop every other one from the
  # manifest, and the updater treats an absent platform as "nothing to report"
  # — so those hosts would silently believe they were up to date forever.
  #
  # Where the previous manifest comes from differs by mode:
  #
  #   --add   this same release, which already carries one. Same carry-forward
  #           as SHA256SUMS above, and decided the same way — from the asset
  #           list already fetched, so a download failure cannot masquerade as
  #           "there was no manifest" and silently drop every other platform.
  #
  #   fresh   the release that is currently `latest`, i.e. the manifest clients
  #           are being served right now. Read through the same `releases/latest`
  #           view the updater uses, so what gets carried forward is exactly what
  #           is currently authoritative rather than whatever sorted newest.
  if $ADD; then
    if grep -qxF latest.json <<<"$PUBLISHED"; then
      if gh release download "$TAG" --repo "$REPO" --pattern latest.json --dir "$TMP"; then
        MANIFEST_ARGS+=(--previous "$TMP/latest.json")
      else
        die "could not download the published latest.json for $TAG"
      fi
    fi
  else
    PREV_TAG="$(gh api "repos/$REPO/releases/latest" --jq .tag_name 2>/dev/null || true)"
    if [[ -n "$PREV_TAG" ]]; then
      if gh release download "$PREV_TAG" --repo "$REPO" --pattern latest.json --dir "$TMP" 2>/dev/null; then
        echo "  carrying forward platforms from $PREV_TAG"
        MANIFEST_ARGS+=(--previous "$TMP/latest.json")
      else
        # Not fatal: the first release after the manifest format was introduced
        # legitimately has no predecessor to carry forward from. Loud, because
        # every other time it means a platform is about to vanish.
        echo "WARNING: $PREV_TAG publishes no latest.json — platforms it shipped" >&2
        echo "         will be absent from this manifest, and hosts running them" >&2
        echo "         will report themselves up to date. Re-add with --add." >&2
      fi
    fi
  fi

  "$MANIFEST_GEN" "${MANIFEST_ARGS[@]}"
else
  echo "WARNING: $MANIFEST_GEN not found — publishing without latest.json." >&2
  echo "         In-app updates will report 'no release manifest available'." >&2
  echo "         Set ANTON_REPO_ROOT to your anton checkout and re-run with --add." >&2
fi

# latest.json goes up last, and only once the artifacts it names are confirmed
# to be on the release.
#
# It is the announcement: every updater reads it to decide what to download, so
# publishing it alongside the artifacts means a partial upload advertises files
# that are not there. v1.3.0 shipped exactly that — the manifest and SHA256SUMS
# landed, both DMGs did not, and every Mac was then offered an update whose
# download 404'd. The nine bytes it received were the string "Not Found".
#
# Holding it back makes a failed upload safe instead. A new release that never
# gets its manifest answers 404 at /releases/latest/download/latest.json, which
# updaters already report as "could not check for updates" and act on by doing
# nothing; under --add the previous manifest simply stays authoritative. Both
# leave every client working against artifacts that exist.
MANIFEST_STAGED="$STAGE/latest.json"
ARTIFACTS=()
for f in "$STAGE"/*; do
  [[ "$f" == "$MANIFEST_STAGED" ]] && continue
  ARTIFACTS+=("$f")
done
[[ ${#ARTIFACTS[@]} -gt 0 ]] || die "nothing staged to upload"

# Checks the outcome rather than the exit code. gh does report a failed upload,
# but the release is equally broken by anything else that gets the manifest up
# without its artifacts, so the question worth asking is whether the files are
# actually there — at the size they were staged at, since a truncated upload is
# the failure that looks most like success.
verify_uploaded() {
  local listing="$TMP/assets-after.json" f name want got bad=0
  gh release view "$TAG" --repo "$REPO" --json assets > "$listing" \
    || die "uploaded to $TAG, but could not list its assets to verify them"
  for f in "${ARTIFACTS[@]}"; do
    name="$(basename "$f")"
    want="$(wc -c <"$f" | tr -d ' ')"
    got="$(gh release view "$TAG" --repo "$REPO" --json assets \
             --jq ".assets[] | select(.name==\"$name\") | .size" 2>/dev/null || true)"
    if [[ -z "$got" ]]; then
      echo "  missing from the release: $name" >&2
      bad=1
    elif [[ "$got" != "$want" ]]; then
      echo "  wrong size: $name is $got bytes on the release, $want locally" >&2
      bad=1
    fi
  done
  if [[ "$bad" -ne 0 ]]; then
    die "$TAG is missing artifacts, so latest.json was not published and no client will be offered this release.
Re-run the same command, or upload the missing files by hand:
  gh release upload $TAG --repo $REPO --clobber ${ARTIFACTS[*]}"
  fi
}

# Braced deliberately: macOS ships bash 3.2, which absorbs the leading byte of
# the following multibyte character into the variable name — `$TAG…` parses as
# an unset `${TAG\xe2\x80\xa6}` and aborts under `set -u`, after the artifacts
# are staged and checksummed but before the release is created. Newer bash on
# Linux stops at the non-identifier byte, which is why this only bites on a Mac.
if $ADD; then
  echo "Uploading to ${TAG}…"
  # --clobber is here for SHA256SUMS, which is replaced every time. The artifacts
  # were checked against the published asset list above, so none of them can be
  # silently overwriting anything.
  gh release upload "$TAG" --repo "$REPO" --clobber "${ARTIFACTS[@]}"
else
  echo "Creating release ${TAG}…"
  # What the release says: the notes written for it, when any were, above the
  # verification steps every release carries. Without notes the body is what it
  # always was, so a release cut by hand still reads correctly.
  BODY="$(mktemp)"
  # Replaces the trap above, so it removes both.
  trap 'rm -rf "$TMP" "$BODY"' EXIT
  {
    if $IS_DEV; then
      printf 'A dev build. Installs that take dev builds are offered it; the\n'
      printf 'download site and every other install keep the newest prod release.\n\n'
    fi
    if [[ -n "$NOTES_FILE" ]]; then
      cat "$NOTES_FILE"
      printf '\n---\n\n'
    else
      printf 'Anton %s\n\n' "$TAG"
    fi
    cat <<EOF
Verify downloads against \`SHA256SUMS\`:

    sha256sum -c SHA256SUMS --ignore-missing     # Linux
    shasum -a 256 -c SHA256SUMS --ignore-missing # macOS

macOS builds are unsigned — see the README for the Gatekeeper steps.
EOF
  } >"$BODY"
  KIND_ARGS=()
  if $PRERELEASE; then KIND_ARGS=(--prerelease --latest=false); fi
  gh release create "$TAG" \
    --repo "$REPO" \
    --title "Anton $TAG" \
    --notes-file "$BODY" \
    ${KIND_ARGS[@]+"${KIND_ARGS[@]}"} \
    "${ARTIFACTS[@]}"
fi

echo "Verifying ${TAG}'s artifacts…"
verify_uploaded

if [[ -f "$MANIFEST_STAGED" ]]; then
  echo "Publishing latest.json…"
  gh release upload "$TAG" --repo "$REPO" --clobber "$MANIFEST_STAGED"
fi

# ---------------------------------------------------------------------------
# builds.json — the list updaters read to move between builds
# ---------------------------------------------------------------------------
#
# After latest.json, because the list names this release's artifacts and they
# are only certain to be there now. Not fatal: the release itself is published
# and correct, and an install that cannot find itself in the list still gets
# today's behaviour from latest.json. scripts/rebuild-build-list.sh redoes it.
BUILDS_TAG="builds"
LIST_GEN="$ANTON_REPO_ROOT/packaging/make-build-list.sh"

update_build_list() {
  [[ -f "$MANIFEST_STAGED" ]] || { echo "  no latest.json was made, so there is nothing to list" >&2; return 1; }
  [[ -x "$LIST_GEN" ]] || { echo "  $LIST_GEN not found" >&2; return 1; }

  local have
  if ! have="$(gh release view "$BUILDS_TAG" --repo "$REPO" --json assets --jq '.assets[].name' 2>/dev/null)"; then
    # A pre-release, so it is never `latest`: release.sh and the updaters find
    # the newest prod release through that alias.
    gh release create "$BUILDS_TAG" --repo "$REPO" --prerelease --latest=false \
      --title "Build list" \
      --notes "builds.json: every prod build and the newest ten dev builds, for the updaters. Rewritten by every publish; not a release of Anton." \
      || return 1
    have=""
  fi

  # Decided from the asset list, as for SHA256SUMS: a failed download must not
  # read as "no list yet", or this publish would replace every build with one.
  mkdir -p "$TMP/builds-current"
  if grep -qxF builds.json <<<"$have"; then
    gh release download "$BUILDS_TAG" --repo "$REPO" --pattern builds.json --dir "$TMP/builds-current" \
      || return 1
  else
    # The first list: built from every release, this one included now that its
    # latest.json is up, so the prod releases before it are listed too.
    echo "  no build list yet — building it from every published release"
    ANTON_REPO_ROOT="$ANTON_REPO_ROOT" "$(dirname "$0")/rebuild-build-list.sh" --publish
    return
  fi

  mkdir -p "$TMP/builds-next"
  "$LIST_GEN" --manifest "$MANIFEST_STAGED" --list "$TMP/builds-current/builds.json" \
    --pruned "$TMP/builds-pruned" --out "$TMP/builds-next/builds.json" || return 1
  gh release upload "$BUILDS_TAG" --repo "$REPO" --clobber "$TMP/builds-next/builds.json" || return 1

  # Only ever dev builds: the pattern is checked again here, so a list that
  # somehow named a prod tag cannot delete one.
  local t
  while IFS= read -r t; do
    [[ "$t" =~ ^v[0-9]+\.[0-9]+\.[0-9]+-dev\.[1-9][0-9]*$ ]] || continue
    echo "  deleting $t, the oldest dev build past the ten kept"
    gh release delete "$t" --repo "$REPO" --cleanup-tag --yes \
      || echo "  could not delete $t — delete it by hand: gh release delete $t --repo $REPO --cleanup-tag" >&2
  done < "$TMP/builds-pruned"
  return 0
}

echo "Updating the build list…"
if ! update_build_list; then
  echo "WARNING: the build list was not updated, so pickers will not show ${TAG}." >&2
  echo "         Redo it: ANTON_REPO_ROOT=$ANTON_REPO_ROOT ./scripts/rebuild-build-list.sh --publish" >&2
fi

echo
echo "Done: https://github.com/$REPO/releases/tag/$TAG"
if $IS_DEV; then
  echo "A dev build: 'latest' and the website still point at the newest prod release."
else
  echo "The website's 'latest' links now resolve to this release."
fi
