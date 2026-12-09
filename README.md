# Nira

SwiftUI macOS rewrite of `../jira-board`. Personal use, no dependencies.
It calls Jira Cloud directly. The API token is kept in the login Keychain. Email, site and picked boards are in UserDefaults.

## Run
Open `JiraNative.xcodeproj` in Xcode and press ⌘R. Or from the command line:

```bash
xcodebuild -project JiraNative.xcodeproj -scheme JiraNative -derivedDataPath build build && open "build/Build/Products/Debug/Nira Dev.app"
```

## Setup
You need a Jira Cloud account with access to at least one board.

1. **Create an API token.** Go to [id.atlassian.com › Security › API tokens](https://id.atlassian.com/manage-profile/security/api-tokens) and click **Create API token**. Copy it: Atlassian shows it only once. Settings also links to this page.
2. **Open Settings** (⌘,) and fill in:
   - **Jira site:** your site, e.g. `your-site.atlassian.net`. `https://` is optional.
   - **Email:** the email you sign in to Atlassian with.
   - **API token:** paste the token, then click **Save Token** or press Return. It goes into the Keychain, and the field then shows "Saved in Keychain".
3. **Pick boards.** Click **Choose…** next to Boards. It's available once the site, email and token are set. Tick one or more boards. Search matches board name, project, project key or ID. Click **Done**.
4. When Settings shows **Ready**, the board loads in the main window. Until then, Settings lists what's still missing.

**Import instead:** click **Import .env…** and choose a `.env` file, e.g. `../jira-board/.env`. These keys are read:

```
JIRA_BASE_URL=https://your-site.atlassian.net
JIRA_EMAIL=you@example.com
JIRA_API_TOKEN=...
BOARD_ID=12, 34   # one ID or several, separated by commas
```

### Settings reference
| Setting | Notes |
|---|---|
| Jira site | Must be https. |
| Email / API token | Used for Basic auth. To change the token, paste a new one and save it. |
| Boards | Any number. With more than one, a **Board** switcher appears at the left of the toolbar. The board, sprint picker and backlog all follow it, and the last board picked is remembered. |
| Text size | Also View › Bigger Text (⌘=), Smaller Text (⌘−), Actual Size Text (⌘0). |

Changing the site, email, token or boards reloads the board once you stop typing.

### Shortcuts
- ⌘R refresh. The board also refreshes itself every 15 minutes.
- ⇧⌘B backlog
- ⇧⌘S starred issues

### Troubleshooting
- **Couldn't load boards / 401:** check the email and token. The token must belong to that email's account.
- **A board is missing from the list:** your account can't see it in Jira. Ask for access to the board's filter or project.
- **Kanban boards** have no sprints, so they show open issues plus anything resolved in the last 14 days.

## Layout
- `App/` app entry, scenes, menu commands
- `Jira/` `JiraClient` (Basic auth, paging), Codable models
- `Store/` `AppSettings` (connection settings), `BoardStore` (board state and filters; writes in `BoardStore+Actions`), `DetailStore`, `StarStore`, `InboxStore` (menu bar issues, assigned/mention notifications)
- `Views/` board, columns, cards, settings, board picker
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

## Release
`scripts/release.sh <version>` builds a universal Release app into `build/release/`, packages `Nira-<version>.dmg` and writes the cask to `../homebrew-tap/Casks/nira.rb` (override with `TAP_DIR`). Add `--publish` to tag, push the tag, create the GitHub release and push the tap. Set `DEVELOPER_ID`, `TEAM_ID` and `NOTARY_PROFILE` to sign and notarize; without them the app is ad-hoc signed. See the header of the script.

Install: `brew install --cask dafplant/tap/nira`
