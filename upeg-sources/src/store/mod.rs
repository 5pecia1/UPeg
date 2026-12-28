//! SQLite-backed shared native state store.
//!
//! Native surfaces (TUI, Flutter desktop via FRB) persist shared state in a
//! single SQLite database under the config root
//! ([`upeg_core::paths::STORE_FILE`]). v1 carries the pegboard tables
//! (boards / placements / selection); v2 adds memos and the metadata-only
//! execution log; v3 adds the per-pin last-outcome cache.
//!
//! Concurrency model: `journal_mode=WAL` lets one writer coexist with
//! readers across processes; writers open `BEGIN IMMEDIATE` transactions and
//! wait up to [`BUSY_TIMEOUT`] for a competing writer. Opening an
//! up-to-date database takes no write lock (the schema version and device id
//! are read before anything is written), so an active writer never delays an
//! open. Under WAL the main database file's mtime does not reliably change on
//! commit.
//!
//! # Which writes bump `change_rev`
//!
//! Cross-surface change detection is driven by the [`Store::change_rev`]
//! counter (a `meta` row). Every write goes through one of three transaction
//! helpers, and the helper decides whether the counter moves. This table is
//! the single source of truth: put a new write in the matching row instead of
//! choosing a helper ad hoc.
//!
//! | Helper | `change_rev` | Writes |
//! | --- | --- | --- |
//! | `write_tx` | always bumped | `save_state`, `upsert_placement`, `tombstone_placement`, `save_selection` (pegboard); `save_memos` |
//! | `write_tx_if_changed` | bumped only if the edit changed a row | `update_board_guidance` (pegboard) |
//! | `write_local_cache_tx` | never bumped | `save_pin_draft`, `clear_pin_draft`; `record_last_outcome`, `clear_last_outcome`; `append_diagnostic`; `append_execution_record` |
//!
//! The counter has two consumers: the Flutter shared-state poll
//! (`flutter_app/lib/src/state/shared_state_versions.dart`), which reloads
//! boards, layouts, and the selection when it moves, and the TUI
//! (`upeg-cli/src/surfaces/tui/effects.rs`), which reloads its pegboard.
//! Local form drafts, last results, diagnostics, and execution-log rows stay
//! off the counter, so input, output, and failure-log updates never force a
//! board reload.

mod diagnostics;
mod execution_log;
pub mod export;
mod last_outcomes;
mod memos;
mod notification_results;
mod pegboard;
mod pin_drafts;
mod schema;

#[cfg(test)]
mod tests;

pub use diagnostics::{DIAGNOSTIC_RETENTION, DiagnosticRecord};
pub use execution_log::{ExecutionLogFilter, ExecutionLogRecord};
pub use last_outcomes::{LastOutcomeRecord, NewLastOutcome};
pub use notification_results::{
    NotificationResultRecord, acknowledge_notification_results, append_notification_result,
    has_unread_notification_results, list_notification_results,
};
pub use pin_drafts::PinDraftRecord;

use std::path::Path;
use std::time::Duration;

use rusqlite::{Connection, TransactionBehavior};

/// `meta` key holding the monotonically increasing change revision.
/// Absent until the first shared-state write; each such transaction adds 1.
const META_REV_KEY: &str = "rev";
/// `meta` key holding this installation's stable device id (UUIDv7,
/// generated on first open). Reserved for later sync/merge steps.
const META_DEVICE_ID_KEY: &str = "device_id";
/// How long a writer waits for a competing write transaction before
/// giving up with `SQLITE_BUSY`.
const BUSY_TIMEOUT: Duration = Duration::from_millis(5000);

/// SQLite value of the `deleted` flag for live rows.
pub(crate) const LIVE: i64 = 0;
/// SQLite value of the `deleted` flag for tombstoned rows.
pub(crate) const TOMBSTONED: i64 = 1;

const PRAGMA_JOURNAL_MODE: &str = "journal_mode";
/// WAL: readers never block the (single) writer and vice versa.
const JOURNAL_MODE_WAL: &str = "WAL";
const PRAGMA_SYNCHRONOUS: &str = "synchronous";
/// NORMAL is durable-enough under WAL (fsync on checkpoint, not per-commit).
const SYNCHRONOUS_NORMAL: &str = "NORMAL";
const PRAGMA_FOREIGN_KEYS: &str = "foreign_keys";

