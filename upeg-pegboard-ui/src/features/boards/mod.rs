//! Board state — the user's pegboard tabs (dev / trading / personal / + …).
//!
//! Boards used to be a hardcoded `&[Board]` const. Iter 24 makes them
//! user-editable: `+ board` prompts for a title; edit-mode shows × per tab.
//! Persisted to shared UI key `upeg.boards.v1` and included in
//! `EnvironmentBackup` exports/imports.
//!
use serde::{Deserialize, Serialize};
use upeg_core::BoardGuidance;

/// One pegboard tab with owned identity and title.
#[derive(Clone, PartialEq, Eq, Debug, Serialize, Deserialize)]
pub struct Board {
    pub key: String,
    pub title: String,
    #[serde(default)]
    pub guidance: BoardGuidance,
}

/// Serializable board data uses the same owned representation as the UI.
pub type BoardData = Board;

/// Default boards on a fresh install.
pub fn default_boards() -> Vec<Board> {
    vec![
        Board {
            key: "dev".into(),
            title: "Dev".into(),
            guidance: BoardGuidance::default(),
        },
        Board {
            key: "trading".into(),
            title: "Trading".into(),
            guidance: BoardGuidance::default(),
        },
        Board {
            key: "personal".into(),
            title: "Personal".into(),
            guidance: BoardGuidance::default(),
        },
    ]
}

pub fn serialize_boards(boards: &[Board]) -> String {
    serde_json::to_string(boards).unwrap_or_else(|_| "[]".into())
}

pub fn deserialize_boards(json: &str) -> Option<Vec<Board>> {
    serde_json::from_str(json).ok()
}

pub fn save_boards(boards: &[Board]) {
    let _ = try_save_boards(boards);
}

/// Save board edits and report storage failures to callers that promise a
/// durable mutation to the user.
pub fn try_save_boards(
    boards: &[Board],
) -> Result<(), crate::platform::storage::StorageWriteError> {
    let json = serialize_boards(boards);
    crate::platform::storage::set_item(crate::platform::storage::BOARDS_KEY, &json)
        .map_err(|()| crate::platform::storage::StorageWriteError)
}

pub fn load_boards() -> Option<Vec<Board>> {
    let raw = crate::platform::storage::get_item(crate::platform::storage::BOARDS_KEY)?;
    deserialize_boards(&raw)
}

/// Add a new board with the given title. Returns the new board's key on
/// success, or `None` if the title is blank or all-whitespace. The key is a
/// slugified form of the title, deduped against existing boards.
pub fn add_board(boards: &mut Vec<Board>, title: &str) -> Option<String> {
    let title_trimmed = title.trim();
    if title_trimmed.is_empty() {
        return None;
    }

    let base_key = slugify(title_trimmed);
    let key = dedupe_key(&base_key, boards);

    boards.push(Board {
        key: key.clone(),
        title: title_trimmed.to_owned(),
        guidance: BoardGuidance::default(),
    });
    Some(key)
}

/// Remove a board by key. Returns `true` if a board was removed. Caller is
/// responsible for any side effects (e.g. dropping the layout entry).
pub fn remove_board(boards: &mut Vec<Board>, key: &str) -> bool {
    let len_before = boards.len();
    boards.retain(|b| b.key != key);
    boards.len() < len_before
}

/// Rename a board: replace its `title` (the visible label) while keeping
/// its `key` (the stable id used by layouts). Returns `true` if the board
/// existed and the new title was non-blank.
///
/// Removed the previous `#[cfg(any(target_arch = "wasm32", test))]`
/// gate in Phase 7 — native desktop now has a real inline rename UX,
/// so this function ships unconditionally.
pub fn rename_board(boards: &mut [Board], key: &str, new_title: &str) -> bool {
    let trimmed = new_title.trim();
    if trimmed.is_empty() {
        return false;
    }
    let Some(b) = boards.iter_mut().find(|b| b.key == key) else {
        return false;
    };
    trimmed.clone_into(&mut b.title);
    true
}

/// Slugify delegate. The single source of truth lives in
/// `upeg_runtime::pegboard::slugify` so a board added in Desktop hashes
/// to the same key as the equivalent title typed in TUI. Re-exporting
/// keeps existing call sites (`crate::features::boards::slugify`) and
/// the local test suite working unchanged.
pub use upeg_runtime::pegboard::slugify;

