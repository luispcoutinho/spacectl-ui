# Spacelift Stacks

An unofficial native macOS SwiftUI app for browsing and inspecting Spacelift stacks. It is **read-only by default**, with optional run actions you can turn on in Settings. It shells out to [`spacectl`](https://github.com/spacelift-io/spacectl), so it uses your `spacectl` profile (with built-in browser login from Settings or the toolbar), stores no credentials of its own, and shows only what your account can see. Secret values are never exposed.

The full [user manual](MANUAL.md) describes every feature, edge case, and condition in detail.

![Stack overview, sidebar search, and worker pool status](docs/screenshots/overview.png)

## Features

### Finding and organizing stacks

- **Collapsible vertical sidebar**: switch between **Search**, **Favorites**, **Recent**, and **Trigger** (when actions are enabled) from the vertical icon rail on the far left, which opens a resizable middle list pane; click the active icon again, click the lower-left collapse button, or press `⌃⌘S` to collapse back to icons only. The lower-left rail also houses the `⌘` command palette button, an **Update available** notification badge (shown when a newer GitHub Release exists), and **Settings** (`⌘,`, rendered as an in-window modal overlay).
- **Search & status filter**: debounced server-side stack search (`2+` characters, up to `200` results) showing a colored state dot, stack ID, live state, tracked commit author, and favorite indicator (`★`). Filter matching stacks by status (`FINISHED`, `NONE`, `FAILED`, `DISCARDED`, `UNCONFIRMED`, `APPLYING`, `CONFIRMED`, `DESTROYING`, `INITIALIZING`, `PLANNING`, `PREPARING`) in **Include** or **Exclude** mode — including a one-click **Not FINISHED** preset to surface every searched stack not currently in `FINISHED` status.
- **Favorites**: dedicated alphabetical list of your starred stacks. Star or unstar the open stack in its header (`★`) or right-click any stack in **Search**, **Favorites**, or **Recent**.
- **Recent**: keeps the last `30` stacks you opened with relative timestamps ("just now", "2 hours ago"). Remove individual entries from the right-click menu or use **Clear history** in the sidebar footer.
- **Quick links**: copy `<endpoint>/stack/<stackID>` from the stack header button or by right-clicking any stack in the sidebar (resolved from `SPACELIFT_API_KEY_ENDPOINT` or your active `spacectl` profile).

### Command palette (`⌘K`)

Press `⌘K` (or click the `⌘` button at the bottom of the left icon rail) to jump between tabs, refresh the open stack, toggle Run history auto-refresh, filter searched stacks (such as **Not FINISHED**) or clear an active status filter, open **Favorite** or **Recent** stacks, filter loaded sidebar stacks locally, or search stacks on the server (`2+` characters, up to `30` results). Multi-word queries match all words; use `↑`/`↓` and `↵` to pick, or `Esc` to dismiss.

![Command palette with collapsed sidebar icon rail](docs/screenshots/command-palette.png)

### Default worker pool & authentication toolbar

- The top-right window toolbar shows the health and capacity of your default worker pool (`busy/registered` workers and queued runs, with a green/orange/red status dot).
- Automatically picks a private pool matching `default`, falls back to your largest private pool, or queries the **Public** worker pool when no private pools exist.
- Refreshes automatically every 60 seconds, when clicked, or on `⌘R`. Hover for full pool details and last-updated time, or click the external-link button (`↗`) to open `<endpoint>/worker-pools` in your browser.
- **One-click re-authentication**: when your `spacectl` session is missing or expired, an **Auth failed · Log in** button appears in the top-right toolbar (and disappears once authenticated). Clicking it runs `spacectl profile login <alias> --endpoint <url> --method browser` against your configured Spacelift URL (or opens the **Settings** overlay if no URL has been configured yet).
- **Settings overlay (`⌘,`)**: verifies whether `spacectl` is installed on the machine (showing its version and path, with a **Check Again** button), lets you configure your **Spacelift URL** and trigger browser authentication, toggles **Enable actions**, and checks for app updates.

### Stack tabs

Data for each tab loads on demand and is cached per stack until you press **Refresh** (`⌘R`) or switch stacks (with 30-second auto-refresh in **Run history**). Press `×` in the header (or `Esc` when no text field, sheet, popover, or log view has focus) to close the active stack.

- **Overview**: shows the **Latest tracked run** card (or **Latest run** when only proposed/drift runs exist) alongside cards for **Stack** metadata and labels, **VCS settings** (provider, repository, branch, tracked commit hash/author/message), **Backend** (Terraform, OpenTofu, vendor settings, managed state), **Settings** (administrative, worker pool, autodeploy, autoretry, local preview, project root, additional globs, runner image, Terraform version), expandable **Attached contexts** (item counts and names/types only), and **Attached policies**.
- **Run history**: resizable vertical split view with runs on top (`10` tracked + `10` proposed/drift runs fetched in parallel) and the selected run's resource **Changes** (`Change`, `Resource`, `Previous address` for moved resources, cached per run) below.
  - **Auto-refresh (30s)**: refreshes the run list in place every 30 seconds (updating changed runs' resource changes and the stack header state without losing selection or closing popovers), with an **Auto-refresh (30s)** switch and last-updated timestamp to enable or disable it at any time.
  - Filter by **All | Tracked | Proposed | Drift** when non-tracked runs exist.
  - Inspect full run metadata (and run actions, when enabled) via the `ⓘ` row button, right-click > **Details**, or `⌘I`.
  - Double-click (or right-click > **Open logs**) to jump to that run's logs, right-click > **Follow live** for in-progress runs, or right-click > **Copy run link**.
- **Logs**: recorded run output with **Run** and **Phase** (`All phases`, `QUEUED`, `PREPARING`, `INITIALIZING`, `PLANNING`, `APPLYING`, `FINISHED`) pickers. Phase banners are rendered as colored headings with timestamps and terminal ANSI codes stripped. Includes **Auto-scroll**, incremental search (`⌘F`), **Copy run link**, and **Download logs** (`<stackID>-<runID>[-<phase>].log`).
- **Live logs**: streams an active run in real time with `spacectl stack logs --tail` (a live stream, not polling), with **Stop** / **Follow again**, colored phase headings, `⌘F` search, **Copy run link**, and **Download logs**.
- **Outputs**: flattens structured JSON outputs (nested objects and arrays) into dotted paths (such as `node_groups.system.desired`, or `-` for plain values), with an instant **Filter outputs** box matching output name, path, or value.
- **Environment**: lists environment variables and mounted files (**Name**, **Type**, **Value**, **Context**) with an instant **Filter environment** box. Write-only secrets are masked as `*****` and runtime values show `<computed>`.
- **Everything**: combines Overview, Changes, Run history, Outputs, and Environment on a single scrollable page with full-height tables for quick scanning.

![Run history and resource changes](docs/screenshots/run-history.png)

![Phase-colored run logs](docs/screenshots/logs.png)

## Actions (off by default)

Turn on **Settings (`⌘,`) > Enable actions** to unlock write operations. Actions run `spacectl` as you, use your Spacelift permissions, and always ask for confirmation first. Runs are **never** auto-confirmed or force-applied (`--auto-confirm` and `--force-apply` are never passed).

- **Trigger first run** (stack header and empty-state view): starts the first tracked run (`spacectl stack deploy` at the branch head) on a stack that has never had a tracked deployment. Disabled if the stack has already deployed or if you lack write permission; warns when **autodeploy** is on.
- **Per-run actions** (right-click a run in **Run history**, or use the action buttons in the `ⓘ` details popover and **Overview** latest-run card):
  - **Confirm**, **Replan**, **Discard** (`spacectl stack confirm|replan|discard`): handle `Unconfirmed` tracked runs (such as stacks with autodeploy off or runs paused by a plan policy `warn`) without opening the Spacelift web UI. Confirm warns explicitly that planned changes will be applied immediately.
  - **Promote** (`spacectl stack promote`): turns a `Finished` proposed (preview) run into a tracked deployment, noting whether autodeploy is on or off.
  - **Approve** and **Reject** (`spacectl stack approve|reject [--note ...]`): sign off on or block runs waiting on a Spacelift **Approval policy** (`Pending review` or `needsApproval`), with an optional review note and support for read-only reviewers.
  - **Retry** (`spacectl stack retry`): repeats a `Failed` run at its original commit.
- **Batch Trigger tab** (sidebar): search stacks, tick targets (or use **Select all N** / **None**), and choose between:
  - **Preview** (default, `spacectl stack preview`): starts plan-only proposed runs across any matching stack, including stacks that have never run. Nothing is applied.
  - **Deploy** (`spacectl stack deploy`): starts tracked runs on stacks that have run before. Rows display indicators for **⚡ autodeploy** (applies immediately), **⌛ blocking run** (queues behind an active run), and **🔒 read-only** (cannot be selected). Confirmation lists autodeploy and blocked stacks by name and requires typing `deploy <count>` or `deploy <search>`.
  - **Throttled batch progress**: keeps at most **3 runs in flight** at once, starting the next stack only after one settles (checked every 10s; `Unconfirmed` and `Pending review` count as settled so human approvals do not stall the queue). Click any batch row to inspect that stack, or press **Stop** to halt starting new stacks (runs already created continue in Spacelift).

![Batch Trigger tab and filterable Environment tab](docs/screenshots/actions-and-environment.png)

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| `⌘K` | Open or close the command palette |
| `⌃⌘S` | Collapse or expand the left sidebar |
| `⌘R` | Refresh the open stack and default worker pool status |
| `⌘I` | Toggle the selected run's details popover (Run history) |
| `⌘F` | Find in Logs / Live logs |
| `⌘,` | Open or close the Settings overlay |
| `↑` `↓` `↵` | Navigate and select in the command palette |
| `Esc` | Dismiss palette, Settings overlay, sheet, popover, or dialog; otherwise close the open stack |

## Requirements

- macOS 14 (Sonoma) or newer, Apple Silicon or Intel
- [`spacectl`](https://github.com/spacelift-io/spacectl) installed

```bash
brew install spacelift-io/spacelift/spacectl
```

You can sign in directly from the app (**Settings (`⌘,`) > Authentication**, or the top-right **Auth failed · Log in** toolbar button) after entering your Spacelift URL (`https://<your-org>.app.spacelift.io`), or from a terminal with `spacectl profile login <your-spacelift-subdomain>`.

Because macOS GUI apps do not inherit your shell `PATH`, the app checks `PATH` (when launched from a terminal) as well as `/opt/homebrew/bin`, `/usr/local/bin`, `~/.local/bin`, and `~/go/bin`.

## Install

1. Download the zip from the [Releases](../../releases) page (verify it against `SHA256SUMS`), unzip, and drag `spacectl-ui.app` to `/Applications`.
2. The app is ad-hoc signed (not notarized), so macOS Gatekeeper blocks the first launch. Clear the quarantine attribute once:

   ```bash
   xattr -dr com.apple.quarantine /Applications/spacectl-ui.app
   ```

   Alternatively, try to open it once, then go to **System Settings > Privacy & Security > Open Anyway**.
3. Launch the app and type at least 2 characters in the search box (or press `⌘K`).

## Stored data

The app stores only favorite stack IDs, recent stack IDs with open timestamps, sidebar layout preferences, the Run history auto-refresh preference, your Spacelift domain URL (`spaceliftURL`), and the **Enable actions** toggle in macOS preferences (`io.github.luispcoutinho.spacectl-ui`). No credentials or stack states are persisted by the app (`spacectl` manages its own profile tokens). To reset everything:

```bash
defaults delete io.github.luispcoutinho.spacectl-ui
```

## Build from source

Requires the Swift toolchain (Xcode or Command Line Tools); no Xcode project is needed.

```bash
./build.sh          # builds universal (arm64 + x86_64) spacectl-ui.app
./build.sh dist     # also writes dist/spacectl-ui-<version>.zip
```

To publish a release, bump `VERSION` in a pull request and merge it to `main`. The Release workflow builds the universal zip, generates `SHA256SUMS`, and publishes GitHub Release `v<VERSION>`.

## Contributing and license

Issues and pull requests are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md). Licensed under the [MIT License](LICENSE).

This project is not affiliated with or endorsed by Spacelift. "Spacelift" is a trademark of its owner.
