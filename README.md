# Nira

A native macOS app for Jira Cloud boards. 5MB install, ~150MB RAM usage

- Sprint boards and the backlog, with a switcher for several boards
- Drag cards to change status; assign, log work and comment (with mentions and images)
- Issue details in their own windows or tabs, and starred issues
- A menu bar icon with your issues, plus notifications when you're assigned or mentioned

Nira talks to your Jira site directly, with your email and an API token. Nothing goes through a third-party server. The token is stored in your login keychain.

Nira is an independent project, not made by or affiliated with Atlassian.

## Install

Requires macOS 15 (Sequoia) or later, on Apple silicon or Intel.

**Homebrew:**

```bash
brew install --cask dafplant/tap/nira
```

**Or download:** get `Nira-<version>.dmg` from [Releases](https://github.com/dafplant/Nira/releases/latest), open it and drag **Nira** to **Applications**.

### First launch

Nira isn't signed with an Apple Developer ID, so macOS blocks it the first time:

1. Open Nira. macOS says it can't verify the app. Click **Done**.
2. Open **System Settings › Privacy & Security** and scroll down to Security.
3. Next to "Nira was blocked…", click **Open Anyway**, then confirm with your password or Touch ID.

Or, in Terminal: `xattr -dr com.apple.quarantine /Applications/Nira.app`

Then:

- **Notifications:** allow them when asked, to be told when you're assigned or mentioned.
- **Keychain:** when Nira asks to use the saved API token, enter your Mac password and click **Always Allow**.

Nira also adds an icon to the menu bar.

### Updating

- **Homebrew:** `brew update && brew upgrade --cask nira`
- **Download:** get the new DMG from Releases and replace the app in Applications.

After each update, macOS blocks the new version once and the Keychain asks again. Repeat the first-launch steps.

### Uninstalling

- **Homebrew:** `brew uninstall --cask nira`. Add `--zap` to also remove settings.
- **Download:** drag Nira from Applications to the Bin.

The API token stays in the login keychain under `com.dafplant.nira`. Delete it in Keychain Access if you want it gone.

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

| Setting           | Notes                                                                                                                                                                                 |
| ----------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Jira site         | Must be https.                                                                                                                                                                        |
| Email / API token | Used for Basic auth. To change the token, paste a new one and save it.                                                                                                                |
| Boards            | Any number. With more than one, a **Board** switcher appears at the left of the toolbar. The board, sprint picker and backlog all follow it, and the last board picked is remembered. |
| Text size         | Also View › Bigger Text (⌘=), Smaller Text (⌘−), Actual Size Text (⌘0).                                                                                                               |

Changing the site, email, token or boards reloads the board once you stop typing.

### Shortcuts

- ⌘R refresh. The board also refreshes itself every 15 minutes.
- ⇧⌘B backlog
- ⇧⌘S starred issues

### Troubleshooting

- **Couldn't load boards / 401:** check the email and token. The token must belong to that email's account.
- **A board is missing from the list:** your account can't see it in Jira. Ask for access to the board's filter or project.
- **Kanban boards** have no sprints, so they show open issues plus anything resolved in the last 14 days.

## Limitations

Nira covers day-to-day board work. For anything else, use the Jira site. Right-click a card for **Open in Jira**, or use the Jira button in an issue window.

- **No creating issues.** You can't create issues, subtasks or epics, and you can't clone or delete issues.
- **No editing fields.** Summary, description, priority, labels, components, story points, due date, links and custom fields are read-only. Only status (via transitions), assignee and remaining estimate can change.
- **No planning.** You can't rank issues, move them between sprints and the backlog, or start, complete or edit sprints. The backlog is read-only.
- **Active sprint only.** The board can't show closed sprints or reports (burndown, velocity and so on).
- **Simple search.** The search box filters the loaded issues by text and assignee. You can't write JQL or use saved filters, quick filters or swimlanes.
- **Basic comments.** Comments are plain text with mentions and images. A comment with other formatting (tables, code, lists and so on) must be edited in Jira.
- **No attachment management.** You can view and open attachments. You can only add images, inside a comment, and you can't delete attachments.
- **No watching or voting.** Stars are local to Nira, not Jira watchers.
- **Jira Cloud only.** Nira doesn't support Jira Server or Data Center, Jira Service Management queues, or Confluence.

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

## Development

Open `JiraNative.xcodeproj` in Xcode and press ⌘R. Or from the command line:

```bash
xcodebuild -project JiraNative.xcodeproj -scheme JiraNative -derivedDataPath build build && open "build/Build/Products/Debug/Nira Dev.app"
```

Debug builds are a separate app, **Nira Dev** (`com.dafplant.nira.dev`), with their own settings and Keychain token. It can run alongside the installed Nira.

Releases are built with `scripts/release.sh`. See [RELEASING.md](RELEASING.md).

## License

MIT. See [LICENSE](LICENSE).
