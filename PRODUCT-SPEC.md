# Lists Product Standard

Lists is a local-first app for tasks, notes, and events. The product should feel calm, native, fast, and private. The active implementation is iOS first.

This is the single behavior standard for the app. iOS is the source of truth for now; future Android work should translate these same product outcomes into native Android patterns instead of inventing a separate product.

## Product Shape

- One primitive: `Item`.
- Item types: task, note, event. The types share the same `Item` storage shape but expose different control surfaces: a task is text plus a checkbox, a note is markdown text, and an event is text plus a time span.
- Items live in lists.
- The first launch creates just an empty Inbox, including a first capture
  from Shortcuts. Existing libraries keep every item, including any examples
  from earlier versions. Development fixtures use their own directories.
- Lists may have sections.
- Items may have one parent item for sub-item hierarchy workflows.
- Lists may nest under other lists (Apple Notes-style hybrid): any list can hold items and child lists.
- Home stays the starting point on iPhone. On iPad, Mac and Apple Vision Pro the same list tree and
  pinned destinations can stay beside the selected list. The detail starts
  with the default capture list. Renaming or moving the list keeps it selected.
  A narrow window collapses the sidebar into the navigation stack. Quick Add
  uses the default list or the list you drag it onto. The detail's Add
  control keeps its local placement and list-specific defaults. Home's
  Calendar button opens the global Scheduled calendar directly. The button
  works even if Scheduled is hidden. It leaves the saved List or Calendar
  choice alone unless the person changes View As.
- On Apple Vision Pro the window opens with space for the sidebar and the
  selected list. Formatting follows the focused body or table cell in a
  window ornament. Inline editing keeps item controls next to the row.
- Each Mac has its own local library. Opening a managed file uses the
  system Quick Look panel, with Share available for unsupported formats.
  A new installation has no access to a library on another device.
- On Mac, Search stays above pinned lists. Command-F focuses Search or
  Find in Document for the open page. The Format menu follows the active
  Markdown body or cell, including in drafts. It leaves titles, marked
  text and other fields alone. Calendar places Today and its view switcher
  above the dates. Day navigation follows the Show Weekends preference.
- Markdown body text is part of the item, not a separate note system.
- The single link button offers Internal Link or External Link from every
  Markdown editing surface, including table cells. Internal Link uses the item
  browser, then Whole Document or a heading; the current document is eligible.
  Both flows preserve the captured selection, including cancellation. New links
  use relative Markdown paths and GitHub-style heading anchors, with distinct
  anchors for duplicate headings. Legacy UUID links and encoded heading names
  still resolve. Missing documents or headings produce a clear message.
  App-managed item/list renames and moves repair document paths; manual heading
  renames follow ordinary Markdown anchor behavior. While editing, tapping an
  inline link reveals its complete source; moving away hides it. With editing
  inactive, tapping follows the destination. Long-press keeps native text
  selection and offers Open. Web links never fetch remote previews or metadata.
- Photos, video, audio, files, and PDF scans live as ordinary files under the
  library's `Attachments/` directory. New links are relative to their document
  (for example `../../Attachments/<uuid>.png`); older root-relative attachment
  links continue to resolve. Moving documents updates relative destinations.
  Library export includes both Markdown and attachment files.
- The document's top-right paperclip and row paperclips open a full-screen
  attachment browser with Add Files, Open, Move and Delete. Row paperclips sit
  left of the child-item chevron, or in its trailing slot for leaf items.
  Repeated links share one browser row; imports append body links without
  creating top-level rows or changing child expansion.
  Browsing rows omit document body previews. Titles, tags, item metadata,
  custom properties and attachment controls remain available.
- Attachment Delete offers Remove from this document (keep a standalone file
  in the list) or Move to Recently Deleted (recoverable copy). Shared links in
  other documents keep their original bytes and paths. Undo restores the body
  link without leaving a new top-level placement. Markdown backspace only
  removes a reference and keeps its bytes; it does not prompt per character.
- The collection's top-right upload button imports standalone files into its
  managed `.files/` folder. Files share item icon columns, title alignment,
  insets, density and persisted mixed order, without checkboxes or wrappers.
  Open, Move and Delete use shared capsule swipe rails and context menus.
  Move uses the existing shelf and destination rows; drops use item depth
  resolution. Moving into a document makes a body attachment and retains the
  source in Recently Deleted, independently of child-item hierarchy. Move
  Up/Down menus are absent. Repeated imports retain both copies without
  replacing the source. Export retains bytes and ordering metadata.
- On iPhone, Settings → Data → Add Sample Lists creates fresh Packing list and Weekend away examples alongside existing lists.
- Replace Library (Debug) includes an Attachment samples list
  with previewable local PDF/image attachments, child note/task rows, a note
  with attachments and no children, and an unlinked PDF between normal items.
  File moves demonstrates a real file moved between collections. Files are generated offline in the existing
  confirmed replacement's staging library; repeated loads recreate one set.
- The document header has no generic “Note” label. After scrolling past the
  title, a compact title appears beside Back, leaving Attachments and More visible.
  More offers Find and Replace, Copy As and Export Markdown. Copy As shows
  the document link and formats. Selecting text adds a Selection group. Edit groups
  Undo, Redo, Add Attachment, Raw Markdown, whole-item clipboard actions
  and offline Editor Help. Organization groups Type, Priority and Move.
- Standalone attachment references are atomic objects in Live Markdown.
  While editing, tapping the left or right side places the caret at that edge,
  spanning the preview or card. Navigation skips the hidden source; deletion
  or selection replacement consumes the whole reference in one undoable edit,
  without deleting its file. With editing inactive, tapping opens the file.
  Native long-press offers Open and Hide Preview / Show Preview; files without
  a preview offer Open only. Image embeds and standalone PDFs default to expanded
  image/first-page previews. Ordinary image links and other files default to
  compact cards with title, type, size and available local date. Inline references
  remain inline. Presentation preferences are local, keyed by document identity
  and managed attachment identity, survive document moves, and never change
  Markdown. Raw Markdown exposes fully editable source. The keyboard paperclip
  opens its native import menu without ending editing. Blank paragraphs between
  rendered objects retain normal writing lines and carets.
- One audio recording can remain active while writing or navigating. Persistent
  controls offer pause/resume, stop/save, and confirmed discard. Interrupted
  recordings retain a recovery manifest until saved or discarded. Audio is a
  normal `.m4a` attachment; transcription is outside this editor's scope.
- Live prose uses system spelling and autocorrection, with source regions and
  Raw Markdown protected. Equations and Mermaid blocks render using bundled
  offline assets; source remains editable and is retained when rendering fails.
  While editing, tapping a display equation or diagram reveals its source and
  selects only its content. A live preview or the renderer's readable diagnostic
  appears directly below. Moving away collapses successful source. A caret
  inside the closing delimiter stays on its source line; immediately after its
  last character it appears beside the preview. Rapid edits coalesce and stale
  results cannot replace newer source. With editing inactive, results open a
  zoomable view.
