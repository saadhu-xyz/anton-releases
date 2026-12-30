# Anton — releases

Public download host for [Anton](https://github.com/saadhu-xyz/anton), a personal
developer-productivity platform driven from a Flutter app.

**This repo contains no source code.** It exists so the downloads on the Anton site
resolve for anyone, without making the application repository public. Everything
ships as **release assets** — nothing binary is committed to git, so cloning this
repo stays instant no matter how many builds accumulate.

## Technical disclosures

[Driving a terminal AI coding agent from a phone](disclosures/2026-11-anton-agent-techniques.md)
(November 2026): a defensive publication of the techniques behind Anton, published
as prior art and free for anyone to use.

## Downloads

Always-current links (they follow whatever the newest release is):

| Platform | Link |
|---|---|
| Android | [the download page](https://anton.saadhu.xyz/#download), which has the right file for your phone |
| macOS · Apple Silicon | [`Anton-arm64.dmg`](https://github.com/saadhu-xyz/anton-releases/releases/latest/download/Anton-arm64.dmg) |
| macOS · Intel | [`Anton-x86_64.dmg`](https://github.com/saadhu-xyz/anton-releases/releases/latest/download/Anton-x86_64.dmg) |
| Linux · x86-64 | [`anton-linux-amd64.tar.gz`](https://github.com/saadhu-xyz/anton-releases/releases/latest/download/anton-linux-amd64.tar.gz) |
| Linux · 64-bit ARM (Raspberry Pi) | [`anton-linux-arm64.tar.gz`](https://github.com/saadhu-xyz/anton-releases/releases/latest/download/anton-linux-arm64.tar.gz) |

To pin a specific version, swap `latest/download` for `download/<tag>` — e.g.
`.../releases/download/v1.0.0/Anton-arm64.dmg`.

Every release ships a `SHA256SUMS` asset. Verify before installing:

```sh
curl -LO https://github.com/saadhu-xyz/anton-releases/releases/latest/download/anton-linux-amd64.tar.gz
curl -LO https://github.com/saadhu-xyz/anton-releases/releases/latest/download/SHA256SUMS
sha256sum -c SHA256SUMS --ignore-missing
```

## Installing

### Android

Sideload the APK. You'll need "install unknown apps" enabled for whichever app
opens the download.

### macOS

The DMGs are **unsigned** — there's no Apple Developer signature or notarization.
On a Mac that didn't build it, Gatekeeper blocks first launch, usually with the
misleading **"Anton is damaged and can't be opened"** on Apple Silicon. Nothing is
damaged.

Open the DMG and double-click `Install Anton.command`, which handles it. Or do it
by hand:

```sh
xattr -cr /Applications/Anton.app
codesign --force --deep --sign - /Applications/Anton.app
open /Applications/Anton.app
```

The quarantine flag that triggers this is attached by browsers, Mail, Messages and
AirDrop — so copying the app between Macs is exactly when it bites. Transfer via
`scp`, `rsync`, `curl` or a USB drive copied in Terminal and no flag is set.

Match the DMG to your chip: `uname -m` → `arm64` or `x86_64`.

### Linux

Extract the tarball and install the three binaries:

```sh
tar xzf anton-linux-amd64.tar.gz
sudo install anton anton-ticketing anton-impl-server /usr/local/bin/
```

On a Linux desktop, `anton-desktop-linux-amd64.tar.gz` adds a window that shows
the server on the same machine, with an app-menu entry. It is a separate
download so a headless server never carries it. It needs WebKitGTK 4.1 and GTK 3:

```sh
tar xzf anton-desktop-linux-amd64.tar.gz
anton-desktop-linux-amd64/install-anton-desktop.sh
```

It is only rebuilt when the window changes, so it is often in an older release
than the server; `latest.json` names the release that holds it.

## Publishing a release

From a checkout of this repo, pass each artifact with the target OS it was built
for. The target decides the published filename, so build output can be handed
over under whatever name the toolchain produced:

```sh
./scripts/publish-release.sh v1.0.1 \
  --targetos android-arm64  ../anton/packaging/android/dist/anton-arm64.apk \
  --targetos android-armv7  ../anton/packaging/android/dist/anton-armv7.apk \
  --targetos android-x86_64 ../anton/packaging/android/dist/anton-x86_64.apk \
  --targetos android     ../anton/packaging/android/dist/anton.apk \
  --targetos macos-arm64 ../anton/packaging/macos/dist/Anton-arm64.dmg \
  --targetos macos-intel ../anton/packaging/macos/dist/Anton-x86_64.dmg
```

| `--targetos` | Published as |
|---|---|
| `android-arm64` | `anton-arm64.apk` |
| `android-armv7` | `anton-armv7.apk` |
| `android-x86_64` | `anton-x86_64.apk` |
| `android` | `anton.apk`, which runs on any CPU: only for installs from before the split |
| `ios` | `anton.ipa` |
| `macos-arm64` | `Anton-arm64.dmg` |
| `macos-intel` | `Anton-x86_64.dmg` |
| `linux-x86` | `anton-linux-amd64.tar.gz` |
| `linux-arm64` | `anton-linux-arm64.tar.gz` |
| `linux-desktop-x86` | `anton-desktop-linux-amd64.tar.gz` |

`android` is needed until a prod release has shipped it together with the three
split ones; after that, leave it out and it carries forward.

Include only the targets you built — a release with just the Android ones is
fine, and the other `latest/download` links keep pointing at whichever earlier
release last published them.

### Adding a platform to a release

Builds finish on different machines at different times; the Mac DMGs can be
hours behind the APK. Pass `--add` to upload into a release that already exists:

```sh
./scripts/publish-release.sh --add v1.0.1 \
  --targetos android-arm64  ../anton/packaging/android/dist/anton-arm64.apk \
  --targetos android-armv7  ../anton/packaging/android/dist/anton-armv7.apk \
  --targetos android-x86_64 ../anton/packaging/android/dist/anton-x86_64.apk \
  --targetos android     ../anton/packaging/android/dist/anton.apk
```

`SHA256SUMS` is reissued to cover the new file *and* everything already
published, so verification keeps working for every platform in the release.

The script refuses to clobber an existing tag, rejects a platform given twice,
and — under `--add` — refuses to replace an asset that is already published.
Swapping out a file people may already have downloaded stays a deliberate act:
delete that asset by hand first, then re-add it.

Requires the `gh` CLI, authenticated as an account with write access here.
