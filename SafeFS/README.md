# SafeFS

Files written whole, read without surprises, measured honestly and watched by the kernel, in one Swift module. Foundation and the
C library only, no module of ours, no app's paths or words. Built for app extensions, and for Linux (all but the clone, the
exclusive size and the watch). New in 2.0.

| File | What it holds |
| --- | --- |
| `Folder.swift` | `Folder`: an open folder, its files reached through its descriptor by one-component names. `read` (a plain file, never through a link, never blocking on a FIFO, this user's, at most `max`), `create` (only when the name is free), `replace`, `remove`, `clone` (`fclonefileat`), `sweepTemporaries`. `FSError`: the step, the name, the system's reason |
| `TempFolder.swift` | `TempFolder.path()`: the user's own temporary folder every program agrees on (`_CS_DARWIN_USER_TEMP_DIR`, never `$TMPDIR`; on Linux `$XDG_RUNTIME_DIR` when it is private, else a 0700 folder in /tmp), the same as agent-usage's, so a lock taken in Swift and one taken in Rust are one file |
| `DiskSize.swift` | `DiskSize.measure(paths)`: lengths, allocated blocks and `exclusive`, the blocks no other file shares (`ATTR_CMNEXT_PRIVATESIZE`), each file counted once by its disk and inode |
| `FileWatch.swift` | `FileWatch(paths, queue:) { … }`: told when any of the paths is written, replaced, removed or made (kqueue, `O_EVTONLY`; a link is watched itself, not what it points at), with a look every 30 s whatever the kernel said. macOS only |
| `PeerFolders.swift` | `PeerFolders.discover(under:ownSlug:legacyStores:excludingStore:)`: the store roots `<applicationSupport>/n-uf/<slug>` whose `readings/v2/` is there, sorted by slug, at most 16, then the explicit `legacyStores`, each folder once by its real path. `isValidSlug` |

## Rules

- **A write is whole or not there.** A temporary file made new in the same folder, written, on the disk (F_FULLFSYNC), then named
  in one step. `create` never replaces: of many writers of one name exactly one succeeds, the others get `FSError.exists`.
- **No link is followed**, in a name or as the folder itself (`followingLink: true` for a folder the person may have linked).
  `replace` and `remove` act on a link itself, never on what it points at. The folders above the opened one may be links.
- **`exclusive` is a lower bound.** Two clones measured together each say 0 for what only the two share. `unreadable` above 0
  means every size is too small: say so rather than show a wrong total.
- **A watch tells that something changed, not what.** Look yourself, and look once at the start: it tells nothing then.
- **A peer is found, never trusted by its name.** `n-uf`, `<slug>`, `readings` and `v2` must each be a plain folder (no link) of this
  user's that neither its group nor others can write to, as agent-usage's `own_folder` asks. What is returned is the root,
  `n-uf/<slug>`, and only while its path still leads to the folder that was checked. `legacyStores` are the caller's word: not checked.