- Code remains editable TextKit text, highlighted offline by explicitly named
  languages from the bundled Highlight.js registry. Opening-fence suggestions
  match names and aliases and replace only the language identifier when chosen;
  unknown identifiers stay valid plain text. Native semantic token roles support
  current light/dark colors and future themes. Language detection is never automatic.
- The keyboard toolbar advances five actions at a time and shows part of the
  next icon on nonfinal pages. Footnote lives in Aa; manually written footnotes
  and wikilinks remain supported.
- Raw Markdown keeps table and list source directly editable. Top-level fenced
  code stays literal in Live Markdown: smart list continuation, table detection,
  attachment actions, and prose assistance must not reinterpret code examples. Pasting into
  Raw Markdown or code preserves tabs; spreadsheet-to-table conversion applies
  only in Live prose. Unicode edits preserve complete characters and their exact
  source spelling.
- Checklist taps target the visible checkbox, not wrapped continuation lines or
  blank space below a list. Inline file links target their own visible labels.
  Table structure edits preserve escaped pipes and backslashes in cell contents.
- Return inside a table cell inserts a new line in that cell and grows the row
  while keeping the caret visible. Cell line breaks remain portable `<br>`
  Markdown. Tab and Shift-Tab reveal the next or previous cell. Tab from the
  last cell can add a row. Wide tables scroll horizontally within the page,
  with row actions kept in the margin. Command-Z and Shift-Command-Z in
  a cell use the document's history for text and table structure together.
- Hardware arrows follow visible wrapped lines in prose and long list entries.
  Visual restyling and layout changes preserve the document's Undo history.
- The document menu can copy either the active body/table-cell text selection
  or the whole Markdown body as Markdown, rich text, or plain text. Selection
  actions stay unavailable without a text selection. Table handles retain
  their table-specific Markdown and CSV copy actions.
- Files are the source of truth; indexes and caches are rebuildable.

Moving an item is an in-place mode, not a modal browser. It starts only from an explicit Move action in a row, menu, toolbar, or detail surface; ordinary long-press dragging remains local reorder/nesting and never reveals Move mode. The moving item sits in the bottom shelf while user-list rows become compact destination targets. Move mode temporarily reveals collapsed sections and item hierarchies so valid destinations are not hidden. `None` means top-level in the current list; tapping another item makes it the parent. The shelf persists while navigating to another list. Moving under a parent inherits that parent's section. A parent item moved to another list carries its descendants with it; moving to another list with no parent clears stale section ids, while choosing `None` inside the same list only removes the parent. Starting move mode clears local editing and selection chrome. While the shelf is active, creation controls and search remain hidden. Overflow menus stay available for view and display changes; incompatible list editing, selection, deletion, and creation actions are disabled. Calendar navigation controls sit above the shelf. Section destination targets disappear immediately after placement or cancellation.

Query surfaces, including Today, other smart lists, search, and tags, can preserve the shelf while the user navigates, but destination picking happens in user lists.

List and section edits made from detail screens follow the same subtree rule. Children render under their parent, so storage must move descendants with the edited item instead of leaving invisible stale children behind. A child moved to another list without its parent becomes top-level in the destination; a child that remains under a parent inherits the parent's section.

User lists also support multi-select bulk actions. Bulk moves operate on selected
roots so selecting both a parent and its child moves the parent once and carries
the child with it. Moving a selected child without its parent to another list
makes that child top-level in the destination. Bulk section moves cascade to
descendants, matching single-item moves and detail edits.

## List, Columns, Calendar, and Table Views

User-owned lists can switch between List, Calendar, and Table. A list with one or more
durable named sections also offers Columns. Columns are a Kanban-style
presentation of those real sections: every section is one horizontally
scrollable column, empty sections remain visible, and item hierarchy, inline
editing, completion, swipe actions, selection, and reordering retain their
normal list behavior. Lists without sections do not offer Columns.
Direct child lists remain available in these views through a compact Browse
sub-lists toolbar control beside the ellipsis, independently of date filtering. Its dedicated
hierarchy reveal sits above the entire navigation container, pushing the title
and primary content downward. It reuses Home list rows and persisted hierarchical
collapse/expand state. A deliberate pull from the top or the toolbar control reveals it;
A thin separator distinguishes it from the main screen.
Done or the toolbar control closes it without replacing the mounted list. Nested and empty
collections open in the existing navigation stack; keyboard editing closes it.

Scheduled, Flagged, Reminders, Alarms, Completed, All, and Tags can switch between List and Calendar,
but never Columns. Today and Search are list-only. A query's visual grouping is derived and must not be
mistaken for durable list sections.

Today shows the weekday and date once in the navigation bar. Name the
Today section only when it follows Overdue. Keep the list of origin and
any specific time on the row. Show the alert time when a bell alone would
leave it unclear. A passed alert is labelled without implying that a
notification was delivered. Overdue items retain their date. All-day ranges end on
the last included day even though the stored end is exclusive.

Calendar is a local projection over the same Markdown documents, not a second
database or an external calendar account. Scheduled is the single global dated
smart list and switches between List and Calendar; a calendar opened from a
user list or another query keeps that surface's scope. Calendar offers actionable
incomplete overdue items through the tray button. On iPhone and iPad, the
bottom controls run from the right edge inward in the order Add, Today,
Overdue, then the layout picker. The round tray button has a native badge.
On Mac the tray and its count sit beside Add in the top bar. The tray stays
visible at zero, with the count hidden. It opens a dismissible inbox with
Overdue and Invitations. Invitations stays empty until calendar sync is available.
Historical non-completable events do not become overdue. Calendar navigation is Year → Month → Day, restored independently for
each surface while navigating. Each calendar's overflow menu has a Default Calendar
View submenu: Month (the default), Year, Single Day, Multi Day, or List. This per-surface
choice applies once on opening, never on return from an item or sheet. Backing
out through Year does not change the opening choice. Year scrolls continuously through
three-column mini-month grids, with centred year headings and no view switcher.
Only the current year uses the accent colour; the current-year button animates
back to it. Mini-months show dates without event dots or event-index lookups.
The year fits above the bottom controls at standard text sizes on tall
phones and grows vertically in shorter windows or at larger text sizes.
Narrow windows use two columns at accessibility sizes. The system
calendar determines the months in the year. Selecting a month expands it
in place. Returning to the same month keeps the selected day. A different
month opens on today when possible and the first day otherwise. Reduce
Motion skips the zoom.
Month List has a large month-only heading. A combined top-left back button shows
the parent month (for example, “September”), or the year in Month, and walks Day/List → Month → Year → out of Calendar.
A screen-edge back swipe exits Calendar directly, independently of those levels.
In Year, the same `1.calendar` button jumps to the current year. The month header and
weekday row use a faint blur of the real neighbouring month grid over the system
background, keeping dark mode near black. Date circles have clearance from week dividers. Page
settling preserves the destination grid without a second fade or blank frame. Vertical grid
swipes page one month, preserve the selected day number (clamped to month length),
and can reverse to cancel; the heading updates when the adjacent month becomes
dominant during the drag. The selected-day list scrolls independently. A date tap
selects it; a 0.25-second hold gives selection haptics and opens the remembered Single Day, Multi Day, or List layout.
Back from that level returns to Month without making later date taps drill in.
Today stays within the current level. On iPhone and iPad it uses the `1.calendar` symbol.
The circular Day switcher on these devices sits at the left of the group and contains Single Day,
Multi Day, and List. Month offers Compact, Stacked, Details and List.
Compact shows markers. Stacked shows one bar per visible item in its list
colour and counts any remaining items. Details shows titles and a count
of the remaining items. Tapping a date in any of these overviews opens
the remembered day layout. Month List keeps the date tap and hold gestures.
On wide windows it places the selected day beside the month. Activating the
day heading opens the remembered layout. When the full grid cannot fit,
weeks scroll within the grid and arrows change months. Otherwise vertical
swipes page the month. Markers (Dots/Counts), weekends and week numbers
live in the more menu. Stacked uses its own bars. Navigation
and display choices remain device-local, with legacy view preferences migrated.
Calendar hides section management, sorting, and past-event commands from its
overflow menu.

