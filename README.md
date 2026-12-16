# Lists

Lists keeps tasks, notes and events as local Markdown documents with YAML
frontmatter. Write a note, give it a deadline or turn it into an event.
The text, links and attachments stay with it. The project builds for iPhone,
iPad, Mac and Apple Vision Pro, with companions for Apple Watch and Apple TV.
It is unpublished and still in development. No Lists account or cloud service
is required. A dated
[Home reference](design/screens/home-2026-10-27.jpg) uses an isolated sample library.

## Current app

- Tasks support completion, dates, reminders, priority, flags, tags, sections
  and nested items. Repeating tasks and completable events keep occurrence
  history in the same document.
- Every document supports Live and Raw Markdown, editable tables, a heading
  outline, Find and Replace, links, backlinks, code highlighting, equations
  and Mermaid diagrams. Live previews can point to an original task or a
  saved list view. A plain Markdown checkbox stays local to its document.
  Rendering assets are bundled for offline use.
- Events support start/end times, all-day spans, time zones and recurrence.
  Event completion is optional.
- Lists can nest. A simple list opens directly to its items. Add typed
  properties and use saved List, Table, Columns and Calendar views with
  filters and sorts. Show empty sections too when grouping by section.
  Start a new list from a CSV, spreadsheet selection or Markdown table in
  **Home → More → Files → New List from Table**. Each row becomes a note.
  Tap the Table item count to copy the results as Markdown or save a CSV.
- New libraries start with an empty Inbox. Home pins Today, Scheduled,
  Reminders, Notes, Flagged and All. The More menu includes unpinned views
  such as Completed, Tags and Alarms. Existing pin layouts stay in place.
  Notes brings together recent writing from across your lists.
- Calendar offers Year, Month, Single Day, an adaptive Multi Day timeline and
  List/agenda views. Choose date markers, stacked bars, titles or a selected
  day agenda. Wide windows can show that agenda beside the month.
- Incoming Apple Calendar connections import events into chosen lists and
  refresh while Lists is open or on request. Imported documents remain editable.
  You can review conflicts. Lists never writes changes back to EventKit.
- Documents support attachments, audio recording, local previews and Quick
  Look. Camera capture and document scanning depend on the device.
  Collections also hold standalone files, ordered alongside items.
- Quick Capture, in-place edits, multi-select, move, copy/cut/paste and
  Recently Deleted work on the same library. Search supports system
  dictation where available.
- iPad, Mac and Apple Vision Pro can keep the list tree beside your work.
  On wide screens, Contents can stay beside the text as you write.
  Mac uses Mac Catalyst with the Mac interface idiom. The native visionOS
  app presents formatting tools in a window ornament.
- Shortcuts can create a task, reminder, note or event, open Today or
  Calendar, read up to three titles left today and complete a task after
  confirmation. On Mac, add Lists actions to a custom shortcut.
  The calendar widget shows the date and offers shortcuts without
  displaying any personal entries. Settings explains the available actions.
- The watch shows a summary of the paired iPhone’s day. Capture a task,
  reminder, note or timed event, or mark a task complete. Changes wait on
  the watch for confirmation from iPhone. The phone schedules reminders.
- Apple TV can display a list you preview and approve on iPhone or iPad.
  Both apps need to stay open. The TV keeps no library.

Alarms currently use ordinary local notifications. The app has no AlarmKit
alarms, invitation responses, two-way calendar updates, cloud sync or
collaboration. Each main app installation has its own library. See
[the roadmap](docs/ROADMAP.md) for verification still needed before release.

## Storage

The main app stores a private library under `Documents/Lists/`.

```text
Lists/
  <list name>/
    .list.yml
    <item title>.md
    .files/
    <child list name>/
      .list.yml
  Attachments/
```

Names are sanitized and disambiguated on disk. Stable identities remain in
metadata. Markdown, list headers and attachment files are authoritative.
Indexes and caches can be rebuilt.

Use **Settings → Library Transfer → Save a Copy** for a ZIP including
attachments, files and Recently Deleted. You can check an export on either
device. To bring it across, choose **Import Library** on a fresh installation
with only its original empty Inbox. Review the counts and alerts, then import.
Each device keeps an independent copy. Import accepts original Lists ZIPs up
to 128 MiB with up to 32 MiB of document text and metadata.

