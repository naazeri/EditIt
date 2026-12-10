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
2. Write `docs/release-notes/v<version>.md` (what's new). Install steps, the quarantine fix and checksums
   are added by the workflow.
3. Commit, then run `scripts/release.sh`. It tags the version and pushes as the `naazeri` account
   (`scripts/gh-naazeri.sh` switches `gh` back to `enolightit` afterwards).

Local release build without publishing: `scripts/build.sh release` → `build/EditIt-<version>-macOS-arm64.{dmg,zip}`.