List is a bidirectionally expanding list of populated days rather than a
month-bounded page. Multi Day fits two to seven day columns to the actual window
width (approximately 170 points per column after the time gutter). Legacy
Multi-day preferences remain compatible. Single Day always shows one column.
Today's timeline date heading is red. One fixed gutter divider stays visible
through paging and vertical bounce; it does not overlap a second canvas divider.
Timeline scrolling settles on individual days; fast flicks can travel through
several days. Reversing a drag back to its origin can cancel the change. Day
headers, all-day items, and timeline columns move together under the finger;
time labels and vertical scroll position stay fixed. A selection haptic fires
when the scroll crosses into another day, including before release.
A divider separates the week strip from the timeline; no divider sits above
the date strip. At each day-crossing haptic, the visible-range capsule animates to its next
position with a directional stretch and settle: right end when moving forward, left end when moving backward. The old selection circle disappears immediately and the new circle
quickly grows from zero size; selection does not track fractional finger movement.
The gutter divider remains fixed during paging, and vertical day boundaries
continue through the space exposed by vertical overscroll.
All-day band height interpolates with horizontal movement. Settling respects
Reduce Motion.
The timeline retains its tappable week strip and full visible range. All-day rows
use the item's type icon: task circle, note symbol, or event calendar.

Calendar entries preserve event spans and all-day/multi-day behavior. Timed
tasks and notes are time markers, not duration blocks; a deadline near
midnight does not appear on the following day. Only events reserve time. Staggered overlapping events retain their width and
layer later cards with a small left inset; simultaneous or closely spaced starts
retain separate columns so their titles remain accessible. This comparison uses
the visible start within each day, including overnight continuations at midnight.
One tap opens an item. A deliberate hold selects it, highlights the active day,
and exposes small event start/end handles at the top-right and bottom-left.
Movement and resizing follow the finger continuously, preview a quarter-hour
time, and snap on release with one save. Pickup and release of an event or
resize handle give haptic feedback. Releasing a resize keeps the event selected
with its handles visible until the user taps outside. Selecting an event also
shows an anchored native Cut, Copy, Delete, Duplicate, Paste edit bar with secondary actions in system overflow; it hides during handle dragging
and returns on release. Delete uses Recently Deleted; repeating items first offer this occurrence only
or this and all future occurrences. Deleting just the current occurrence advances
the same document without marking it completed or missed. Resize handles stop at the displayed day's
midnight boundaries. Vertical edge scrolling accelerates with proximity and
hold duration, resetting when the finger leaves the edge. Events can move between day columns;
holding at a horizontal edge reveals adjacent dates, and vertical edges scroll
the timeline. Canceled gestures and canceled recurrence choices do not save.
Tapping outside exits selection. Dates and times remain editable in details.
Current entries can also be dragged to another day in Month.

All-day items appear as compact pills in a shared, bounded band above the hours.
Hour labels use short localized times, centered on subtle gridlines, with space
before midnight. All-day spans retain their existing exclusive-end semantics.
A short hold in empty timeline space previews a one-hour event centred under
the finger, clamped inside the day. The first small movement gives haptic feedback;
release opens creation. The floating Add button opens Event creation
directly on the selected day; the sheet still supports changing item type.
Changing views preserves the selected date. Today returns the timeline
to today and the current hours.
Creation still opens Quick Capture so every normal field remains
available. Entries open the same detail screens, completable entries use the
same completion rules. Copy and Duplicate retain repeat schedules and create independent documents.

Recurring documents remain one durable Markdown document. The default calendar
shows only the next occurrence; Settings can opt into every recurrence in the
visible range and can independently show completed or missed occurrence
history. Projected occurrences are virtual and never create documents merely
because they are visible. Rescheduling the current recurring occurrence asks
for Only This or This and Future; Only This detaches a one-off
document and advances the source series. Completion history remains off by default. Opening a projected or historical occurrence shows its own
date and an explicit action to open the original item, so editing the source
cannot be mistaken for editing that occurrence.

Calendar Settings can hide item types, completed items, completion/missed
history, weekends, week numbers, and individual lists from the global
calendar. These choices only change display; they never rewrite item
frontmatter. Lists does not implement shared calendars, invitee responses,
availability, Exchange/CalDAV accounts, or holiday subscriptions as part of
this local planner.

## Shared properties and saved database views

An existing list owns field definitions and named List/Columns/Calendar/Table
views in `.list.yml`. Field kinds are text, number, checkbox, date, select/status,
multiselect and URL. Values keep their portable string representation and are
validated/compared using the declared type. Unknown future type names are retained
without coercion. Shared field identity, not a display name, binds typed values.
Legacy text names unify only when unambiguous; the original property id and
unknown YAML survive binding and renaming. Cross-list moves carry type/options
so a destination can reconstruct fields without changing values.

Select and multi-select options may carry a color name. Uncolored options use
the automatic palette. Changing colors leaves option IDs and stored values
intact. Rows display selected options as badges and boolean values as checkboxes.

Named views retain visible columns, All/Any filters, ordered sorts and grouping.
New Items lets each view start with a note, task or event, or follow Settings.
A single required note or task filter supplies the type. Choosing a date on
the ordinary schedule calendar retains the selected slot and capture type.
The full capture sheet shows editable values suggested by the view. Pasting
keeps existing categories and properties unless explicitly changed.
The editor summarizes these settings and shows how many items match. In
Properties people order or hide fields. Title stays first. Saved List and
Columns rows show the chosen values beneath the title in that order, omitting
blank values and the grouping property except for custom checkboxes,
single-select and multi-select fields. Tap these directly in lists and boards,
including when the value determines the column. Filter and Sort have
separate controls. A saved select filter displays its option whether the file
contains a name or a stable identifier. Calendar shows the date source and
filters. Switching layouts preserves the other settings. A blank name on a
new view uses the layout name with a number when needed.
On iPhone each list starts with one List view. More offers New View,
Edit View, Duplicate View and Edit Properties. Tabs appear with a second
view. Tap the current tab or hold a tab to edit, duplicate, move, set the
default or delete it. The views share items and keep their own filters,
sorts and grouping. A plain List keeps inline editing and dragging.

