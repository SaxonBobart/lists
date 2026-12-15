# Lists Privacy Policy

Updated 16 December 2026

Lists is a local-first app. It does not require an account or send personal
data to the developer. It contains no advertising, analytics, telemetry or
third-party tracking, and has no Lists cloud or cross-device sync service.

## Stored data

The main library lives in Lists’ private container on each device.
Audio recordings retain a local recovery record until saved
or discarded. Incoming-calendar source mappings and import records are also
device-local. Imported document metadata is stored with its Markdown file.

Open Folder gives Lists access to the folder you select. Saving updates
the chosen Markdown file there. Your file provider may sync that change
to other devices. Closing the folder ends access. Importing a file adds
a separate document to the main library.

You choose where to save or share an exported Markdown file or library ZIP.
The destination you select handles that copy. A document exported with details
includes its identifiers, properties and schedule. The ZIP also includes
attachments, list settings, standalone files and Recently Deleted. It
is unencrypted. Anyone who has it can read the contents. Reviewing a ZIP
reads a temporary copy locally. Confirming a whole-library import brings
the files and reminder settings to this device. Existing notification
permissions apply. Granting access or making edits on one device does
not change the other copy.

Importing an edited Markdown document can leave a recovery copy in
Recently Deleted.

When you use Siri or Shortcuts, the system can present list names and paths
for choosing a destination. Capture actions receive the values you provide
and return a link to the new item. Read Today returns counts and up to
three task or event titles and times. Complete Task may present the task,
list path, parent title, date and repeat status for disambiguation and
confirmation. These actions require authentication. Neither reads document
bodies aloud. The calendar widget contains dates and shortcuts. It displays no personal titles or event details.

The Apple Watch companion uses Apple’s Watch Connectivity service with
the paired iPhone. Opening Lists on your watch requests a summary that
includes item and list titles, times, status indicators, identifiers and
revision checks. It excludes document bodies and attachments. The watch
stores the latest summary and pending changes locally. It sends new text,
dates and completion requests to iPhone. The phone keeps receipt codes,
timestamps, IDs and digests to prevent duplicate changes. Receipts older
than 30 days are removed as new requests arrive. An offline watch can
still show the last summary after something changes on the phone.

Apple TV uses Apple's device picker and an encrypted local connection.
Only after you choose a list and tap Show on iPhone or iPad does Lists
send the preview to the TV. Anyone in the room can see the list name,
visible titles, section names, dates, flags and any count of extra items.
Note titles are optional. The preview excludes document bodies, identifiers,
attachments and nested items. Lists on Apple TV keeps the preview in memory
until you stop, leave the app or the connection ends.

## Permissions

Lists requests permissions when you explicitly use a relevant feature:

- Notifications deliver reminders you configure.
- Calendar access reads events from calendars you connect and imports them into
  chosen Lists collections. Lists never writes changes back to Apple Calendar.
- Camera access captures photos/video and scans documents.
- Microphone access supports audio recording and video sound.
- Spoken search uses Apple's system dictation where available. Your system
  settings govern dictation and Siri. You can always type instead.
- You select photos, files and folders through Apple's system pickers.

You can manage permissions in Settings. Disconnecting a calendar connection
keeps the imported documents in Lists.

## Links and rendering

Markdown rendering, syntax highlighting, equations and diagrams use bundled
offline resources. The Mac app includes the outgoing network capability
so WebKit can start its rendering processes. The renderer opens only its
bundled page, restricts scripts to local resources and blocks network
requests. Lists does not fetch remote image/link previews or website metadata. Opening an external link uses the system and the destination website or app,
whose privacy policy then applies.

## Deleting data

Deleted items/files may remain recoverable in Recently Deleted until restored,
permanently deleted or expired under the app's deletion rules. Deleting Lists
removes its private app container on that device. Remove exported copies,
external files and the watch app’s local data separately if needed.

## Contact

Changes to this policy are recorded in this repository. Support and privacy
questions can be raised in the
[public issue tracker](https://github.com/SaxonBobart/lists/issues).
Do not include private or sensitive data in public issues.