#[derive(Debug, thiserror::Error)]
pub enum StoreError {
    #[error(transparent)]
    Storage(#[from] upeg_core::paths::StoragePathError),
    #[error("config root unavailable; set UPEG_HOME, HOME, or APPDATA")]
    ConfigRootUnavailable,
    #[error("store I/O: {0}")]
    Io(#[from] std::io::Error),
    #[error("store SQL: {0}")]
    Sql(#[from] rusqlite::Error),
    /// A persisted value failed domain validation on read (e.g. a color
    /// or span that no longer passes its newtype constructor).
    #[error("store row corrupt ({context}): {message}")]
    Corrupt {
        context: &'static str,
        message: String,
    },
}

/// One open connection to the shared state database. Cheap to open;
/// surface code opens a fresh `Store` per operation rather than holding a
/// long-lived connection.
pub struct Store {
    conn: Connection,
    storage_lease: Option<upeg_core::paths::StorageLease>,
}

impl Store {
    /// Open the store at the default per-user path
    /// ([`upeg_core::paths::store_path`]).
    pub fn open() -> Result<Self, StoreError> {
        let lease = upeg_core::paths::StorageLease::acquire()?;
        let path = lease
            .location()
            .paths
            .data_dir
            .join(upeg_core::paths::STORE_FILE);
        let mut store = Self::open_at(&path)?;
        store.storage_lease = Some(lease);
        Ok(store)
    }

    /// Open (creating if needed) the store at an explicit database path.
    /// First-class API for tests and for callers that already resolved a
    /// config root.
    pub fn open_at(path: &Path) -> Result<Self, StoreError> {
        let lease = crate::storage::database_lease(path)?;
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent)?;
        }
        let mut store = Self::from_connection(Connection::open(path)?)?;
        store.storage_lease = lease;
        Ok(store)
    }

    /// In-memory store for unit tests only — nothing is shared across
    /// connections, so WAL/mtime/cross-process semantics do not apply.
    #[cfg(test)]
    pub(crate) fn open_in_memory() -> Result<Self, StoreError> {
        Self::from_connection(Connection::open_in_memory()?)
    }

    fn from_connection(mut conn: Connection) -> Result<Self, StoreError> {
        // `PRAGMA journal_mode` answers with the resulting mode (e.g.
        // "memory" for in-memory databases), so it goes through the
        // check variant instead of the row-less `pragma_update`.
        conn.pragma_update_and_check(None, PRAGMA_JOURNAL_MODE, JOURNAL_MODE_WAL, |_row| Ok(()))?;
        conn.pragma_update(None, PRAGMA_SYNCHRONOUS, SYNCHRONOUS_NORMAL)?;
        conn.pragma_update(None, PRAGMA_FOREIGN_KEYS, true)?;
        conn.busy_timeout(BUSY_TIMEOUT)?;
        schema::migrate(&mut conn)?;
        ensure_device_id(&conn)?;
        Ok(Self {
            conn,
            storage_lease: None,
        })
    }

    /// Change revision of shared state: `None` before its first write,
    /// then a counter that grows per shared-state transaction. Local-only
    /// writes (pin drafts and last results, diagnostics, the execution log)
    /// leave it unchanged; see the table in the module docs.
    pub fn change_rev(&self) -> Result<Option<u64>, StoreError> {
        read_meta_u64(&self.conn, META_REV_KEY)
    }

    /// Check the write revision without creating or configuring a database.
    pub(crate) fn read_change_rev_at(path: &Path) -> Result<Option<u64>, StoreError> {
        if !path.try_exists()? {
            return Ok(None);
        }
        let _lease = crate::storage::database_lease(path)?;
        let connection =
            Connection::open_with_flags(path, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY)?;
        // This is a poll, so a busy writer must not delay a UI thread.
        connection.busy_timeout(std::time::Duration::ZERO)?;
        read_meta_u64(&connection, META_REV_KEY)
    }

    /// Stable per-installation device id, generated (UUIDv7) on first open.
    pub fn device_id(&self) -> Result<String, StoreError> {
        read_meta(&self.conn, META_DEVICE_ID_KEY)?.ok_or_else(|| StoreError::Corrupt {
            context: "meta.device_id",
            message: "missing device_id row".into(),
        })
    }

    /// Run `f` inside a `BEGIN IMMEDIATE` write transaction and bump the
    /// change revision on commit. Shared-state mutations route through here
    /// so pegboard polling cannot miss a board or layout edit.
    pub(crate) fn write_tx<T>(
        &mut self,
        f: impl FnOnce(&rusqlite::Transaction<'_>) -> Result<T, StoreError>,
    ) -> Result<T, StoreError> {
        self.write_tx_with(|tx| f(tx).map(|out| (out, true)))
    }

    fn write_tx_with<T>(
        &mut self,
        f: impl FnOnce(&rusqlite::Transaction<'_>) -> Result<(T, bool), StoreError>,
    ) -> Result<T, StoreError> {
        if let Some(lease) = &self.storage_lease {
            lease.validate()?;
        }
        let tx = self
            .conn
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let (out, changed) = f(&tx)?;
        if changed {
            bump_rev(&tx)?;
            tx.commit()?;
        }
        Ok(out)
    }

    /// Persist local-only rows without announcing a pegboard change: pin
    /// drafts and last results, diagnostics, and the execution log. Flutter
    /// reads drafts on form mount and last results on board switch, and the
    /// two logs are append-only history that nothing polls; publishing a
    /// revision for these frequent writes would make the shared-state poll
    /// invalidate and reload every board (while typing, or on every failed
    /// Live tick).
    pub(crate) fn write_local_cache_tx<T>(
        &mut self,
        f: impl FnOnce(&rusqlite::Transaction<'_>) -> Result<T, StoreError>,
    ) -> Result<T, StoreError> {
        if let Some(lease) = &self.storage_lease {
            lease.validate()?;
        }
        let tx = self
            .conn
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let out = f(&tx)?;
        tx.commit()?;
        Ok(out)
    }

    /// A rejected conditional edit rolls back without publishing a revision.
    pub(crate) fn write_tx_if_changed(
        &mut self,
        f: impl FnOnce(&rusqlite::Transaction<'_>) -> Result<bool, StoreError>,
    ) -> Result<bool, StoreError> {
        self.write_tx_with(|tx| f(tx).map(|changed| (changed, changed)))
    }

    pub(crate) const fn connection(&self) -> &Connection {
        &self.conn
    }
}

fn ensure_device_id(conn: &Connection) -> Result<(), StoreError> {
    // Read first: `INSERT OR IGNORE` takes the write lock even when the row
    // exists, so every open of an initialized database would wait for any
    // active writer. Two first opens that both pass this check are settled by
    // the INSERT: the first writer's id wins.
    if read_meta(conn, META_DEVICE_ID_KEY)?.is_some() {
        return Ok(());
    }
    let sql = format!(
        "INSERT OR IGNORE INTO {meta} (key, value) VALUES (?1, ?2)",
        meta = schema::META_TABLE,
    );
    conn.execute(
        &sql,
        rusqlite::params![META_DEVICE_ID_KEY, uuid::Uuid::now_v7().to_string()],
    )?;
    Ok(())
}

fn read_meta(conn: &Connection, key: &str) -> Result<Option<String>, StoreError> {
    use rusqlite::OptionalExtension as _;
    let sql = format!(
        "SELECT value FROM {meta} WHERE key = ?1",
        meta = schema::META_TABLE,
    );
    Ok(conn
        .query_row(&sql, [key], |row| row.get::<_, String>(0))
        .optional()?)
}

fn read_meta_u64(conn: &Connection, key: &str) -> Result<Option<u64>, StoreError> {
    let Some(raw) = read_meta(conn, key)? else {
        return Ok(None);
    };
    raw.parse::<u64>()
        .map(Some)
        .map_err(|err| StoreError::Corrupt {
            context: "meta counter",
            message: format!("{key}={raw}: {err}"),
        })
}

fn write_meta(conn: &Connection, key: &str, value: &str) -> Result<(), StoreError> {
    let sql = format!(
        "INSERT INTO {meta} (key, value) VALUES (?1, ?2) \
         ON CONFLICT(key) DO UPDATE SET value = excluded.value",
        meta = schema::META_TABLE,
    );
    conn.execute(&sql, rusqlite::params![key, value])?;
    Ok(())
}

fn bump_rev(conn: &Connection) -> Result<(), StoreError> {
    let next = read_meta_u64(conn, META_REV_KEY)?
        .unwrap_or(0)
        .saturating_add(1);
    write_meta(conn, META_REV_KEY, &next.to_string())
}

/// Milliseconds since the Unix epoch, clamped into `i64` (SQLite INTEGER).
pub(crate) fn epoch_millis_now() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |elapsed| {
            i64::try_from(elapsed.as_millis()).unwrap_or(i64::MAX)
        })
}