On iPhone, tapping a title in a list, board, table, smart list, tag or
search result edits it inline by default. Open beside the title saves changes
and opens the item. Settings → Lists → Title Tap can open items immediately
or set the behaviour by item type. Editing leaves list headers in place.
Calendar blocks and document links retain their navigation gestures.

Opening an older list does not rewrite it. Its first view edit saves the
base List alongside the existing named views. The default opens on return
unless a link requests another view.

On other platforms, the selected view is device-local. A list without saved views begins with its
contents. More → View As offers the layout, Edit Properties and New View.
Once a list has a saved view, tabs under the title show All, the saved views
and a plus. Tap the current tab or hold any tab for options. All controls the
base layout and properties. Saved tabs offer Edit View, Duplicate View, Edit
Properties and Delete View. A duplicate is a draft until saved and shares
the original items. Switching tabs never changes the base layout. On the ordinary
List surface the tabs scroll with the list beneath the large title. A saved
List view keeps its tabs above the filtered rows.

Select in List temporarily opens the standard selection controls from a
saved view, Table or Calendar. Done returns to the chosen view. Connect
Calendar lives in the sidebar menu. Item rows use the same date wording as
Table cells.
In Table, the item count offers Copy as Markdown and Save CSV. Both use
the matching rows in their displayed order and the visible columns. A
parent shown only to provide context is omitted. Collapsed rows, new-item
drafts and the rest of each document stay in Lists. Date-only values use
the local calendar day. Timed entries use ISO 8601. If a spreadsheet
could read a value as a formula, Lists asks before adding a leading
apostrophe to that text in the CSV. The original is unchanged.

Home → More → Files → New List from Table accepts a CSV, a tab-separated
table or a single Markdown table from a file or pasted text. Use UTF-8,
unique headings and up to 1,000 rows, 40 columns and 4 MiB. Review the
title column and properties before creation. Each row becomes a separate
note in a new list with a saved Table view. The original file stays intact.

Text is the default, including for numbers with leading zeros. Choose
Number, Date (YYYY-MM-DD), URL, Checkbox or Select to interpret a column,
or Skip to omit it. Columns named Due or Type still describe the row.
They cannot schedule reminders or change a note into another item type.
An invalid value or unreadable row stops the import before anything appears.

Each Table group ends with an inline New Item line. Return or the checkmark
adds the confirmed title to that group and keeps the line ready for the next.
While a property is being typed, valid changes save immediately. The row keeps
its place until editing ends, then the view applies its filters and sorting. An unsaved
title survives scrolling away and back in the same view. A required category such
as Status is Shortlist carries over to new rows when the value is unambiguous.
An explicit column takes precedence. Filters never supply prices, dates,
reminders or completion. A row excluded by the current view still saves,
with an Open action in the footer. Table rows take actions from press-and-hold (the
List row menu), because horizontal swipes scroll the table. Date cells read
Today/Tomorrow/Yesterday, a weekday within a week, else a short date, with the
start time when timed; overdue dates are red. Table opens documents from titles and edits
other cells through shared value, schedule or metadata editors. Subitems expand
beneath parents; filters retain ancestor context. Saved Columns can group by a
section, item metadata, select/status or checkbox field. A new Columns view
uses the first select/status field if present. Empty columns remain available
for adding and moving items. Subitems follow their root. Each saved column ends with the same
inline New Item line, which sets that column's value. Drag a card or hold it
and choose Move to Column to change that value. The menu brings the
chosen column into view. Swipe across cards to scroll the board.
A saved Calendar view can place items by a date property.
Items with a value appear all day on that date, once, without simulated
reminders or repeats. Adding, pasting or moving onto a day sets that property.
The actual schedule stays separate. Copying uses the original document.
A missing date field offers Edit View. Group changes do not manufacture
list sections. Regular section-based Columns retains its existing
interaction model. Deleting a view never deletes items or values. Formula,
relation, rollup and remote collaboration features are not included.

## Storage

The iOS app stores data in its app sandbox:

```text
Documents/Lists/
  <list name>/
    .list.yml
    <item title>.md
    <child list name>/
      .list.yml
      <item title>.md
```

Each item file contains YAML frontmatter and a Markdown body.
Titles stay intact when filenames need shortening. Leading spaces and
periods cannot hide a page. A document called `_draft` reopens normally,
while underscore-prefixed helper files remain outside the library.
A top-level list called Attachments gets its own folder separate from
the app's media, even on a case-insensitive disk.

Important rules:

- List folders are named by sanitized display names; the list's stable id lives inside `.list.yml`. Renaming or reparenting a list physically moves the folder. Filesystem-illegal characters are replaced with `-`; sibling-name collisions auto-suffix `(N)`; the empty name falls back to `Untitled`.
- Nested lists sit as sub-folders alongside the parent's item files. Each nested folder has its own `.list.yml`. Depth is unlimited. Parent linkage is stored as `parent_id: <id>` in the child's `.list.yml`.
- `.list.yml` stores list metadata.
- Item files use sanitized display titles such as `Project notes.md`; the stable
  item id lives in frontmatter. Renaming or moving an item writes the new file
  before removing its previous path. A colliding imported filename is preserved
  and the new file receives a numeric suffix instead of being overwritten.
- A list parent id that is missing, points to a deleted parent for an active list, is self-referential, or points into the list's own descendant subtree is repaired to root rather than creating an invisible or cyclic sidebar tree.
- Active items loaded with missing parents, deleted parents, cross-list parents, or stale section ids are repaired into a visible hierarchy and written back. Active items found inside a tombstoned list are tombstoned with that list.
- Soft-deleted data uses tombstone fields so deletes remain explicit and recoverable. Deleting an item cascades to live descendants, and restoring that item restores descendants deleted by the same operation. Deleting a list cascades to descendant lists and live items inside those lists. Restoring a list restores descendant lists and live items deleted by that list operation. Restoring an item whose parent or list is still tombstoned detaches or moves it to a safe visible place, with restored descendants following that item's live list/section. Restoring a child list whose parent is still tombstoned detaches the child to the sidebar root.
- iOS storage is not Files.app visible and is not iCloud Drive backed.

### Transfer a library

Settings → Library Transfer saves or shares a ZIP containing the private
library, including attachments, files and Recently Deleted. Any device
can review an original Lists export. Review shows the top lists, counts,
calendar copies and items with alerts. Selecting a ZIP changes nothing.

