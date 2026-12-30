# Songbook 1.7 for KOReader

Songbook turns a reMarkable 2 running KOReader into a two-column music stand. Find a public text arrangement on Ultimate Guitar, import a text file, or start offline with **The last ferry**. Organize arrangements into set lists and recall each song in your preferred key.

## Install and try it

See the [illustrated installation and playing guide](Songbook-Installation.pdf) for tablet setup, upgrades and troubleshooting.

1. Start KOReader on the tablet at least once, then exit it. Unlock the tablet and connect it by USB.
2. On a computer with Python 3 and OpenSSH, run **one** of the commands below from the repository root. On Windows, replace `python3` with `py -3`.
3. Enter the tablet password at the SSH prompt. The installer targets `root@10.11.99.1`. Keep the backup path printed during an upgrade.
4. Restart KOReader. Tap **Songbook** beside the file browser page controls or choose **Tools → More tools → Songbook**.

| Task | Command |
| --- | --- |
| First install | `python3 install.py` |
| Upgrade and back up the previous plugin | `python3 install.py --update` |
| Import a nonempty UTF-8 text score up to 256 KiB | `python3 install.py --add "My song.txt"` |

Use `--koreader-dir` to specify a custom KOReader directory on the tablet. Online search requires Wi-Fi and a tablet build of curl with HTTPS support. If discovery fails, pass `--curl-path` with the absolute tablet path when installing or updating.

## Playing and organizing songs

- **Find music.** Search by title or artist, browse result pages, or paste a public Ultimate Guitar tab link. Supported text formats include chords, guitar tabs, bass tabs and ukulele arrangements. Opening a result attempts to save it for offline use. The parser depends on the site's page structure.
- **Read.** Follow the left column down, then the right. Tap the right or left half to move forward or back, or swipe. Text sizes range from 6 to 24. Chord and lyric lines wrap together, as do the strings of a tab.
- **Change key.** Step by semitone or choose an offset from −6 to +6. Select **Original** to reset. Transposition changes recognized chord symbols, leaving the source text and numeric tab positions intact.
- **Check a fingering.** Open **Chords** to see six-string guitar diagrams for recognized chords in the current key. The screen fits up to 12 chords per page, with larger diagrams for songs with six or fewer chords. Tap a chord to browse alternate shapes where available. Fret numbers are relative to the nut or capo.
- **Build a set list.** Create or rename songbooks, filter by title or artist, and add songs from the reader, Saved songs or online search. Insert alphabetically or at the end, then reorder as needed. One saved arrangement can belong to several books. Removing it from one book leaves the saved copy available. Deleting it from Saved songs removes its memberships.

### Saved songs and versions

**Saved songs** shows one row per title and artist, with a count when several versions are available. This applies to existing downloads and new ones. Capitalization and extra spaces do not affect grouping. Local text imports, the practice song and downloads without an artist stay separate.

- **Tap** a song to open your preferred version. Without a preference, the last version you opened wins. For older downloads with no opening history, Songbook starts with the most recently saved file.
- **Long-press** a group, or tap **Manage songs** and select it. Pick an arrangement by type, version number, tab ID or contributor. Choose **Open this version**, **Make preferred**, **Choose songbooks** or **Delete this version**. Select **Use last opened instead** on the preferred version to clear the preference.
- **Add from Saved songs** lets you choose the exact version for a songbook. Each version keeps its own transposition. A preference change leaves existing set lists alone.
- Songbook keeps every version offline until you confirm deletion. Deleting a version removes only that file, its saved key and its songbook memberships.

## Architecture

KOReader loads the Lua modules in [songbook.koplugin](songbook.koplugin/). The Python installer runs on the computer only. Online requests go directly from the tablet to Ultimate Guitar.

### From search to screen

1. [`_meta.lua`](songbook.koplugin/_meta.lua) identifies the plugin. [`main.lua`](songbook.koplugin/main.lua) registers KOReader entry points, builds menus and coordinates requests. It allows one request at a time and uses KOReader's Trapper to run fetching and parsing in a subprocess. The UI process handles screen updates and saves.
2. [`sb_source.lua`](songbook.koplugin/sb_source.lua) constructs search URLs and validates tab links. [`sb_curl.sh`](songbook.koplugin/sb_curl.sh) locates an HTTPS-capable curl and restricts redirects to HTTPS. The parser first looks for JSON embedded in HTML, then tries visible links or preformatted text. `sb_html.lua` and `sb_named_entities.lua` decode entities and repair characters.
3. [`sb_shelf.lua`](songbook.koplugin/sb_shelf.lua) saves and loads arrangements. Online results, local text files and the practice song in `sb_sample.lua` all reach the reader as Lua tables with a title, body and optional metadata.
4. [`sb_reader.lua`](songbook.koplugin/sb_reader.lua) measures text, draws pages and handles gestures. `sb_layout.lua` groups related rows, wraps them at shared character positions and balances columns. `sb_chords.lua` recognizes chord lines and inline tags, shifts roots and slash bass notes, and extracts chord names before wrapping. `sb_fingerings.lua` derives playable shapes and draws the diagram browser.

### Library and persistence

[`sb_library.lua`](songbook.koplugin/sb_library.lua) manages a stack of menu pages for browsing, filtering, choosing memberships and reordering. It delegates file operations to the shelf. Positions refer to the full book even when a filter hides some songs.

The installer stages the plugin under KOReader's `plugins/` directory. **Back up the entire separate directory `/home/root/songbook-scores/`, including hidden files**, to preserve the library.

| File | Contents |
| --- | --- |
| `ug-<id>.json` | One downloaded arrangement per Ultimate Guitar tab ID |
| `practice-last-ferry.json` | Saved copy of the bundled practice song |
| `*.txt` | Imported scores, with the filename stem used as the title |
| `.songbooks.json` | Songbook membership, order, transposition offsets, opening order and preferred versions |

Grouping is a library view. It never merges or rewrites downloads. The catalog tracks opening order by filename and preferred filenames by normalized artist and title. Older catalogs can omit both fields.

Books reference the same score file, so a saved key change follows that arrangement across books. The shelf stages JSON writes and tracks pending deletion to recover from interrupted changes. KOReader stores the text size separately in its reader settings.

## Manual smoke test

Open **The last ferry** offline, add it to a new book, raise the key by two semitones and check that the opening G becomes A. Open **Chords**, return to the score and change text size. Reopen the song from the book to check the saved key. For an online check, open a public text result with Wi-Fi enabled, then disable Wi-Fi and reopen it from **Saved songs**.
