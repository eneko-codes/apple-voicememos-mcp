# apple-voicememos-mcp

A local MCP server, written in Swift, exposing macOS **Voice Memos** to Claude: list recordings, read their metadata and copy their audio into a folder you choose. It ships as a Claude desktop extension.

Voice Memos has no framework, no scripting dictionary and no Shortcuts action that returns audio, so this server reads the audio files in the app's own library folder. Apple does not document that layout and may change it with any macOS release. Titles and durations come from AVFoundation. There is no network anywhere in this server and no transcription: pass the path of an exported copy to a speech server.

Not affiliated with or endorsed by Apple Inc.

## Tools

A recording is named to a person by its title and date, for example `Shopping list (Fri 07 Aug 2026 18:15)`, and every result and log line shows that name beside the identifier, which is the file's path relative to the library folder.

| Tool | Effect | What it does |
|---|---|---|
| `voicememos_status` | read | Says whether the library folder exists, without opening it, which folder copies go to, the limits of a call and how to give access. |
| `voicememos_choose_folder` | update | Opens the macOS folder panel, where you choose the folders the server may use. |
| `voicememos_list` | read | Lists recordings by what the files carry: `from_date` and `to_date` (both included; `to_date=2026-08-12` covers the whole day), `folder`, `file_name_contains`, paged with `limit` and `offset`, newest first. Spoken words are not searched. A library too large to walk in 20 seconds, or past 10000 matches, is only partly scanned, and the result says so. |
| `voicememos_get` | read | Reads what is stored about one to 10 recordings, without their audio or the words spoken. |
| `voicememos_export` | create | Copies the audio of one to 10 recordings into the folder you chose last, under their own file names, adding a number before the extension when a name is taken. Nothing is overwritten and the originals are never touched. |

No tool deletes, moves, replaces or sends anything, so none asks for `confirm` or `expected_name`.

## What it can reach

The server runs inside the App Sandbox with exactly these entitlements, in `Resources/entitlements.plist`:

- Read-only: `~/Library/Group Containers/group.com.apple.VoiceMemos.shared/Recordings/`. The server opens no database and no other folder of the Voice Memos container.
- Read-write: the folders you choose in the macOS folder panel (`com.apple.security.files.user-selected.read-write`, remembered through `com.apple.security.files.bookmarks.app-scope`), for the copies. No folder of yours is written into the code or the entitlements.
- Read-write: `~/Library/Logs/codes.eneko.mcp/`, for the log.

The sandbox is a second lock, not a permission. The recordings belong to another app's container, and macOS keeps it closed by its own policy: an entry for it under Privacy & Security → Files & Folders is recorded but not honoured, and macOS 27.3 refuses it with "Service Policy". The only switch that opens it is Full Disk Access:

1. Open System Settings → Privacy & Security → Full Disk Access.
2. Add `apple-voicememos-mcp` with the + button and turn it on.

The App Sandbox still limits the server to the folders above. Without Full Disk Access every tool but `voicememos_status` is refused, and the refusal carries these steps.

Copies are written to the folder you chose last with `voicememos_choose_folder`; until you choose one, `voicememos_export` copies nothing and says so. A chosen folder is open to the server with everything inside it, so choose the narrowest one that serves. The choice is kept in the server's own sandbox container as a security-scoped bookmark and holds after a restart. To withdraw every choice, delete `chosen-folders.plist` from `~/Library/Containers/codes.eneko.apple-voicememos-mcp/Data/Library/Application Support` and restart Claude.

The extension has one setting: how many recordings `voicememos_list` returns by default, from 1 to 100 (50 unless set).

## Log

Every call is logged, reads included, to `~/Library/Logs/codes.eneko.mcp/apple-voicememos-mcp-<date>.jsonl`, one JSON object per line, readable by your account only and kept for 90 days. A line holds the time, the server and its version, the tool, its effect, the kind of object, the title and identifier of each recording touched (names cut to 60 characters), how many there were, the outcome, the kind of error and the duration. It never holds a search text, an argument value, a result or anything from a recording. stderr carries only the event, the tool, the kind of error and the duration.

## Install

Requirements: macOS 27 or later, Swift 6 (Xcode 27.2 or later) and a code signing identity. An ad-hoc identity works, but macOS then asks for permission again after every rebuild.

Releases carry the source only, with no package. Run `./scripts/pack.sh` from the repository folder: it builds the release binary for Apple silicon, takes the icon from `/System/Applications/VoiceMemos.app` where that is installed (a neutral drawing otherwise), signs the binary with `MCPB_SIGN_IDENTITY` (ad hoc when unset), checks the sandbox and the tools, and writes `dist/apple-voicememos-mcp.mcpb`. Open that file with Claude Desktop to install it.

Development:

```bash
swift build --build-tests
swift test
```

The tests run against an in-memory fake with invented recordings, plus scratch folders of empty files under `$TMPDIR`. They need no permission and never open a real recording.

## Known limits

- Run: the unit tests with invented recordings, the signed binary over stdin for `initialize`, `tools/list` and refused calls, and, installed in Claude with the Developer ID signature, a first `voicememos_list` and `voicememos_status`: macOS refused the library without asking, and status raised nothing.
- Not run: listing, reading and copying real recordings, which wait for the grant above, and whether macOS quarantines the copies.
- No search over spoken words and no transcription.
- Nothing manages the library: no rename, delete, move or recording tool exists.
- Voice Memos' in-app folders are not visible: they live in the app's database, so a recording's folder is its sub-folder under the library folder.

## Licence

MIT.
