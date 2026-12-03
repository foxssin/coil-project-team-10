# Migration manifest

`file_moves.json` lists every file moved by the project restructure. It is an array of objects with these fields:

| Field | Meaning |
|---|---|
| `from` | Old path, relative and slash-separated |
| `to` | New path. The new file already exists in this tree with the same UID. Its content is the same except for updated literal `res://` paths, and test API calls adapted to the controllers. The exception is `scripts/run/arena.gd`, which was rewritten as the composition root |
| `sha256_before` | Uppercase SHA-256 of the **old** file from the read-only baseline. The installer must refuse the move if the old file on disk differs |

**Entries without `sha256_before`:** these are test harness files from `_validation/` and `_coordinator_validation/`. They are not part of the baseline, so they have no baseline hash. The installer should hash them at install time and record the result in its backup manifest.

## Rules for the installer

- The old sources are left **unmodified** in this tree. Removing them is the installer's job, after it checks the hash.
- **Refuse** when an old path has changed (hash mismatch), or when a destination already exists with different content (a collision).
- **Back up** every removed and every overwritten file, so that a rollback restores the previous tree exactly.
- **Validate** in two ways after the move:
  - a fresh import (no `.godot/`);
  - an old-project fixture that still has a `.godot/` cache. Stale cache entries for the old paths must not break the import.
- **Duplicate classes are expected until the old paths are removed.** Until then the old and new copies define the same `class_name` and UID, so no import in this tree counts as native validation.

## Intentional deletions

There are **none**.

**Moved tests:** `_validation/` and `_coordinator_validation/` contain only the files listed in the manifest. After the move these folders are empty and may be removed, and the installer should also remove them from the export exclusions it checks. Every listed file is moved, and no other file is deleted.

Generated folders (`.godot/`, `tests/output/`) are not part of the source tree.