/// If `base` collides with an existing key, append `-2`, `-3`, ... until unique.
fn dedupe_key(base: &str, boards: &[Board]) -> String {
    let exists = |k: &str| boards.iter().any(|b| b.key == k);
    if !exists(base) {
        return base.to_string();
    }
    let max_attempt = boards.len() + 2;
    for n in 2..=max_attempt {
        let candidate = format!("{base}-{n}");
        if !exists(&candidate) {
            return candidate;
        }
    }
    format!("{base}-{}", max_attempt + 1)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn board_guidance_survives_ui_conversion_and_serialization() {
        let json = r##"[{"key":"dev","title":"Dev","guidance":{"description":"개발 작업","instructions":"# 순서\n\n    cargo test\n"}}]"##;
        let boards = deserialize_boards(json).expect("read boards");
        let exported: serde_json::Value =
            serde_json::from_str(&serialize_boards(&boards)).expect("read json");

        assert_eq!(exported[0]["guidance"]["description"], "개발 작업");
        assert_eq!(
            exported[0]["guidance"]["instructions"],
            "# 순서\n\n    cargo test\n"
        );
    }

    #[test]
    fn owned_board_keys_survive_rename_serialization_and_deletion() {
        let mut boards = default_boards();
        let key = add_board(&mut boards, "Custom Work").expect("add");
        assert!(rename_board(&mut boards, &key, "새 제목"));
        let saved = serialize_boards(&boards);
        drop(boards);
        let mut restored = deserialize_boards(&saved).expect("restore");
        let board = restored
            .iter()
            .find(|board| board.key == key)
            .expect("board");
        assert_eq!(board.title, "새 제목");
        assert!(remove_board(&mut restored, &key));
        assert_eq!(key, "custom-work");
    }

    #[test]
    fn default_has_three_boards() {
        let b = default_boards();
        assert_eq!(b.len(), 3);
        let keys: Vec<&str> = b.iter().map(|b| b.key.as_str()).collect();
        assert_eq!(keys, vec!["dev", "trading", "personal"]);
    }

    #[test]
    fn serialization_round_trips() {
        let original = default_boards();
        let json = serialize_boards(&original);
        let back = deserialize_boards(&json).expect("parse");
        assert_eq!(back, original);
    }

    #[test]
    fn deserialize_boards_garbage_returns_none() {
        assert!(deserialize_boards("not json").is_none());
        assert!(deserialize_boards("42").is_none());
    }

    #[test]
    fn add_board_slugifies_title_and_dedupes() {
        let mut boards = default_boards();
        let key = add_board(&mut boards, "My Board!").expect("added");
        assert_eq!(key, "my-board");
        assert_eq!(boards.len(), 4);

        // Duplicate title gets a suffix
        let key2 = add_board(&mut boards, "My Board").expect("added");
        assert_eq!(key2, "my-board-2");
        assert_eq!(boards.len(), 5);
    }

    #[test]
    fn add_board_rejects_empty_title() {
        let mut boards = default_boards();
        assert!(add_board(&mut boards, "").is_none());
        assert!(add_board(&mut boards, "   ").is_none());
        assert_eq!(boards.len(), 3);
    }

    #[test]
    fn remove_board_operates_by_key() {
        let mut boards = default_boards();
        assert!(remove_board(&mut boards, "dev"));
        assert_eq!(boards.len(), 2);
        assert!(!remove_board(&mut boards, "nonexistent"));
        assert_eq!(boards.len(), 2);
    }

    #[test]
    fn rename_board_changes_only_the_title() {
        let mut boards = default_boards();
        assert!(rename_board(&mut boards, "dev", "Development"));
        let dev = boards.iter().find(|b| b.key == "dev").unwrap();
        assert_eq!(dev.title, "Development");
        // Key stays the same
        assert!(!rename_board(&mut boards, "nonexistent", "X"));
    }

    #[test]
    fn rename_board_rejects_empty_title() {
        let mut boards = default_boards();
        assert!(!rename_board(&mut boards, "dev", ""));
        assert!(!rename_board(&mut boards, "dev", "  "));
        let dev = boards.iter().find(|b| b.key == "dev").unwrap();
        assert_eq!(dev.title, "Dev");
    }

    #[test]
    fn slugify_handles_various_inputs() {
        assert_eq!(slugify(""), "board");
        assert_eq!(slugify("   "), "board");
        assert_eq!(slugify("Hello World"), "hello-world");
        assert_eq!(slugify("UPPER_case"), "upper-case");
        assert_eq!(slugify("special!!!chars"), "special-chars");
        assert_eq!(slugify("trailing---"), "trailing");
        assert_eq!(slugify("already-slug"), "already-slug");
    }

    #[test]
    fn dedupe_key_returns_base_when_unique() {
        let boards: Vec<Board> = vec![];
        assert_eq!(dedupe_key("foo", &boards), "foo");
    }

    #[test]
    fn dedupe_key_appends_suffix_on_collision() {
        let boards = default_boards();
        assert_eq!(dedupe_key("dev", &boards), "dev-2");
        assert_eq!(dedupe_key("trading", &boards), "trading-2");
    }
}
