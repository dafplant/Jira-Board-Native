# Releasing Nira

Maintainer notes. Publishing needs push access to `dafplant/Nira` and `dafplant/homebrew-tap`.

## One-time setup
- `gh` installed and signed in (`gh auth status`).
- The tap cloned next to this repo, at `../homebrew-tap`. Set `TAP_DIR` if it lives elsewhere.

## Release
1. Commit and push your changes: `--publish` refuses to run with uncommitted changes.
   ```bash
   git push
   ```
2. Publish, with a version higher than the last tag (`git tag --sort=-v:refname | head -1`):
   ```bash
   scripts/release.sh 0.2.0 --publish
   ```
   This takes about 5 minutes, mostly the build. It:
   - builds a universal Release app into `build/release/`
   - packages `Nira-<version>.dmg`
   - tags and pushes `v<version>`
   - creates the GitHub release with the DMG attached
   - writes `Casks/nira.rb` with the new version and hash, then commits and pushes the tap
3. Update your installed copy:
   ```bash
   brew update && brew upgrade --cask nira
   ```
4. Open Nira. Click **Open Anyway** in System Settings › Privacy & Security, then **Always Allow** on the Keychain prompt. The app is ad-hoc signed, so both come back after every update.

To build the DMG and cask without publishing, leave out `--publish`. The DMG goes in `build/release/` and the cask is written to the tap folder, uncommitted.

## Versions
- Fixes: `0.1.0` → `0.1.1`
- Features: `0.1.1` → `0.2.0`

The tag can't already exist. The build number is the commit count on the current branch.

## Signing and notarization
Without these the app is ad-hoc signed, and Gatekeeper blocks the first launch of every version. With an Apple Developer ID ($99/year):

1. Store notarization credentials once:
   ```bash
   xcrun notarytool store-credentials nira-notary --apple-id <apple-id> --team-id <TEAMID>
   ```
2. Release with:
   ```bash
   DEVELOPER_ID="Developer ID Application: <Name> (<TEAMID>)" TEAM_ID=<TEAMID> scripts/release.sh 0.2.0 --publish
   ```

The script then turns on the hardened runtime, signs the app and DMG, notarizes and staples.

## Debug vs release builds
Debug builds are **Nira Dev** (`com.dafplant.nira.dev`) and release builds are **Nira** (`com.dafplant.nira`). Each has its own settings and Keychain token, so both can be installed at once.
