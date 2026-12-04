<p align="center">
  <img src="extension/icon.png" width="128" height="128" alt="apple-voicememos-mcp icon">
</p>

# apple-voicememos-mcp

A local MCP server, written in Swift, exposing macOS **Voice Memos** to Claude: list
recordings, read their metadata, transcribe them on-device with Apple's `Speech`
framework, and export a copy of the audio. It ships as a Claude extension.

Voice Memos has no scripting dictionary and no framework — it is one of the few Apple
apps with neither. So recordings are reached as files on disk rather than through an
API, and there is no network and no cloud transcription anywhere in this server.

Not affiliated with or endorsed by Apple Inc.

## Tools

| Tool | What it does |
|---|---|
| `voicememos_status` | Checks which recording library this server can reach, whether speech recognition is granted and whether the on-device model for the recognition locale is installed. It reads no audio. |
| `voicememos_list` | Lists recordings by what the files themselves carry: 'from_date' and 'to_date' (both included; to_date=2026-08-12 covers the whole of that day), 'folder' and 'name_contains'. Spoken words are not searched. 'folder' is the sub-folder under the library root, "(root)" when there is none: Voice Memos keeps its in-app folders in its own database, not on disk. A library too large to walk in 20 seconds, or past 10000 matches, is only partly scanned. |
| `voicememos_get` | Reads what is stored about one to 10 recordings, without their audio or their words. |
| `voicememos_transcribe` | Transcribes one to 5 recordings to text with Apple's Speech framework (SpeechAnalyzer/SpeechTranscriber), on this Mac only: the audio never leaves it. It needs the Speech Recognition permission, which the other tools do not. A locale's on-device model downloads the first time it is used, which can take a while. Finished transcripts are cached, and a call that reaches its time limit of 180 seconds keeps the ones it finished. |
| `voicememos_export` | Copies the audio file of one recording into the configured export folder. The original is not moved, renamed or changed, and an existing file is never overwritten. 'destination' is relative to that folder. |

## Install

### Requirements

- macOS 26 (Tahoe) or later — required by `SpeechAnalyzer`/`SpeechTranscriber`, the
  on-device speech framework this server transcribes with
- Swift 6.2 or later (Xcode 26 ships it)
- A code signing identity. Ad-hoc works, but every rebuild then asks for permission
  again — see Signing.

### Build and install

Releases on GitHub carry the source only, with no package, so you build the package yourself. With Xcode or its command line tools installed, run `./scripts/pack.sh` from the repository folder. It builds the release binary for Apple silicon, signs it and writes `dist/apple-voicememos-mcp.mcpb`. Then open `dist/apple-voicememos-mcp.mcpb` with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension.

### Signing

The Swift build leaves a signature made by the linker. macOS treats a binary signed that way as signed by nobody and never shows it a permission dialog, so the packaging script always signs the binary again.

Unless told otherwise, it signs ad hoc: a signature with no certificate behind it. That is enough for macOS to run the server and to ask for the permissions it needs. But an ad-hoc signature carries no designated requirement, so macOS ties each permission to the hash of that one binary and asks again after every rebuild.

To keep permissions across rebuilds, sign with a certificate of your own: set `MCPB_SIGN_IDENTITY` to its name or its hash before running the script. Moving from ad hoc to a certificate, or from one certificate to another, costs one fresh round of permission dialogs.

### Set up

#### Reach the recordings

There is no framework permission that unlocks Voice Memos: it ships no framework and is not
scriptable. `voicememos_status` reports which of two
situations the server is in, rather than returning an empty list — an empty library and
an unreadable one must never look the same:

- **Full Disk Access**, which reaches the Voice Memos library itself. It has no consent dialog
  and no Info.plist key — it is granted entirely by hand, at System Settings → Privacy
  & Security → Full Disk Access → **+** → add the installed server binary, then restart
  Claude Desktop.
- **An ordinary folder of audio files**, nominated instead of the real library. Set
  "Recording library folder" in Claude Desktop → Settings → Extensions → Voice Memos.

#### Grant Speech Recognition

The first call to `voicememos_transcribe` raises the Speech Recognition dialog. The
grant appears under System Settings → Privacy & Security → Speech Recognition, labelled
with the binary's `CFBundleName`, `apple-voicememos-mcp`.

The binary is **its own privacy subject**: Claude Desktop launches MCP servers through
`Contents/Helpers/disclaimer`, which calls `responsibility_spawnattrs_setdisclaim`, so
the child cannot inherit the host app's permissions. Hence the `Info.plist` embedded at
link time, carrying `NSSpeechRecognitionUsageDescription`.

If no dialog ever appears:

```bash
otool -P extension/server/apple-voicememos-mcp | grep NSSpeechRecognitionUsageDescription
```

## Known limits

- **No search over spoken words.** A phrase inside a recording can only be found by
  transcribing candidates and reading the text back.
- **Transcription is capped per call** and has a time limit, by design.
- **Nothing manages the library.** No rename, delete, move or re-record tool exists,
  and none is planned; `voicememos_export` writes a copy, it never touches the original.
- **Voice Memos' in-app folders are not visible.** They live in the app's own database, not
  on disk, so a recording's folder is its sub-folder under the library root.

## Development

```bash
swift build
swift test
```

The tests run against an in-memory fake (`FakeRecordingStore`) with invented
recording names, durations and transcripts, plus a few cases on scratch folders of empty
files under `$TMPDIR`. They need no permissions and never touch a real recording; no test
reaches `Speech`, and `AVFoundation` only ever opens those scratch files. `CLAUDE.md` holds
the data rule: an agent must never
modify, delete or move a recording the owner made.

Manual verification against a live library is the owner's job.

## Licence

MIT.