To edit elsewhere, open a document and choose **More → Export Markdown**.
Include details to keep its metadata and revision. After editing, use
**Home → More → Files → Import Markdown** to compare changes. If the original
is unchanged and the edits are supported, you can update it or add a copy.
Updates keep a recovery copy in Recently Deleted. You can also import an
ordinary Markdown file as a standalone note.

To work directly in a folder, choose **Home → More → Files → Open Folder**.
Create folders and Markdown files, or edit an existing file and choose Save.
If another editor changed the file, compare both versions before deciding which to keep.
Choose **Contents** from the file’s ellipsis menu to jump to a heading
or preview a linked Markdown file in the folder without closing your draft.
On Mac, press **⌥⌘O** for Contents and **⌘F** to search the current file.
**Import into Lists** is a separate action.

The Lists library remains inside the app sandbox.
Display preferences and incoming-calendar connection mappings stay device-local.

## Build and test

The active project is `platforms/ios/`. Development uses Xcode 27 and
Swift 6.4 in Swift 6 language mode. Minimum versions for iOS, visionOS,
watchOS and tvOS are 26. XcodeGen
owns project generation and Xcode resolves the Swift packages.

```sh
cd platforms/ios
xcodegen generate
open Lists.xcodeproj
```

Choose an installed iPhone, iPad or visionOS simulator, a supported device or My Mac
(Mac Catalyst) and run scheme `Lists`. Signing requires a suitable development
team. To work with examples in Debug, add `--linked-document-sample-data`
as a launch argument. This selects an isolated sample library. Remove the
argument to return to the ordinary library.

Use the `ListsWatch` scheme for the companion. The Debug argument
`--watch-sample-data` keeps a separate schedule and local queue with all
phone transfers disabled. Use paired devices to test real delivery.

Use the `ListsTV` scheme for Apple TV. In Debug, `--tv-sample-data` shows
an example list and `--tv-preview-request` shows the waiting screen.
On iPhone or iPad, use `--linked-document-sample-data` together with
`--television-preview` to review a simulated request. The system picker
requires real devices on the same local network with the Apple TV default
user’s iCloud account or an account in the same family.

`ListsTests` uses Swift Testing for logic/integration coverage and XCTest with
SnapshotTesting for iOS visual contracts. The logic and integration tests
also build for Mac and visionOS hosts. For iOS, choose an available simulator UUID.

```sh
LISTS_SIMULATOR_ID="paste-an-available-simulator-UUID"
xcodebuild \
  -project Lists.xcodeproj \
  -scheme Lists \
  -testPlan Lists \
  -destination "platform=iOS Simulator,id=$LISTS_SIMULATOR_ID" \
  -parallel-testing-enabled NO \
  test
```

XcodeBuildMCP CLI is also used for builds, tests and driven simulator checks.
Local simulator defaults and the verified interaction workflow are documented
in [AGENTS.md](AGENTS.md). Gesture verification combines focused logic tests
with driven exploration; there is no XCUITest target.

## Repository map

- [Project health investigation](docs/PROJECT-HEALTH-2026-10-30.md): configuration findings and priorities.
- Agent GitHub checkpoints run automatically after verified changes; see `AGENTS.md` and `scripts/agent-checkpoint.py`.
- [Product standard](PRODUCT-SPEC.md): behavior to preserve.
- [Architecture](docs/ARCHITECTURE.md): source map and storage invariants.
- [iOS design rules](design/ios-design-rules.md): current visual contracts.
- [Roadmap](docs/ROADMAP.md): release gates and deferred capabilities.
- [Snapshot guide](platforms/ios/ListsTests/SnapshotTests/README.md): capture
  and reference-review rules.
- [Audit record](docs/AUDIT-2026-10-27.md): cleanup scope and verification limits.

The local checkout is the development source of truth. `dev` is the working
branch and `main` is the stable fallback. Agents save and push coherent,
verified development changes automatically. Task branches get draft pull requests into `dev`. Releases and changes to `main`
require a separate maintainer decision.

## Privacy and license

Lists contains no analytics, advertising or telemetry. See the
[privacy policy](PRIVACY.md) for device permissions and data handling.
[Support issues](https://github.com/SaxonBobart/lists/issues) are public;
keep personal data out of reports.

Licensed under AGPL-3.0-or-later. See [LICENSE](LICENSE).
