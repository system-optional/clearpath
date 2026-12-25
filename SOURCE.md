# ClearPath

ClearPath is a free, open-source desktop and Android web browser for the Web3 naming systems (`.sns`, `.eth`, ArNS,
Unstoppable) and verified IPFS / Arweave content, with Web2 sites opened in their own place. It is a set of
changes on top of [Brave](https://github.com/brave/brave-core) (`brave-core`), which is itself built on Chromium.
ClearPath ships no telemetry, no Brave services, no ads and no wallet of its own.

Downloads are direct: GitHub Releases and the ClearPath download site (also reachable as `clearpath.sns`). There are
no app-store builds and no paid code-signing (no Apple Developer ID, no Windows Authenticode): every package is
verified by ClearPath's own signed update metadata instead.

## What is in this repository

| Path | What |
|---|---|
| `patches/brave/v1.101.62/` | THE browser: ClearPath's changes to brave-core as a series of patches (`series` lists them in order) on Brave `v1.101.62` (Chromium 159.0.8154.59) |
| `patches/android/v1.101.62/` | THE Android app: ClearPath's changes to brave-core for Android as a second series of patches on the same Brave tag (`series` lists them in order) |
| `patches/android-chromium/` | six patches the Android build applies to the Chromium source (not to brave-core): after the brave-core sync, apply each with `git apply` in the Chromium `src` folder (the expat one in `third_party/expat/src`), in `series` order (Chromium 159.0.8154.59) |
| `upstream/brave.json` | the pinned upstream inputs (tag, tag object, commit, Chromium version, toolchains) and the exact tree each patch series must produce (`result_tree`, and `android.result_tree`) |
| `core/` | Linux build and packaging (`scripts/`, `packaging/linux/`), the protection-rules builder and data (`rules/`), data tables (`data/`), build switches (`config/gn-args.txt`) |
| `windows/` | Windows build, cross-compiled on Linux (`tools/wbuild.sh`, Microsoft toolchain setup) |
| `mac/` | macOS (Apple Silicon) build on a Mac (`tools/mbuild.sh`) |

The Android app's changes are the second series. The scripts that build and sign the Android app are not part of this repository.

## Apply the patches

```
git clone https://github.com/brave/brave-core.git && cd brave-core
git checkout v1.101.62
for p in $(cat <this repository>/patches/brave/v1.101.62/series); do git am <this repository>/patches/brave/v1.101.62/$p; done
```

The result must equal the tree recorded as `result_tree` in `upstream/brave.json`.

The Android source is made the same way from a fresh checkout: apply `patches/android/v1.101.62/series` instead, and compare with `android.result_tree` in `upstream/brave.json`.
The Android app also needs the six patches in `patches/android-chromium/` applied to the Chromium source checkout (an expat security fix, the app label, the About version, turning off cross-device handoff, the empty address bar on ClearPath's own pages, and the Android settings changes).

The build scripts are published as the maintainers use them: some helper files they call (resource-limit wrappers, test vectors and packaging scripts) are internal and are not part of this source release, so the scripts are a reference for how ClearPath is built, not a turnkey build. Build entry points: Linux
`core/scripts/build.sh`, Windows `windows/tools/wbuild.sh`, macOS `mac/tools/mbuild.sh`.

## How this copy differs from the source the released apps were built from

The released apps are built from ClearPath's internal source. This public copy differs from it in these ways:

- **Internal comments were removed or reworded** (working notes, dates, names).
- **Some private or internal details were replaced or removed** in a few tests, data descriptions, documents and one demo label:
  home network addresses, folder paths, names, wallet addresses and internal labels.
- **Internal working documents** (`docs/`) and an artwork record file are left out.
- **Two data files are left out:** the protection rules (`clearpath-rules.cprs`) and the starter list of sites (`starter.cpix`).
  A release build of the Android app needs both, and so do the desktop packages. From the released APK `ClearPath-1.0.0-429900121-android-arm64.apk`:
  1. Unzip `assets/clearpath/starter.cpix` and `assets/clearpath/clearpath-rules.cprs`.
  2. Put `starter.cpix` in `components/web3_assets/android/assets/`
     (SHA-256 `5fdfebb69701942a3d66c0eb0720b2db626c724d1a8f1dd1eab4a442beb2ee58`).
  3. Set these build settings:
     `web3_release_rules_file` = the full path of the unzipped rules file,
     `web3_release_rules_sha256` = `be2c4af45fc827020f339fcc24c00c8ca30b809f11ea1c408a68ca96510a9762`,
     `web3_release_rules_key` = `dac9fd8203c7df5fdb64d4b2c769b01478275c25159f2d8483b5a7cded4e63e0` (the public key that checks it).

For the desktop packages, the released Linux package `clearpath_1.0.0_amd64.deb` holds the same two files
(`dpkg-deb -x <package> <folder>`): `opt/clearpath/clearpath-rules/clearpath-rules.cprs` and
`opt/clearpath/clearpath-index/starter.cpix`, each with a `BUILD_REPORT.json` next to it. Set `WEB3_RULES_FILE` and
`WEB3_STARTER_INDEX` to their paths, set `WEB3_BRAVE_ROOT` to the folder that holds your built `src/` (release build in
`src/out/Release`) and run `core/packaging/linux/build-deb.sh release`. It also needs Node (`WEB3_NODE_BIN` = its `bin`
folder; the version Brave's `package.json` asks for), `gpg`, `python3` and `dpkg-deb`. The package it makes names
ClearPath's own update channel (`core/release/update-channel.json`, public information) and depends on the
`clearpath-updater` package, like the released one.
Build the browser with `WEB3_RELEASE_RULES_KEY` set to the public key above; without it you get a test candidate that does not accept these rules.

### Build scripts and rules data

These 41 files under `core/`, `mac/` and `windows/` also differ from the originals: comments, messages and default paths
in build scripts.

- `core/config/gn-args.txt`
- `core/data/ens-normalize/README.md`
- `core/data/netrule/NPC1_SECTION6.md`
- `core/packaging/common/make-license.py`
- `core/packaging/linux/build-deb.sh`
- `core/packaging/linux/icons/web3-browser-dev.svg`
- `core/packaging/linux/icons/web3-browser-localtest.svg`
- `core/packaging/linux/template/clearpath-rollback`
- `core/packaging/linux/template/postinst`
- `core/packaging/linux/template/postrm`
- `core/packaging/linux/template/preinst`
- `core/packaging/linux/update-channel.sh`
- `core/release/update-channel.json`
- `core/rules/compat-exceptions.txt`
- `core/rules/high-value-names.txt`
- `core/rules/never-block-hosts.txt`
- `core/rules/resources/manifest.json`
- `core/rules/rules.mjs`
- `core/rules/scriptlets-import.mjs`
- `core/rules/scriptlets/manifest.json`
- `core/rules/sources.json`
- `core/rules/unbreak.txt`
- `core/scripts/build.sh`
- `core/scripts/check-gn-args.sh`
- `core/scripts/check-overrides.py`
- `core/scripts/env.sh`
- `core/scripts/gen-netrule-table.py`
- `core/scripts/repro-check.sh`
- `core/tests/tools/index-tool.mjs`
- `core/tools/extension-mirror.mjs`
- `mac/tools/grit-darwin.sh`
- `mac/tools/mbuild.sh`
- `mac/tools/menv.sh`
- `mac/tools/msave-grit.sh`
- `mac/tools/msetup.sh`
- `windows/tools/fetch-win-deps.py`
- `windows/tools/toolchain-setup.sh`
- `windows/tools/toolchain-up.sh`
- `windows/tools/wbuild.sh`
- `windows/tools/win-version.sh`
- `windows/tools/wsave-grit.sh`

### Files that differ by more than comments

These 20 files differ from what the apps were built from in more than comments, because private or internal details were rewritten:

A comment or a note for translators that sits inside a text value was reworded.

- `browser/ui/android/strings/android_brave_strings.grd` (Android)
- `components/brave_account/resources/brave_account_email_input.html.ts` (desktop and Android)
- `rewrite/components/feature_engagement/public/feature_constants.cc.yaml` (desktop)

**App code.** The label of one demo entry: a person's name is replaced by a neutral description. The released apps show the name.

- `components/web3_resolver/core/ens/ens_offchain.cc` (desktop and Android)

Tests: private home network addresses are replaced by other private addresses.

- `browser/web3/android/tests/update_network_unittest.cc` (Android)
- `components/web3_update/android/javatests/src/org/chromium/clearpath/update/LocalNetworkRerunTest.java` (Android)
- `components/web3_update/android/javatests/src/org/chromium/clearpath/update/LocalNetworkUpdateTest.java` (Android)
- `components/web3_update/update_places_unittest.cc` (Android)

A test: a name in the sample text is replaced.

- `components/web3_index/test/site_text_unittest.cc` (desktop and Android)

A test: real names and wallet addresses are removed.

- `components/web3_resolver/test/sns_addresses_unittest.cc` (desktop and Android)

A test: the wording of one test value changed.

- `components/web3_protection/test/ruleset_unittest.cc` (desktop)

A test: an internal label is renamed.

- `components/web3_resolver/test/arweave_chunks_unittest.cc` (desktop)

Documents and data descriptions that are not built into the apps: internal notes and folder paths are removed.

- `browser/web3/android/tests/README.md` (Android)
- `components/web3_assets/android/assets.json` (Android)
- `components/web3_update/FORMAT.txt` (Android)
- `components/web3_update/android/README.md` (Android)
- `third_party/android_deps/clearpath_mwa/mwa-runtime-mediation.json` (Android)
- `third_party/android_deps/clearpath_mwa/mwa-transport-hardening.json` (Android)
- `third_party/android_deps/clearpath_mwa/transport-provenance.json` (Android)
- `third_party/android_deps/clearpath_mwa/transport-sources/README.md` (Android)

## Security

Report a vulnerability privately: see `SECURITY.md`.

## License

ClearPath is licensed under the **Mozilla Public License 2.0** (`LICENSE`, the official text as Brave ships it).
MPL-2.0 is file-level copyleft: Brave's own files are MPL-2.0, so every Brave-derived file stays MPL-2.0 and its
source must stay available; most files ClearPath adds carry the same MPL-2.0 header; generated data files keep the terms of their source (for example the wordmark font is OFL-1.1 and the ENS normalization tables are MIT).
The uBlock Origin scriptlets in `core/rules/scriptlets/` are GPL-3.0-or-later (their licence text is in that folder); they are built into the browser.
Chromium code is under its own BSD-style license, and third-party code under `third_party/` keeps its own license.
Downloaded data that the build or the browser uses (filter lists, certificate data, the ENS normalization tables)
keeps its publisher's terms; `core/rules/sources.json` names each list and where it comes from.