Only the original empty Inbox can receive a whole library. Confirming
imports the reviewed copy with its document IDs, hierarchy, saved views,
dates, reminder settings and recovery dates. An existing library or any
extra files block replacement. Copies evolve independently. Permissions,
accounts, connections and display preferences remain local. Granted alerts
may fire on both devices. For one document, use Import Markdown.

Import accepts the ZIP layout written by Lists up to 128 MiB. Documents
and metadata have a 32 MiB total limit and a 4 MiB limit per file.
Damaged, ambiguous or repacked archives and unresolved recovery records
are refused. Keep the source until the copy has been checked.

### Edit a file outside Lists

More → Export Markdown on a document saves its Markdown body alone or a
document with details. The latter includes the ordinary YAML header and a
revision comment. Links remain links. Use Settings → Library Transfer for a
complete snapshot with attachments.

Home → More → Files → Open Folder shows the chosen folder, its
subfolders and Markdown files. Each folder loads when opened. New Folder
creates and opens one subfolder in the current location. It never replaces
an existing file or directory. A newly created file opens ready to type.
Reopening a file keeps the keyboard hidden until editing starts.

Files open as UTF-8 source up to 4 MiB. Save updates only that file. Existing
comments and unknown YAML remain ordinary text. A changed file opens a
comparison. You can keep editing, load the other version or save a copy.
Back returns to the containing folder and offers to save or discard edits.
Escape on Mac also protects unsaved changes. Restore Previous Text is
available while the file stays open. Closing the folder ends access.

The file’s ellipsis menu includes Contents. It lists headings and relative
Markdown links in the current draft. Selecting a heading briefly marks its
first line and moves the caret without selecting or replacing text.
Opening a linked file shows a read-only preview with Find. A matching
fragment scrolls to its heading. Lists reads the target only on request.
The preview cannot follow aliases or leave the selected folder, and the
draft stays open with unsaved changes intact. On Mac, Option-Command-O
opens Contents in the source editor. Command-F searches the visible file,
including a read-only preview. Closing the folder returns search to Lists.

Home → More → Files → Import Markdown previews one UTF-8 file up to 4 MiB.
Import into Lists from a saved file uses the same review. Plain
text becomes a note named for its file. Unrecognised or incomplete headers
stay in the note. A copy has a fresh identity and keeps text, tags, dates
and values. It starts independently of any parent, completion, series,
account or alert. Selecting a file alone never changes the library.
When a Lists document is copied into another list through Files or the
clipboard, recognised links to documents, lists, views and attachments
are made relative to the new folder. Local heading links stay local.
There is no assumed source folder for text-only imports. Links in code
examples keep their original spelling.

For the same unchanged original, people can compare text, review changes
and choose Update Original or Add Copy. Updates support title, body, tags,
priority, flag, validated property values and simple dates. Editing a series
or active alert's schedule, changing identity or ownership, or a stale or
missing revision leaves only the copy option. Linked calendar originals
are also copy-only. A second check protects intervening edits. A recovery
copy in Recently Deleted precedes an update and carries no active alerts.

## Tasks

Tasks have a checkbox state, optional due date/time, optional early reminder, priority, flag, tag, list, section, and markdown body.

Completion hides tasks from normal active views unless a completed view or show-completed mode is active.

## Supported item types

Tasks, Notes, and Events are the supported item types. Document metadata remains round-trippable.

## Recently Deleted

Recently Deleted uses a grey accent and native Lists, Items and Files tabs.
Home counts entries in all three tabs. Opening Recently Deleted selects
the most recent deletion or an unfinished recovery. Restoring an entry
keeps the selected tab in place.

Whole-list deletions keep their sub-lists and contents together in Lists.
An item deleted before its list remains a separate entry in Items. Deleted
item subtrees stay together under their root. Untitled documents display
as Untitled. Lists and items support restore, confirmed permanent deletion,
recovery retry and 30-day retention. Files supports restoring individual files.

## Quick Capture

Add opens one draft in the chosen list, section and calendar slot. On iPhone
New Item opens at half height where space allows. Tap the title to type.
Swiping up expands the sheet before scrolling its contents.
The destination and quick actions share a row when space allows. The Section
icon opens the picker and the chosen section name appears below the row.
The calendar button edits date, time, reminders and alarms. The date, alert, priority and flag use the same compact line as list rows,
with tags directly below. Tap a scheduled date to edit it. Events also offer
Completable. A due date can be silent. Choosing
a reminder sets an explicit alert and shows the time after any early offset.
Past reminder times show a warning. Event starts with its span, All Day and
Reminder. Moving the start keeps the duration.

From Today and Scheduled, a new task or note starts with today's date and
no alert. From Reminders and Alarms the draft shows an alert one hour
ahead. A calendar slot supplies its own day and time. Alarms requires a
time and explains regular notification delivery. Flagged starts flagged
and Notes starts a note. These defaults are editable. They apply only to
the initial blank draft and never override a copied item's own settings.
Cancelling an untouched draft needs no confirmation.

On iPhone a blank note starts with just a title field. On other platforms
the live Markdown body starts visible. Return moves into a visible body.
A multiline title paste reveals the body and puts the following paragraphs before
existing notes. A body-only note uses up to 72 characters of its first
nonempty line as its title and keeps the original body. Changing type keeps
text, destination and chosen dates. Visiting Event alone leaves an undated
task or note undated on return.

Link inserts a URL, document or heading at the selection. The paperclip
accepts photos, videos and files. Pasted images also stage in the draft.
Unsaved files preview from private temporary copies. Saving brings only
referenced files into the library. A note containing just an attachment
uses its label as the title. Changing lists rebases relative links.

The list stays visible. On iPhone the list's custom properties can collapse
independently. Other platforms use Details for additional fields.
On iPhone the checkmark offers **Add** to save and close or **Add and Open**
to save and open the document. Paste appears for a copied Lists item and
loads it into the draft without saving. Replacing a changed draft
with a copied item requires confirmation. Pasted edits preserve custom fields,
unknown frontmatter, and exclusions for an unchanged recurrence rule.

### Shortcuts and Siri

Add Task, Add Reminder, Save Note and Add Event require authentication.
Each uses the chosen list or the current capture default and returns a local
link to the new document. List choices include their parent path. An explicit
destination that disappeared fails instead of silently filing elsewhere.

Add Task can set a due date without an alert. Add Reminder requires a future
time and notification access. If delivery is quiet, summarized or unconfirmed,
the response says so. Save Note preserves the supplied Markdown. Timed events default
to one hour. All-day events include the chosen last day.

Read Today and Complete Task require authentication. Read Today gives counts
and up to three titles with times, omitting notes, finished work and private
body text. Complete Task uses the full task name, offers distinct matches and
requires confirmation. An ambiguous match or a change during confirmation
leaves the task alone. A repeating task advances one occurrence.

