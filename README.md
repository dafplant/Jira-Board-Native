# Jira Board (native)

SwiftUI macOS rewrite of `../jira-board`. Personal use, no dependencies.
It calls Jira Cloud directly. The API token is kept in the login Keychain, and email, site and board ID are in UserDefaults.

## Run
Open `JiraNative.xcodeproj` in Xcode and press ⌘R. Or from the command line:

```bash
xcodebuild -project JiraNative.xcodeproj -scheme JiraNative -derivedDataPath build build && open build/Build/Products/Debug/JiraNative.app
```

On first launch, open Settings (⌘,) and either fill in the fields or click **Import .env…** and choose `../jira-board/.env`.

## Layout
- `App/` app entry, scenes, menu commands
- `Jira/` `JiraClient` (Basic auth, paging), Codable models
- `Store/` `AppSettings` (connection settings), `BoardStore` (board state and filters; writes in `BoardStore+Actions`), `DetailStore`, `StarStore`, `InboxStore` (menu bar issues, assigned/mention notifications)
- `Views/` board, columns, cards, settings
- `Support/` Keychain and Jira duration helpers

The project uses Xcode's synchronized folders, so new `.swift` files under `JiraNative/` are picked up automatically.

## Roadmap
1. ~~Settings, client, read-only board~~
2. ~~People filter, stars, offline cache~~
3. ~~Issue detail (ADF renderer)~~
4. ~~Transitions (drag + sheet), assignment, work log~~
5. ~~Comments: create/edit/reply, mentions, images~~
6. ~~Menu bar extra, notifications~~

Don't test mutations (steps 4–5) against real issues.
