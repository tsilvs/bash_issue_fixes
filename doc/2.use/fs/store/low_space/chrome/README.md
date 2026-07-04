# Chromium Profile Dedup — Safety Analysis by File Category

## Scan command

```bash
jdupes -r -X size+:1048576 -S ~/.config/chromium
```

`-X size+:1048576` — only files ≥1 MiB (skip noise). `-S` — print size per group. `-r` — recurse.

Result: 496 duplicate groups across `Default` + `Profile N` dirs (extensions installed per-profile, tesseract OCR lang packs, uBlock filter lists, IndexedDB blobs, Service Worker caches).

## jdupes limitation

jdupes has **no import/`--fromfile` flag** for a prebuilt duplicate map (JSON or otherwise). It only accepts dirs/files as args and rebuilds groups itself each run via its own scan (`-r`, `-S`, `-X`). A `dedupe_map.json` cannot be fed back into `jdupes` directly — either:

- re-scope the live scan with `-X onlystr:/pattern/` to match the same safe subset, or
- write a small script that reads the map and calls `ln -f <keeper> <dup>` per group (auditable, dry-runnable before linking).

## Category safety ranking

| Rank | Category (path pattern) | Method | Reasoning |
| --- | --- | --- | --- |
| **safe** | `/Extensions/<ext-id>/<version>/...` (tesseract lang-data, uBlock `easylist`/`filters.min.txt`, extension icons, `_metadata/verified_contents.json`, content scripts) | hardlink | Bundled at install time inside a **versioned** dir. Chromium extension system never mutates files after unpack — a version bump creates a *new* versioned dir instead of touching the old one. Same extension ID + version across profiles ⇒ byte-identical, permanently. |
| **caution** | `Bookmarks`, `Bookmarks.bak`, `File System/<origin>/...` | symlink, manual review | Chromium writes `Bookmarks` via temp-file + atomic rename (not in-place truncate) — hardlink breaks cleanly on next write, no corruption, but wastes the link immediately if content ever diverges (defeats purpose). `File System/` (sandboxed FileSystem API storage) is per-origin persistent user data a site can write into later — divergence risk without atomic-write guarantee confirmed. Review case-by-case, don't blanket-link. |
| **unsafe** | `IndexedDB/*.indexeddb.blob/...` (e.g. MetaMask `nkbihfbeogaeaoehlefnkodbefgpgknn`), `Service Worker/CacheStorage/...`, `Cache/`, `GPUCache/`, `Code Cache/` | skip | Mutable **in-place** storage engines (LevelDB blobs, HTTP/script cache). Chromium can truncate/rewrite the underlying inode directly rather than replace-via-rename. Hardlinking here risks one profile's write silently corrupting another profile's cached/DB data sharing the same inode. Also low value — caches evict/churn constantly, "dedupe" would be re-duplicated within hours. |

## Result

| rank | groups | reclaimable |
| --- | --- | --- |
| safe | 93 | ~1.12 GiB (1,175,022,808 bytes) |
| caution | 5 | 0 (not linked without review) |
| unsafe | 398 | 0 (skipped — mutable, low value) |

Map stored at `~/.config/chromium/dedupe_map.json`: per-group `size_bytes`, `count`, `rank`, `method`, `reason`, `reclaimable_bytes`, `keeper`, `files[]`.

## Applying the safe subset

Either:

```bash
# jdupes native, rescoped to bundled extension assets only
jdupes -r -L -X onlystr:/Extensions/ ~/.config/chromium
```

or drive `ln -f` per `safe`-rank group from `dedupe_map.json` (audit before running, since jdupes can't consume the map itself).
