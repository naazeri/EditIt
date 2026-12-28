# Releasing EditIt

Releases are built by GitHub Actions (`.github/workflows/release.yml`) when a `v*` tag is pushed.
Each release has a `.dmg`, a `.zip` and `appcast.xml` (the feed the built-in updater reads).

## One-time setup

1. **Sparkle key** (signs updates). Generate it with Sparkle's tool after a first build:
   `build/DerivedData.noindex/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys`
   - Put the printed **public** key in `project.yml` → `SPARKLE_PUBLIC_KEY`.
   - Export the private key (`generate_keys -x sparkle.key`) and save its contents as the
     `SPARKLE_PRIVATE_KEY` secret on GitHub, then delete the file.
2. **Signing certificate** (keeps the app's identity stable between versions): create a self-signed
   "EditIt Code Signing" code-signing certificate in Keychain Access, export it as `.p12`, and add
   the `SIGNING_CERTIFICATE_P12` (base64 of the file) and `SIGNING_CERTIFICATE_PASSWORD` secrets.

## Each release

1. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml` (the build number must go up).
2. Write `docs/release-notes/v<version>.md` (what's new). The update dialog shows it all; the What's New window after the
   update shows only the bold start of each item under "What's new", so those must make sense alone. Install steps, the quarantine fix and checksums
   are added by the workflow.
3. Commit, then run `scripts/release.sh`. It tags the version and pushes as the `naazeri` account
   (`scripts/gh-naazeri.sh` switches `gh` back to `enolightit` afterwards).

The speech engines (`Speech/editit-speak`, `Speech/editit-listen`) are built from source by `scripts/build-speech.sh`, on GitHub too. When their
Rust packages change, update `Speech/LICENSES.md`. `editit-listen` is GPL: every published build needs its source in the repository.

Local release build without publishing: `scripts/build.sh release` → `build/EditIt-<version>-macOS-arm64.{dmg,zip}`.

The README's pictures and video are in `docs/images`, taken with sample Markdown files. Retake them when the window's look changes.
