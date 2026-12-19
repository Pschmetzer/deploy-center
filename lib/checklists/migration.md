# Migration or database

- The migration runs forward on a copy of real data, and twice in a row without an error.
- There is a way back: a down migration, or a written note why none is needed.
- Old code still works with the new schema while the deploy rolls out (add first, remove later).
- Large tables: no long lock; new indexes are built concurrently where the database allows it.
- New columns have a default or are nullable; existing rows are filled by a backfill, not by hand.
- Seeds, fixtures and the schema file in the repository match the migration.
- The pull request says how long the migration takes and whether the deploy has to wait for it.