On Mac, add Lists actions to a custom shortcut in Shortcuts. On supported
devices the app also provides ready-made shortcuts.

Show Today and Show Calendar work without a pinned tile. Keyboard commands
open Today (⌘1), Calendar (⌘2) or a new task (⌘N), note (⇧⌘N) or event
(⌥⌘N). Home, smart lists and these commands share the Default List setting.
Opening from a document keeps its place on Back. A request waits for a sheet
or move to finish. A link can open a blank draft and cannot save it.

### Apple Watch

Open Lists on Apple Watch to request a day summary from the paired iPhone.
Today, Overdue, upcoming dates and recent undated tasks in the default list
show bounded results and indicate any additional items on iPhone. The watch
keeps the last update time. It receives no document bodies or attachments.

Add a task, note, timed event or reminder to the iPhone’s current default
list. Swipe to complete a task or open it and choose Mark Complete. A
stale action cannot check off a newer version or the next occurrence.

Changes wait on the watch for confirmation from iPhone. The iPhone
schedules alerts. An expired reminder or disabled notifications leave
the text on the watch for review. Choose a new time for an expired
reminder or explicitly save it as a task. Quiet, summarized and
unconfirmed alerts stay visible in Changes.

### Apple TV

Choose a device on Apple TV. In Lists on iPhone or iPad, check that the
numbers match. Choose one list, review the preview and tap Show. The
preview includes up to 50 open top-level tasks and events, with their
section, flag and start or due date where present. For lists with saved
filters, the first filter and its sort apply by default. Choose another
filter or All Open Items in the preview. Include Note Titles is off by
default and turns off again when you change filters.

Select a row with the remote to read a long title. The display stays
read-only and changes to the original list never expand the preview.
Stop from either screen. Putting either app in the background ends
the session. A lost connection clears the display after a short timeout.

### Widgets and controls

The small widget shows the current month and opens Calendar. When the
background is removed or the text needs more space, the date takes priority.
The medium widget adds Today and blank task, note and event drafts. At a
distance, the visionOS widget simplifies to the date. Lock
Screen date widgets open Today. The three iOS Control Center actions each open a
blank draft after authentication. Settings → Siri & Widgets opens Shortcuts and explains the available actions. Widgets never receive item titles, counts or notes.

## Shared item actions and clipboard

Whole-item menus share Details, Flag/Unflag, and Delete in a native three-action
header. In an open document, Contents occupies the Details slot. Applicable
completion, scheduling, priority, Move, and clipboard actions follow.
List, Columns, query rows, calendar rows/all-day entries, and detail menus
use the same action provider. Markdown/text-selection menus remain content-specific.
Ordinary drag still reorders; Move is explicit.

Move mode accepts top-level and parent-item destinations, named or uncategorized
sections in List and Columns, and calendar dates/time slots. Section moves cascade
the destination list and section to descendants. Picking a calendar date preserves
the time and event duration; a time slot changes the start explicitly. Calendar
Move uses direct date taps, without a destination toolbar or top-level/All Day menu.
Today and the view picker remain available for navigation without committing a move. Menu edits such
as Flag refresh the visible row immediately without requiring navigation.

Copy and Duplicate include children and attachments, remap identities and parents,
retain recurrence and clear completion history. Cut
prepares the clipboard before recoverable deletion, removes immediately, and offers
Undo Cut. A successful first paste moves/restores the cut identities; later pastes
make independent copies. Calendar recurring Cut asks This Occurrence or Entire
Series; one occurrence becomes a one-off. Cancelling changes nothing.

List Paste inserts beneath the held item at the same hierarchy level/list/section,
preserving dates and the active sort preference. Empty lists offer Paste in their
more menu. Query Paste opens a creation draft to resolve its list. Ordinary calendar
Paste keeps the copied date/time and uses that calendar's list, or the valid source
list followed by Inbox for global calendars. Empty-slot creation offers explicit
Paste into the draft, moving the start to that slot while retaining event duration,
child schedule offsets, reminder offsets, and repeat rules. Cancelling the draft
creates nothing. Clipboard attachments survive Cut; other apps receive portable
Markdown. Browsing checks clipboard types without reading its contents.

Timed tasks have a tinted row, completion circle, title, and exact time. Their
minimum 44-point height grows with text size and participates in collision layout;
it never becomes a stored duration. Their top edge marks the scheduled time and
they have no resize handles. Event edges match their time coordinates, the accent
strip shares the card's outer corners with a flat inner edge, and the selection
outline stays inside the same bounds. Menu dismissal preserves selection; touching
a handle hides the menu and releasing restores it. Outside taps exit selection.
Month List and calendar List show reminder, alarm, flag, priority, and recurrence
metadata when present, without section labels.

## Notes

Notes are markdown-first items without a checkbox. In item rows, a note shows
a leading document glyph in the same column as a task checkbox; tapping the
glyph or the text opens the document. Attachment and child controls remain separate.

## Item Detail (document page)

Tasks, notes, and events open **full screen** as **one scrollable document**.
The title and Markdown body edit in place. Edits apply live.

Behavior worth preserving:

- Presented full screen (not a card sheet). The **leading back button** leaves
  the page; the nav-bar **check dismisses the keyboard** (it does not close the
  page). The body text sits at the page's **left margin** (Apple Notes style),
  not indented to line up with the title.
- The leading control only appears when it is *functional* — the checkbox of a
  task or a completable event, using the same geometry as a list row's checkbox.
  A note or plain event hides its decorative glyph (the type is available in
  Organization) so the title sits flush at the margin.
- On iPhone, list and section controls sit above the title. Dividers separate
  properties, title and body. Dates and status use the list row presentation
  above tags. More contains Details. The paperclip handles attachments.
- On other platforms a plain note starts with the title and writing area. An empty task or
  event body invites the user to Add Notes. Show Details reveals the same
  tools for all three. Keep schedules, active flags and priorities, saved
  tags and custom values visible and editable when the tools are hidden.
  Empty fields wait in Show Details. Clearing a visible field keeps it
  available until the next visit or Details toggle.
- On an open task with no schedule, Remind Me offers the same shortcuts as
  capture. A preset applies immediately. Custom and date-only choices stage
  the change until Done. Never replace a newer schedule with a first alert.
- One fixed, icon-only rail provides Flag, Priority, Tags, Move and item
  Type, with 44-point targets. Show Date & Time here when the page has
  no schedule control. Narrow layouts put Move/Type in More.
  Scheduling uses blue when configured, Flag orange when enabled, and priority
  yellow/orange/red for low/medium/high. Move uses the shared placement shelf.
- A scheduled document shows a tappable value with the actual date or event
  span. The same row identifies a reminder, shows a separate time for an
  early alert, and names the repeat rule. The all-day end picker and summary
  show the last included day. Storage keeps the exclusive end.
- Tap saved tags or press Shift-Command-T in a document body to edit tags
  beneath the title. Saved tags display without an empty placeholder.
  Ending an empty edit collapses the row.
