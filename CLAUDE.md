# CLAUDE.md

## Data rule

Do not modify, delete or move an existing recording: these are critical data.

Tests run against fakes: in-memory doubles, fixtures, data invented for the test. Never the owner's real recordings, and never out of convenience.

Debugging against live data is the owner's call, never yours. Ask in chat as an explicit choice, saying exactly what you will run, which live data it touches and what it creates, changes or deletes. A yes covers that run only. Take the gentlest route that answers it: read without writing; failing that, create your own recording; failing that, work on a copy. Synthetic audio you generate goes under `$TMPDIR`, named `TESTING: ...`, and is deleted in the same session.

## Particular to this server

- Its source is private storage with no public interface, an approved exception: Voice Memos has no framework, no scripting dictionary and no Shortcuts action that returns audio, so the audio files in `~/Library/Group Containers/group.com.apple.VoiceMemos.shared/Recordings` are read directly. Their layout is Apple's to change.
- There is no transcription: `voicememos_export` copies a recording into the folder the person chose last and the path goes to `apple-speech-mcp`. Do not add Speech here.
- The only entitlement on Apple's data is the `Recordings/` folder, read-only. The code opens no database and no other file of the container, only audio files found by walking that folder. `PackageTests` ties the entitlement to the folder `SystemRecordingStore` opens.
- A recording's name for a person is its title with its date, built in one place, `Format.personName`. Results, receipts and log lines use it beside the identifier.
- Ids are matched inside the library: `SystemRecordingStore.fetch` enumerates the library and matches an id against the relative paths found, so no id can name a file outside it. Links are not regular files and are skipped.
- `voicememos_status` uses `stat` only, so that status never touches the container. `openLibrary` is what the tools that read recordings use.
- Exports go through `copyToFreeName`: the audio is copied to a hidden, UUID-named file in that folder (`ChosenFolders.destination`, read on each call), its size is compared with the source's, and `FileManager.moveItem`, which refuses an existing file, moves it to the final name, numbering on a collision. On any failure only the hidden file is removed; nothing is ever deleted under a final name.
- The extension's only setting is the page size of `voicememos_list`. There is no setting for a library or an export folder.
- Measured on macOS 27.3 with the installed, Developer ID signed server: the first `voicememos_list` made sandboxd ask tccd for `kTCCServiceSystemPolicyAppDataDetailed` and the answer was "Auth Right: Denied (Service Policy)" with no dialog, so there is no dialog and no usage description to add.