- Plus opens one compact property-creation sheet with name, type, options and
  initial value. Existing simple values edit inline; dates and select values
  use one live contextual picker. Failed input remains available for retry.
  Valid inline edits survive cell removal and navigation without a blur callback.
  Text supports line breaks with Return; number and URL fields use Done.
  The title has no keyboard accessory; the body retains Markdown tools.
- Table uses list-style leading task controls, event symbols, plain document
  titles and property-type header symbols. Both axes stop at content bounds.
  The header stays visible. At ordinary text sizes and widths of at least
  300 points the title stays visible as properties scroll. At accessibility
  sizes the title scrolls away so a single property can fill the viewport.
  Focusing a partly obscured text, number or URL field reveals it. Whole
  numbers use local digit grouping when idle and retain plain editing text.
  The footer shows the item count and a compose button for Add with Details.
- Custom properties retain stable per-item ids, names and string values in
  optional `custom_properties` frontmatter. Shared field ids and type/options
  descriptors are optional additions. Unknown top-level and per-property YAML
  survives edits. Unsupported blocks remain preserved and editing disabled.
- More → Related Items opens the item's hierarchy as a bottom sheet when it
  has ancestors or children. It shows the ancestor path, current item and direct
  children; selecting another item opens its document. There is no separate tree pill.
- Link → Live Preview inserts a standalone reference into the body. An
  item opens its original document. Its circle completes the original task
  or completable event. Undo restores a repeating item's previous occurrence
  and preserves later writing. A normal Markdown checkbox stays local.
- A list preview shows up to three matching items. The heading opens that
  list or saved view without switching the user's preferred tab. The source
  document is omitted. Previews never expand another document's body.
- Change Preview replaces a reference, including a missing target. Show as
  Link returns to an ordinary link. Remove Reference edits only this page.
  These actions never change an item's list, parent or children. In Source
  mode the reference is an editable relative Markdown link.
- Contents is one tap away on longer pages, pages with headings and
  documents with a parent or children. More → Contents also opens the
  outline, links and find. Outside iPhone it also includes attachments. The outline shows the
  parent above the title and direct sub-items below the headings.
  Related Items shows the full chain of parents. Choosing an open parent
  or child returns to its nearest page on this document path. A link to
  another list starts a fresh path.
  Folding a heading in Contents hides its descendants there and leaves the
  text intact. Readers can jump without opening the keyboard. While writing,
  jumping to a heading places the caret at the end of its first line.
  Following another document and going Back restores the previous reading
  position or editing selection. Code samples do not create backlinks.
  On a wide iPad, Mac or Apple Vision Pro window, Contents can stay open beside the document as you write.
  Heading changes update the outline after a short pause. Folds follow
  heading anchors through edits. Option-Command-O toggles Contents.
  Compact windows use the same sheet as iPhone. Find shows each match in
  context and selects the corresponding text in the original.
- Return in the title hops into the body; property controls stay on the page.
- An open page saves only the text and properties you change. A newer date,
  completion or other unrelated edit survives typing, changing a flag and
  opening or closing the page.
- Leaving a new, untouched inline row blank cancels it without adding a
  Recently Deleted entry. An edit, alert or child protects the document.
  Clearing a saved title inline keeps the previous title and its children.
- During inline row editing, the trailing affordance for these types is a
  **document glyph** ("open as a page"); the open-the-page actions are labeled
  **"Open"**.


## Events

An event is a calendar block: it **always has a start (`due`) and an end (`end`)** — there is no point event. When an item becomes an event (or older data arrives without an end), the app seeds sensible defaults (next top-of-the-hour start, +1h end) and won't let the start or end be turned off. Event fields are deliberately calendar-shaped: start, end, all-day, recurrence, and reminders describe time directly instead of encoding event behavior as task metadata.

The defining difference from a task is what *not doing it* means:

- A **non-completable** event (the default) has no failure state. When it passes, it is simply *past* — never overdue, never "completed", no fading or nagging. It appears in Today on its day (or while a multi-day span overlaps today) and then drops out. Rows show a calendar glyph.
- A **completable** event ("pick up the cake, 2–3pm") behaves like a task: checkbox in the row, goes overdue if it passes unticked, hides when done. Completability is opt-in through the Completable property.

Converting any type into an event makes it a **non-completable** calendar event (the glyph becomes the calendar); any checkbox/done-state is dropped.

Recurring completable events spawn their next occurrence on completion (like tasks), preserving the span's duration. Reminders fire at the start (with the usual early-reminder offset).

On-disk fields: `end` (day-string when the event is all-day, like `due`) and `completable` (written only when true). The file format still tolerates a missing `end` for backward compatibility, but the app backfills one on open. Unknown type names currently decode using the Task fallback.

### Past events roll off the list (but not the calendar)

The guiding split: **actionable things never auto-hide; things that already happened can.**

- A **past calendar event** (a non-completable event whose end has passed) is not "missed" — there's nothing left to do, it's just over. Once it has ended it **rolls off the list at the end of its day**: events that finished earlier today stay visible through today, then drop out tomorrow. They are never deleted.
- **Actionable** items — overdue tasks, and *completable* events you didn't tick — are unfinished, so they **never roll off**; they persist (overdue styling) until completed, exactly like today.

This is the product split: active item surfaces are "what needs me now + the rest of today," not archives of old events.

A per-view **"Show Past Events"** toggle (default **off**) sits beside "Show Completed" in the overflow menu of user lists and the smart lists (Scheduled / All / Flagged / Alarms). Turning it on surfaces rolled-off past events in that view. It is intentionally **not** on the Today smart list — Today is the current-action query, and dumping last week's finished events there would defeat its purpose.

## Smart Lists

Smart lists are queries over items, not stored collections.

Current smart lists:

- Today
- Scheduled
- Notes
- Flagged
- Reminders
- Alarms
- Completed
- All

Reminders shows items with Reminder enabled, using a bell symbol and the shared completion/deletion visibility rules.

Notes shows the original notes across lists, including child notes. A
task or event with body text stays a task or event. Each result shows the
list and date. Recent writing is grouped by day or period, most recently
edited first. Date Added groups by creation time, Title gives a flat list.
Search Notes checks titles, text, tags and readable property values. It
ranks exact titles first and keeps the original sort when cleared.
The plus starts a note in the default capture list. Changing the item's
type updates the query.

New Home layouts pin Today, Scheduled, Reminders, Notes, Flagged and All.
Completed, Tags and Alarms open from More. Edit Pinned Lists can pin,
unpin or reorder any of them. Upgrading keeps the existing pins and order,
with Notes under More. Tags opens the tags overview.

Smart-list behavior should stay consistent across regular list views, search, tags, and other clients.

Rules worth preserving: sub-items obey the same visibility rules as top-level items (the All tile count must equal what the view shows); passed non-completable events leave Today without ever reading as overdue or completed; Today's Overdue section is only unfinished actionable items.

In Scheduled, the Overdue section is only for unfinished actionable items. Past non-completable events shown through "Show Past Events", and completed dated items shown through "Show Completed", remain grouped by date rather than being labeled overdue.

## Tags

Tags are plain strings attached to items. Tags may be shown as chips and grouped in a tags overview. Keep tag behavior lightweight until a larger taxonomy is deliberately designed.

Tags are item metadata, edited through tag controls. Literal `#word` text in a title or markdown body remains document text; it does not create or remove item tags.

The sidebar Tags tile, tag chip set, tag chip counts, and tag-scoped rows show active work only: deleted items, completed items, and rolled-off past calendar events do not count, except while a just-completed row is briefly fading out.

Home Search starts from the bottom-left button and opens a top glass search field
with a separate Close button and keyboard focus. While empty, the home screen stays
visible and unblurred underneath, without being rebuilt on open or close. Typing shows ranked results on a solid system background (black in dark
mode). Clear empties the query without closing search; Close restores home. The mic
uses Apple's built-in dictation, activated explicitly and governed by system
settings. Typing remains available independently of dictation. The navigation bar keeps its height so the underlying content does not jump.
Search offers All / Items / Lists / Files filters, with item/list/file results and location labels.
Dismissing the keyboard keeps search active. Browsing bottom controls retain their
64-point circles and safe-area clearance; Add retains tap/hold/drag actions.

Search matches titles, bodies, tags, readable property values, list names and
standalone filenames across nondeleted content, including completed and past
items. Exact names rank before prefixes, substrings and body/property matches.
File contents are not indexed.

Today is list-only. Calendar display and opening preferences live together in Calendar Options.
Event creation keeps “Completable” in Details. All Day stays beside the event range.

## Reminders and Notifications

Non-alarm reminders use standard local notification scheduling.

Alarm currently means an item has the alarm trigger enabled and appears in the Alarms smart list. Reminder delivery still uses normal local notification scheduling.

Date-only reminders use the user's default reminder time, followed by any
early offset. Changing this preference refreshes scheduled notifications.
Adding a date or time does not enable an alert. The shared editor preserves
unrelated triggers and skipped occurrences on unrelated edits. When iOS
permission is undecided, disabled, quiet or summarized, a reminder shows
the delivery limitation. Only an explicit action can request permission.

Tapping a Lists notification opens the current document. Eligible task and
completable-event alerts also offer Mark Complete after authentication.
It applies only to the same saved version and occurrence. A late or repeated
response cannot reopen an item or advance a second occurrence. If the action
fails, Lists offers to review the current item on the next visit.

After authentication, a reminder for any item can be snoozed for ten minutes
or an hour. Snoozing changes only the next alert. It leaves the deadline,
all-day span and repeat history alone. The list and the document show the
new time and Date & Time offers Cancel Snooze. A new due time, offset, completion or
copied item clears the old delay. If the device fails to accept a request,
Lists warns the user instead of promising delivery.

Copy Link to Item and Copy Link to Heading create local `lists://item/…`
links. Opening one waits for any sheet or unfinished move and preserves the
current reading stack. Links confer no access to the document on another
device. A URL can never mark an item complete, edit its data or import files.

## Recurrence

Recurrence support should stay small and testable. The supported RRULE subset is the one exercised by the repeat editor and recurrence tests; expand both together when adding a new repeat rule.

Repeat end dates are stored as RRULE `UNTIL` values. The app writes UTC timestamps, and it must also read floating local datetimes and bare local dates so imported or hand-edited rules still end safely instead of repeating forever.

A repeating task or completable event remains one durable Markdown document.
Each scheduled occurrence is lightweight frontmatter metadata with a stable id,
scheduled time, time zone, status, and optional exact completion time.
Completing the current occurrence records one genuine completion, marks crossed
unresolved cadence slots missed, and advances the same item to its next due date.

Completion History is item-scoped. The current occurrence is read-only there;
past completed and missed occurrences can be corrected without changing the
current due date, recurrence rule, or notification schedule. Genuine recurring
completions appear individually in Completed, while missed occurrences do not.
Recurring notification identifiers carry both the stable item id and current
occurrence id so delivered history and the next pending reminder stay distinct.

## Design

The app should use native iOS patterns and restrained visual design.

Guidelines:

- Prefer system controls and readable density.
- Use current runtime captures, focused snapshots and the iOS design rules for visual work.
- Keep typography native: SF Pro and SF Mono.
- Do not ship custom programming fonts on iOS.
- Keep the app calm; avoid marketing-style UI inside the product.

## Privacy

- No telemetry by default.
- No account required for local use.
- No cloud dependency for local use. Typed search and indexing stay local; optional voice input follows system dictation settings.
- Incoming EventKit connections refresh local imports; there is no Lists cloud sync or calendar write-back.

## Out Of Scope

These are not part of the current app contract:

- Android, Linux, Windows, web, or Electron clients.
- Lists Sync.
- External-link previews and remote link metadata fetching. Web links remain
  portable inline Markdown across platforms.
- AlarmKit-style alarms beyond standard local notifications.
- Agent integrations inside the app.
- Shared cross-platform core libraries.

## Documentation Rule

This spec is intentionally compact. Add only product behavior that implementations need to preserve. Do not use it as a changelog, scratchpad, or roadmap.

### List and Month List presentation

Lists have no Shopping type or grocery mode. New and edited lists share rounded cards for name, parent, colour, and icon. Month List keeps the selected date heading fixed above its independently scrolling items and adds a divider when items pass beneath it. During Move, calendar controls retain a clear gap above the destination shelf.



### Incoming calendar connections

Connect Calendar (sidebar menu) is one screen. Opening it asks for full calendar access straight away; once granted it lists every Apple calendar by account, with its colour and an on/off switch. Switching a calendar on imports it immediately into the list the screen was opened from (Inbox from the sidebar); its row then shows "Shows in <list>", which changes where new events land. Switching off keeps every copy; switching back on reuses the calendar's previous list. Multiple calendars may feed one list. Imported items are native and editable; moving an item does not change its source connection. Copies are independent. No changes are written to EventKit. This device refreshes while Lists is open, on pull-to-refresh, and when Apple Calendar changes.

There is no date setup: each connection covers one month back through one year ahead and rolls forward on every refresh (never more than three years). Recurring occurrences import separately using source identity and occurrence date. Titles, notes, location/link text, and scheduling import; alarms, attachments and invitation responses do not. Source metadata persists in item frontmatter; device connection mappings and import tombstones live in local Application Support, not a cross-device sync service.

Unchanged fields accept source updates. Locally edited title, body or schedule conflicts remain local until reviewed in Calendar Source. Keep Mine acknowledges the current source value; accepting a schedule never converts a task back into an event. Source disappearance preserves the item and marks it unavailable, since it may have moved outside the range. Disconnect keeps all items; Stop Receiving Updates detaches an individual item without reimporting it. Deleted imports are not recreated during later refreshes.
