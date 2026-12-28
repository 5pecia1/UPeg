//! Unit + fixture tests for the pegboard FRB surface (`super`).
//!
//! Split out of `pegboard.rs` per the workspace test-layout convention
//! (docs/rules/engineering-rules.md §10): the inline `#[cfg(test)]` block had grown
//! past the ~200-LoC budget for colocated tests. Shared fixtures live here;
//! `shared_state_tests.rs` is `include!`d so it reuses them.

use super::*;
use crate::api::test_support::run_with_storage_backup;
use upeg_core::{ALL_SURFACES, InputSpec, Invoker, OutputSpec, PegboardUnits, PinKind, Source};
use upeg_pegboard_ui::features::boards::Board;
use upeg_runtime::toolbox_add_tool_managed;

const EXPECTED_FIXED_BOARD_COLS: u32 = 6;

#[test]
fn duplicate_pins_keep_independent_presets_and_dispatch_results() {
    run_with_storage_backup(|| {
        let board = create_board("Duplicate pin presets".to_string()).unwrap();
        let first = add_pin(board.clone(), "num.hex_to_decimal".to_string()).unwrap();
        let second = add_pin(board.clone(), "num.hex_to_decimal".to_string()).unwrap();
        assert_ne!(first, second);
        set_pin_args_preset(
            board.clone(),
            first.clone(),
            r#"{"input":"0x10"}"#.to_string(),
        )
        .unwrap();
        set_pin_args_preset(
            board.clone(),
            second.clone(),
            r#"{"input":"0x20"}"#.to_string(),
        )
        .unwrap();

        let snapshot = load_layout_snapshot(board.clone());
        assert_eq!(
            snapshot
                .placements
                .iter()
                .filter(|p| p.tool_id == "num.hex_to_decimal")
                .count(),
            2
        );
        let first_result = crate::api::tools::dispatch_tool(
            "num.hex_to_decimal".to_string(),
            "{}".to_string(),
            Some(board.clone()),
            Some(first.clone()),
            false,
        );
        let second_result = crate::api::tools::dispatch_tool(
            "num.hex_to_decimal".to_string(),
            "{}".to_string(),
            Some(board.clone()),
            Some(second.clone()),
            false,
        );
        assert!(first_result.ok && second_result.ok);
        assert_ne!(
            first_result.outputs[0].value,
            second_result.outputs[0].value
        );

        remove_pin(board.clone(), first).unwrap();
        let after = load_layout_snapshot(board);
        assert_eq!(
            after
                .placements
                .iter()
                .filter(|p| p.tool_id == "num.hex_to_decimal")
                .count(),
            1
        );
        assert_eq!(after.placements[0].pin_id, second);
    });
}

/// Build a `ToolMeta` for fixture-only PegboardUnits coverage. Each
/// helper creates a fresh `local_id` so collisions never bubble up
/// across tests.
fn fixture_meta(local: &'static str, units: PegboardUnits) -> upeg_core::ToolMeta {
    upeg_core::ToolMeta {
        id: format!("frb_pegboard_test.{local}"),
        toolkit: "frb_pegboard_test".into(),
        local_id: local.into(),
        tags: Vec::new(),
        display_label: "frb pegboard test".into(),
        description: String::new(),
        input_spec: InputSpec::empty(),
        output_spec: OutputSpec::empty(),
        primary_output_id: None,
        effect: upeg_core::ToolEffect::Unknown,
        presentation: None,
        source: Source::UserInput,
        pin: PinKind::Inline,
        pegboard_units: units,
        invoker: Invoker::Function,
        surfaces: ALL_SURFACES.to_vec(),
        boards: Vec::new(),
    }
}

#[test]
fn placement_dto_maps_u1_tool_to_1x1() {
    let _guard = toolbox_add_tool_managed(fixture_meta("u1_tool", PegboardUnits::U1));
    let placement = Placement::new("frb_pegboard_test.u1_tool", 3, 2);
    let dto = placement_dto_from(&placement);
    assert_eq!(dto.w, 1);
    assert_eq!(dto.h, 1);
    // x/y mirror the placement coordinates.
    assert_eq!(dto.x, 3);
    assert_eq!(dto.y, 2);
}

#[test]
fn layout_snapshot_always_exposes_board_cols_as_6() {
    run_with_storage_backup(|| {
        let _guard = toolbox_add_tool_managed(fixture_meta("legacy_beyond_six", PegboardUnits::U2));
        let tool_id = "frb_pegboard_test.legacy_beyond_six";
        let board_key = create_board("FRB Legacy Six Columns".to_string())
            .expect("create isolated legacy board");
        let legacy_anchor_x = u32::from(upeg_core::BOARD_COLS) + 1;
        let layouts_json = format!(
            r#"{{"{board_key}":[{{"tool_id":"{tool_id}","x":{legacy_anchor_x},"y":0}}]}}"#,
        );
        upeg_sources::pegboard::save_layouts_json(&layouts_json).expect("legacy layout save");

        let snapshot = load_layout_snapshot_for_filter(board_key, None);

        assert_eq!(u32::from(upeg_core::BOARD_COLS), EXPECTED_FIXED_BOARD_COLS);
        assert_eq!(snapshot.board_cols, EXPECTED_FIXED_BOARD_COLS);
        let moved = snapshot
            .placements
            .iter()
            .find(|placement| placement.tool_id == tool_id)
            .expect("snapshot must contain reconciled legacy pin");
        assert!(moved.x + moved.w <= EXPECTED_FIXED_BOARD_COLS);
    });
}

#[test]
fn placement_dto_maps_u2_tool_to_2x1() {
    let _guard = toolbox_add_tool_managed(fixture_meta("u2_tool", PegboardUnits::U2));
    let placement = Placement::new("frb_pegboard_test.u2_tool", 0, 0);
    let dto = placement_dto_from(&placement);
    assert_eq!(dto.w, 2);
    assert_eq!(dto.h, 1);
}

#[test]
fn placement_dto_maps_u2t_tool_to_1x2() {
    let _guard = toolbox_add_tool_managed(fixture_meta("u2t_tool", PegboardUnits::U2T));
    let placement = Placement::new("frb_pegboard_test.u2t_tool", 1, 1);
    let dto = placement_dto_from(&placement);
    assert_eq!(dto.w, 1);
    assert_eq!(dto.h, 2);
}

#[test]
fn placement_dto_falls_back_to_1x1_for_unregistered_tool() {
    // Unknown tool ids fall back to (1, 1) per
    // `upeg_runtime::pegboard::placement_size`'s contract.
    let placement = Placement::new("not.registered", 0, 0);
    let dto = placement_dto_from(&placement);
    assert_eq!(dto.w, 1);
    assert_eq!(dto.h, 1);
}

#[test]
fn move_pin_rejects_anchor_outside_u16_range() {
    // anchor_x exceeds u16::MAX → Validation error before any layout
    // mutation happens.
    let err = move_pin("dev".to_string(), "any.tool".to_string(), 70_000, 0)
        .expect_err("anchor_x past u16::MAX must validate-fail");
    match err {
        FrbError::Validation { field, .. } => assert_eq!(field, "anchor_x"),
        other => panic!("unexpected error variant: {other:?}"),
    }
}

#[test]
fn move_pin_adjusts_out_of_bounds_anchor_instead_of_extending_right() {
    run_with_storage_backup(|| {
        let _guard = toolbox_add_tool_managed(fixture_meta("clamped_wide_pin", PegboardUnits::U2));
        let tool_id = "frb_pegboard_test.clamped_wide_pin";
        let board_key =
            create_board("FRB Clamped Width".to_string()).expect("create isolated clamp board");
        pin_tool(board_key.clone(), tool_id.to_string()).expect("pin clamped fixture");

        let anchor_x = u32::from(upeg_core::BOARD_COLS) + 1;
        move_pin(board_key.clone(), tool_id.to_string(), anchor_x, 0)
            .expect("x beyond BOARD_COLS must be clamped inside the fixed board");

        let snapshot = load_layout_snapshot(board_key);
        let moved = snapshot
            .placements
            .iter()
            .find(|placement| placement.tool_id == tool_id)
            .expect("snapshot must contain moved pin");
        assert_eq!(snapshot.board_cols, EXPECTED_FIXED_BOARD_COLS);
        assert_ne!(moved.x, anchor_x);
        assert_eq!(moved.x, EXPECTED_FIXED_BOARD_COLS - moved.w);
        assert!(moved.x + moved.w <= EXPECTED_FIXED_BOARD_COLS);
    });
}

#[test]
fn reorder_pin_swaps_neighbouring_pins_atomically() {
    run_with_storage_backup(|| {
        let _guard_a = toolbox_add_tool_managed(fixture_meta("reorder_a", PegboardUnits::U1));
        let _guard_b = toolbox_add_tool_managed(fixture_meta("reorder_b", PegboardUnits::U1));
        let _guard_c = toolbox_add_tool_managed(fixture_meta("reorder_c", PegboardUnits::U1));
        let tool_a = "frb_pegboard_test.reorder_a";
        let tool_b = "frb_pegboard_test.reorder_b";
        let tool_c = "frb_pegboard_test.reorder_c";
        let board_key =
            create_board("FRB Atomic Reorder".to_string()).expect("create reorder board");

        pin_tool(board_key.clone(), tool_a.to_string()).expect("pin tool a");
        pin_tool(board_key.clone(), tool_b.to_string()).expect("pin tool b");
        pin_tool(board_key.clone(), tool_c.to_string()).expect("pin tool c");

        reorder_pin(
            board_key.clone(),
            tool_a.to_string(),
            OrderDirectionDto::Next,
        )
        .expect("reorder next");

        let snapshot = load_layout_snapshot(board_key);
        let at = |tool_id: &str| {
            snapshot
                .placements
                .iter()
                .find(|placement| placement.tool_id == tool_id)
                .map(|placement| (placement.x, placement.y))
        };
        assert_eq!(at(tool_a), Some((1, 0)));
        assert_eq!(at(tool_b), Some((0, 0)));
        assert_eq!(at(tool_c), Some((2, 0)));
    });
}

#[test]
fn invalid_pin_move_returns_validation_error_as_before() {
    let oversized_anchor_x = u32::from(u16::MAX) + 1;
    let err = move_pin(
        "dev".to_string(),
        "frb_pegboard_test.invalid_move".to_string(),
        oversized_anchor_x,
        0,
    )
    .expect_err("anchor_x past u16::MAX must validate-fail");
    match err {
        FrbError::Validation { field, .. } => assert_eq!(field, "anchor_x"),
        other => panic!("unexpected error variant: {other:?}"),
    }
}

fn boards_fixture() -> Vec<Board> {
    vec![
        Board {
            key: "dev".into(),
            title: "Dev".into(),
            guidance: upeg_core::BoardGuidance::default(),
        },
        Board {
            key: "media".into(),
            title: "Media".into(),
            guidance: upeg_core::BoardGuidance::default(),
        },
        Board {
            key: "misc".into(),
            title: "Misc".into(),
            guidance: upeg_core::BoardGuidance::default(),
        },
    ]
}

fn layouts_with(map: &[(&'static str, &[&str])]) -> BoardLayouts {
    let mut out = BoardLayouts::new();
    for (key, tools) in map {
        let placements: Vec<Placement> = tools
            .iter()
            .enumerate()
            .map(|(i, t)| Placement::new(*t, u16::try_from(i).unwrap_or(0), 0))
            .collect();
        out.insert((*key).to_owned(), placements);
    }
    out
}

fn placement_signature(placements: &[PlacementDto]) -> Vec<(String, u32, u32, u32, u32)> {
    let mut out: Vec<_> = placements
        .iter()
        .map(|placement| {
            (
                placement.tool_id.clone(),
                placement.x,
                placement.y,
                placement.w,
                placement.h,
            )
        })
        .collect();
    out.sort();
    out
}

#[test]
fn pinned_boards_for_tool_returns_board_keys_where_tool_is_pinned() {
    let boards = boards_fixture();
    let layouts = layouts_with(&[
        ("dev", &["num.hex_to_decimal"]),
        ("media", &["id.uuid_v7"]),
        ("misc", &["num.hex_to_decimal", "id.uuid_v7"]),
    ]);
    let pinned: Vec<&str> = boards
        .iter()
        .filter(|board| {
            layouts
                .get(&board.key)
                .is_some_and(|v| v.iter().any(|p| p.tool_id == "num.hex_to_decimal"))
        })
        .map(|b| b.key.as_str())
        .collect();
    assert_eq!(pinned, vec!["dev", "misc"]);
}

#[test]
fn pinned_boards_for_tool_returns_empty_when_unpinned() {
    let boards = boards_fixture();
    let layouts = layouts_with(&[("dev", &["num.hex_to_decimal"]), ("media", &["id.uuid_v7"])]);
    let pinned: Vec<&str> = boards
        .iter()
        .filter(|board| {
            layouts
                .get(&board.key)
                .is_some_and(|v| v.iter().any(|p| p.tool_id == "memo.scratch"))
        })
        .map(|b| b.key.as_str())
        .collect();
    assert!(pinned.is_empty(), "memo.scratch is not pinned anywhere");
}

#[test]
fn count_for_tag_dto_returns_total_count_for_all_tag() {
    upeg_toolkit_catalog::register_embedded_metadata().expect("register builtin metadata");
    let n = count_for_tag(ALL_TAG.to_string());
    // Real toolbox has > 0 tools.
    assert!(n > 0, "ALL_TAG count must include every registered tool");
}

#[test]
fn count_for_tag_dto_returns_zero_for_unregistered_tag() {
    let n = count_for_tag("__no_such_tag_zzz__".to_string());
    assert_eq!(n, 0);
}

#[test]
fn preview_push_returns_pushed_placements_when_pin_overlaps_anchor() {
    run_with_storage_backup(|| {
        // F16 — push-placement preview surfaces the layout that WOULD
        // result if the user dropped `tool_id` at `(anchor_x, anchor_y)`,
        // without mutating the persisted board. The Dart canvas uses
        // this to paint ghosted overlays during the move-mode preview.
        //
        // Register a fixture tool and pre-pin it AND a second fixture
        // at row 0 so they overlap when the dragged tool lands at (0,0).
        let unique_pin_a = "frb_t5_push_preview.tool_a";
        let unique_pin_b = "frb_t5_push_preview.tool_b";
        let meta_a = upeg_core::ToolMeta {
            id: unique_pin_a.into(),
            toolkit: "frb_t5_push_preview".into(),
            local_id: "tool_a".into(),
            tags: Vec::new(),
            display_label: "tool a".into(),
            description: String::new(),
            input_spec: InputSpec::empty(),
            output_spec: OutputSpec::empty(),
            primary_output_id: None,
            effect: upeg_core::ToolEffect::Unknown,
            presentation: None,
            source: Source::UserInput,
            pin: PinKind::Inline,
            pegboard_units: PegboardUnits::U1,
            invoker: Invoker::Function,
            surfaces: ALL_SURFACES.to_vec(),
            boards: Vec::new(),
        };
        let meta_b = upeg_core::ToolMeta {
            id: unique_pin_b.into(),
            toolkit: "frb_t5_push_preview".into(),
            local_id: "tool_b".into(),
            tags: Vec::new(),
            display_label: "tool b".into(),
            description: String::new(),
            input_spec: InputSpec::empty(),
            output_spec: OutputSpec::empty(),
            primary_output_id: None,
            effect: upeg_core::ToolEffect::Unknown,
            presentation: None,
            source: Source::UserInput,
            pin: PinKind::Inline,
            pegboard_units: PegboardUnits::U1,
            invoker: Invoker::Function,
            surfaces: ALL_SURFACES.to_vec(),
            boards: Vec::new(),
        };
        let _ga = toolbox_add_tool_managed(meta_a);
        let _gb = toolbox_add_tool_managed(meta_b);
        let board_key =
            create_board("FRB T5 Push Preview".to_string()).expect("create isolated preview board");

        // Seed both tools on the isolated board at (0,0) and
        // (1,0). When tool_b is previewed at (0,0) it should
        // displace tool_a — the returned preview must include
        // BOTH ids and tool_a's new position must differ from
        // (0,0).
        pin_tool(board_key.clone(), unique_pin_a.to_string()).expect("pin tool a");
        pin_tool(board_key.clone(), unique_pin_b.to_string()).expect("pin tool b");
        move_pin(board_key.clone(), unique_pin_a.to_string(), 0, 0).expect("move tool a");
        move_pin(board_key.clone(), unique_pin_b.to_string(), 1, 0).expect("move tool b");

        let preview = preview_push(board_key, unique_pin_b.to_string(), 0, 0);
        assert!(
            !preview.is_empty(),
            "preview_push with a colliding anchor must return placements"
        );
        let dragged = preview
            .iter()
            .find(|p| p.tool_id == unique_pin_b)
            .expect("preview must include the dragged tool");
        assert_eq!((dragged.x, dragged.y), (0, 0));
        let displaced = preview
            .iter()
            .find(|p| p.tool_id == unique_pin_a)
            .expect("preview must include the displaced tool");
        assert!(
            (displaced.x, displaced.y) != (0, 0),
            "displaced tool must move out of the dragged anchor cell"
        );
    });
}

#[test]
fn preview_push_returns_empty_for_unregistered_tool() {
    // F16 — unknown tool ids return an empty preview so the Dart
    // canvas can hide the overlay without a separate "should show"
    // signal. Mirrors the same `placement_size == 0` guard
    // `move_pin` uses.
    let preview = preview_push("dev".to_string(), "no.such.tool.frb_t5".to_string(), 0, 0);
    assert!(preview.is_empty(), "unknown tool must yield empty preview");
}

#[test]
fn preview_push_returns_same_six_column_reflow_as_commit() {
    run_with_storage_backup(|| {
        let _dragged_guard =
            toolbox_add_tool_managed(fixture_meta("preview_commit_dragged", PegboardUnits::U2));
        let _blocker_guard =
            toolbox_add_tool_managed(fixture_meta("preview_commit_blocker", PegboardUnits::U2));
        let dragged_id = "frb_pegboard_test.preview_commit_dragged";
        let blocker_id = "frb_pegboard_test.preview_commit_blocker";
        let board_key =
            create_board("FRB Preview Commit".to_string()).expect("create isolated preview board");
        pin_tool(board_key.clone(), dragged_id.to_string()).expect("pin dragged fixture");
        pin_tool(board_key.clone(), blocker_id.to_string()).expect("pin blocker fixture");
        move_pin(
            board_key.clone(),
            blocker_id.to_string(),
            EXPECTED_FIXED_BOARD_COLS - 2,
            0,
        )
        .expect("place blocker at the last U2 start column");

        let anchor_x = u32::from(upeg_core::BOARD_COLS) + 1;
        let preview = preview_push(board_key.clone(), dragged_id.to_string(), anchor_x, 0);
        assert!(
            !preview.is_empty(),
            "preview beyond BOARD_COLS must return fixed-width projected placements"
        );
        let moved = preview
            .iter()
            .find(|placement| placement.tool_id == dragged_id)
            .expect("preview must contain moved pin");
        assert_eq!(moved.x, EXPECTED_FIXED_BOARD_COLS - moved.w);
        assert!(
            preview
                .iter()
                .all(|placement| placement.x + placement.w <= EXPECTED_FIXED_BOARD_COLS),
            "preview must not horizontally expand beyond six columns"
        );

        move_pin(board_key.clone(), dragged_id.to_string(), anchor_x, 0)
            .expect("commit beyond BOARD_COLS must use the same fixed-width reflow");
        let committed = load_layout_snapshot(board_key);

        assert_eq!(
            placement_signature(&preview),
            placement_signature(&committed.placements)
        );
    });
}

#[test]
fn count_for_tag_dto_counts_only_tools_with_tag() {
    // Register a fixture tool with a unique tag; assert the count
    // rises by exactly one.
    let unique_tag = "frb_q3_test_tag";
    let meta = upeg_core::ToolMeta {
        id: "frb_q3_test.tagged_one".into(),
        toolkit: "frb_q3_test".into(),
        local_id: "tagged_one".into(),
        tags: vec![unique_tag.to_owned()],
        display_label: "frb q3 test".into(),
        description: String::new(),
        input_spec: InputSpec::empty(),
        output_spec: OutputSpec::empty(),
        primary_output_id: None,
        effect: upeg_core::ToolEffect::Unknown,
        presentation: None,
        source: Source::UserInput,
        pin: PinKind::Inline,
        pegboard_units: PegboardUnits::U1,
        invoker: Invoker::Function,
        surfaces: ALL_SURFACES.to_vec(),
        boards: Vec::new(),
    };
    let _guard = toolbox_add_tool_managed(meta);
    let n = count_for_tag(unique_tag.to_string());
    assert_eq!(n, 1);
}

#[test]
fn tools_for_tag_filters_by_runtime_tag_labels() {
    let tool_id = "frb_effective_tag.fixture";
    let meta = upeg_core::ToolMeta {
        id: tool_id.into(),
        toolkit: "frb_effective_tag".into(),
        local_id: "fixture".into(),
        tags: Vec::new(),
        display_label: "effective tag fixture".into(),
        description: String::new(),
        input_spec: InputSpec::empty(),
        output_spec: OutputSpec::empty(),
        primary_output_id: None,
        effect: upeg_core::ToolEffect::Unknown,
        presentation: None,
        source: Source::UserInput,
        pin: PinKind::Inline,
        pegboard_units: PegboardUnits::U1,
        invoker: Invoker::Function,
        surfaces: ALL_SURFACES.to_vec(),
        boards: Vec::new(),
    };
    let _guard = toolbox_add_tool_managed(meta);

    let hits = tools_for_tag("pure".to_string());
    let hit = hits
        .iter()
        .find(|tool| tool.id == tool_id)
        .expect("runtime invoker tag must match tools_for_tag");

    assert!(
        hit.tags.iter().any(|tag| tag == "pure"),
        "ToolDto.tags must expose effective runtime tags, not only raw manifest tags"
    );
}

#[test]
fn filtered_layout_snapshot_narrows_placements_by_runtime_tag() {
    run_with_storage_backup(|| {
        let tool_id = "frb_filtered_layout.fixture";
        let meta = upeg_core::ToolMeta {
            id: tool_id.into(),
            toolkit: "frb_filtered_layout".into(),
            local_id: "fixture".into(),
            tags: Vec::new(),
            display_label: "filtered layout fixture".into(),
            description: String::new(),
            input_spec: InputSpec::empty(),
            output_spec: OutputSpec::empty(),
            primary_output_id: None,
            effect: upeg_core::ToolEffect::Unknown,
            presentation: None,
            source: Source::UserInput,
            pin: PinKind::Inline,
            pegboard_units: PegboardUnits::U1,
            invoker: Invoker::Function,
            surfaces: ALL_SURFACES.to_vec(),
            boards: Vec::new(),
        };
        let _guard = toolbox_add_tool_managed(meta);
        let board_key = create_board("FRB Filtered Layout".to_string()).expect("create board");
        pin_tool(board_key.clone(), tool_id.to_string()).expect("pin fixture");

        let matched = load_layout_snapshot_for_filter(board_key.clone(), Some("pure".to_string()));
        assert!(
            matched
                .placements
                .iter()
                .any(|placement| placement.tool_id == tool_id),
            "runtime pure tag should include the pinned fixture"
        );

        let missing =
            load_layout_snapshot_for_filter(board_key, Some("__missing_tag__".to_string()));
        assert!(
            missing.placements.is_empty(),
            "unknown tag should filter the layout to zero placements"
        );
    });
}

include!("shared_state_tests.rs");

// ─── span / args-preset overrides ──────────────────────────────────────

#[test]
fn placement_dto_exposes_span_override_as_effective_size_and_fields() {
    let _guard = toolbox_add_tool_managed(fixture_meta("span_dto_tool", PegboardUnits::U1));
    let placement = Placement::new("frb_pegboard_test.span_dto_tool", 0, 0)
        .with_span(Some(PinSpan::new(
            ColSpan::new(3).expect("test cols"),
            RowSpan::new(2).expect("test rows"),
        )))
        .with_args_preset(Some(
            ArgsPreset::parse(r#"{"city":"Seoul"}"#).expect("test preset"),
        ));
    let dto = placement_dto_from(&placement);
    assert_eq!((dto.w, dto.h), (3, 2), "w/h must be the effective span");
    assert_eq!(dto.span_cols, Some(3));
    assert_eq!(dto.span_rows, Some(2));
    assert_eq!(dto.args_preset_json.as_deref(), Some(r#"{"city":"Seoul"}"#));

    let plain = placement_dto_from(&Placement::new("frb_pegboard_test.span_dto_tool", 0, 0));
    assert_eq!((plain.w, plain.h), (1, 1));
    assert_eq!(plain.span_cols, None);
    assert_eq!(plain.span_rows, None);
    assert_eq!(plain.args_preset_json, None);
}

#[test]
fn set_pin_span_persists_and_clear_restores_manifest_size() {
    run_with_storage_backup(|| {
        let _guard = toolbox_add_tool_managed(fixture_meta("span_rt_tool", PegboardUnits::U1));
        let tool_id = "frb_pegboard_test.span_rt_tool";
        let board_key = create_board("FRB Span RT".to_string()).expect("create board");
        pin_tool(board_key.clone(), tool_id.to_string()).expect("pin tool");

        set_pin_span(board_key.clone(), tool_id.to_string(), 2, 3).expect("set span");
        let snapshot = load_layout_snapshot(board_key.clone());
        let dto = snapshot
            .placements
            .iter()
            .find(|p| p.tool_id == tool_id)
            .expect("pin exists");
        assert_eq!((dto.w, dto.h), (2, 3));
        assert_eq!((dto.span_cols, dto.span_rows), (Some(2), Some(3)));

        clear_pin_span(board_key.clone(), tool_id.to_string()).expect("clear span");
        let snapshot = load_layout_snapshot(board_key);
        let dto = snapshot
            .placements
            .iter()
            .find(|p| p.tool_id == tool_id)
            .expect("pin exists");
        assert_eq!((dto.w, dto.h), (1, 1));
        assert_eq!((dto.span_cols, dto.span_rows), (None, None));
    });
}

#[test]
fn set_pin_span_rejects_out_of_range_values_as_validation_error() {
    let too_wide = u32::from(upeg_core::BOARD_COLS) + 1;
    for (cols, rows, field) in [(0, 1, "cols"), (too_wide, 1, "cols"), (1, 0, "rows")] {
        match set_pin_span("dev".to_string(), "any.tool".to_string(), cols, rows) {
            Err(FrbError::Validation { field: got, .. }) => {
                assert_eq!(got, field, "cols={cols} rows={rows}");
            }
            other => panic!("expected Validation for cols={cols} rows={rows}, got {other:?}"),
        }
    }
}

#[test]
fn set_pin_args_preset_persists_and_rejects_non_object() {
    run_with_storage_backup(|| {
        let _guard = toolbox_add_tool_managed(fixture_meta("preset_rt_tool", PegboardUnits::U1));
        let tool_id = "frb_pegboard_test.preset_rt_tool";
        let board_key = create_board("FRB Preset RT".to_string()).expect("create board");
        pin_tool(board_key.clone(), tool_id.to_string()).expect("pin tool");

        set_pin_args_preset(
            board_key.clone(),
            tool_id.to_string(),
            r#" { "days" : 3 } "#.to_string(),
        )
        .expect("set preset");
        let dto_preset = |board_key: String| {
            load_layout_snapshot(board_key)
                .placements
                .iter()
                .find(|p| p.tool_id == tool_id)
                .and_then(|p| p.args_preset_json.clone())
        };
        assert_eq!(
            dto_preset(board_key.clone()).as_deref(),
            Some(r#"{"days":3}"#),
            "preset must round-trip as canonical JSON"
        );

        match set_pin_args_preset(board_key.clone(), tool_id.to_string(), "[]".to_string()) {
            Err(FrbError::Validation { field, .. }) => assert_eq!(field, "args_preset"),
            other => panic!("expected Validation for non-object preset, got {other:?}"),
        }

        clear_pin_args_preset(board_key.clone(), tool_id.to_string()).expect("clear preset");
        assert_eq!(dto_preset(board_key), None);
    });
}

#[test]
fn set_pin_span_pushes_overlapping_neighbour_when_growing() {
    run_with_storage_backup(|| {
        let _guard_a = toolbox_add_tool_managed(fixture_meta("span_push_a", PegboardUnits::U1));
        let _guard_b = toolbox_add_tool_managed(fixture_meta("span_push_b", PegboardUnits::U1));
        let grown_id = "frb_pegboard_test.span_push_a";
        let neighbour_id = "frb_pegboard_test.span_push_b";
        let board_key = create_board("FRB Span Push".to_string()).expect("create board");
        pin_tool(board_key.clone(), grown_id.to_string()).expect("pin a");
        pin_tool(board_key.clone(), neighbour_id.to_string()).expect("pin b");
        // a=(0,0), b=(1,0). Widening a to 2 columns intrudes on b's cell.
        set_pin_span(board_key.clone(), grown_id.to_string(), 2, 1).expect("set span");

        let snapshot = load_layout_snapshot(board_key);
        let find = |id: &str| {
            snapshot
                .placements
                .iter()
                .find(|p| p.tool_id == id)
                .cloned()
                .expect("pin exists")
        };
        let grown = find(grown_id);
        let neighbour = find(neighbour_id);
        assert_eq!(
            (grown.x, grown.y, grown.w),
            (0, 0, 2),
            "anchor is preserved"
        );
        assert!(
            neighbour.x >= 2 || neighbour.y > 0,
            "neighbour must be pushed to a non-overlapping cell: ({}, {})",
            neighbour.x,
            neighbour.y
        );
    });
}

#[test]
fn preview_resize_returns_same_push_result_as_commit_without_changing_state() {
    run_with_storage_backup(|| {
        let _guard_a = toolbox_add_tool_managed(fixture_meta("resize_prev_a", PegboardUnits::U1));
        let _guard_b = toolbox_add_tool_managed(fixture_meta("resize_prev_b", PegboardUnits::U1));
        let grown_id = "frb_pegboard_test.resize_prev_a";
        let neighbour_id = "frb_pegboard_test.resize_prev_b";
        let board_key = create_board("FRB Resize Preview".to_string()).expect("create board");
        pin_tool(board_key.clone(), grown_id.to_string()).expect("pin a");
        pin_tool(board_key.clone(), neighbour_id.to_string()).expect("pin b");

        let before = load_layout_snapshot(board_key.clone());
        let preview = preview_resize(board_key.clone(), grown_id.to_string(), 2, 1);
        assert!(!preview.is_empty(), "pins must produce a preview");

        // The preview does not change state.
        let after = load_layout_snapshot(board_key.clone());
        let coords = |snap: &LayoutSnapshotDto| {
            snap.placements
                .iter()
                .map(|p| (p.tool_id.clone(), p.x, p.y, p.w, p.h))
                .collect::<Vec<_>>()
        };
        assert_eq!(coords(&before), coords(&after), "preview must be read-only");

        // Preview and commit produce the same push result.
        set_pin_span(board_key.clone(), grown_id.to_string(), 2, 1).expect("commit");
        let committed = load_layout_snapshot(board_key);
        let committed_neighbour = committed
            .placements
            .iter()
            .find(|p| p.tool_id == neighbour_id)
            .expect("neighbour exists");
        let previewed_neighbour = preview
            .iter()
            .find(|p| p.tool_id == neighbour_id)
            .expect("neighbour exists in preview");
        assert_eq!(
            (previewed_neighbour.x, previewed_neighbour.y),
            (committed_neighbour.x, committed_neighbour.y),
            "preview and commit must agree on push results"
        );
    });
}

#[test]
fn preview_resize_returns_empty_for_out_of_range_span_and_unpinned_tool() {
    run_with_storage_backup(|| {
        let _guard = toolbox_add_tool_managed(fixture_meta("resize_prev_bad", PegboardUnits::U1));
        let tool_id = "frb_pegboard_test.resize_prev_bad";
        let board_key = create_board("FRB Resize Bad".to_string()).expect("create board");

        // No pins means an empty vector.
        assert!(preview_resize(board_key.clone(), tool_id.to_string(), 2, 1).is_empty());

        pin_tool(board_key.clone(), tool_id.to_string()).expect("pin tool");
        let too_wide = u32::from(upeg_core::BOARD_COLS) + 1;
        assert!(preview_resize(board_key.clone(), tool_id.to_string(), 0, 1).is_empty());
        assert!(preview_resize(board_key.clone(), tool_id.to_string(), too_wide, 1).is_empty());
        assert!(preview_resize(board_key, tool_id.to_string(), 1, 0).is_empty());
    });
}

#[test]
fn move_pin_clamps_by_span_override_width() {
    run_with_storage_backup(|| {
        let _guard = toolbox_add_tool_managed(fixture_meta("span_clamp_tool", PegboardUnits::U1));
        let tool_id = "frb_pegboard_test.span_clamp_tool";
        let board_key = create_board("FRB Span Clamp".to_string()).expect("create board");
        pin_tool(board_key.clone(), tool_id.to_string()).expect("pin tool");
        set_pin_span(board_key.clone(), tool_id.to_string(), 3, 1).expect("set span");

        // A manifest width of 1 would allow x=5, but with an override
        // width of 3 the max start column must be clamped to 6-3=3.
        move_pin(board_key.clone(), tool_id.to_string(), 5, 0).expect("move");
        let snapshot = load_layout_snapshot(board_key);
        let dto = snapshot
            .placements
            .iter()
            .find(|p| p.tool_id == tool_id)
            .expect("pin exists");
        assert_eq!(dto.x, 3, "must clamp by the override width");
        assert!(dto.x + dto.w <= EXPECTED_FIXED_BOARD_COLS);
    });
}

/// The Project Manifest owns the boards it declares: it re-merges them
/// on the very next load, so a delete cannot succeed — it can only
/// sweep the board's stored row and tombstone every pin on it.
///
/// TUI and desktop/PWA are different code paths onto the same store
/// (`upeg_sources::pegboard::remove_board` vs. this module's
/// [`delete_board`]), so the refusal is asserted on BOTH here: the FRB
/// side used to call the unguarded `upeg_pegboard_ui` primitive and
/// destroyed exactly those pins.
#[cfg(not(target_arch = "wasm32"))]
#[test]
fn project_board_delete_is_rejected_on_both_tui_and_frb_paths() {
    use super::project_scope_test_support::ScopedProjectBoard;

    const PROJECT_BOARD_ID: &str = "frb-parity-proj";

    run_with_storage_backup(|| {
        let _project = ScopedProjectBoard::declare(PROJECT_BOARD_ID, "FRB Parity Project");

        // FRB (desktop/PWA) path.
        match delete_board(PROJECT_BOARD_ID.to_string()) {
            Err(crate::api::boot::FrbError::Validation { field, .. }) => {
                assert_eq!(field, "board_key");
            }
            other => panic!("project board delete must be rejected, got {other:?}"),
        }

        // TUI path — a different primitive touching the same store.
        let mut state = upeg_sources::pegboard::load_state();
        assert!(
            !upeg_sources::pegboard::remove_board(&mut state, PROJECT_BOARD_ID),
            "the TUI path cannot delete a project board either"
        );

        // The rejection must not touch the store: the board stays as-is.
        let boards = upeg_sources::pegboard::board_keys_in(&upeg_sources::pegboard::load_state());
        assert!(
            boards.iter().any(|key| key == PROJECT_BOARD_ID),
            "rejected delete removed a board: {boards:?}"
        );
    });
}

/// A global board is still deletable — the guard must be about project
/// declarations, not about board deletion in general.
#[cfg(not(target_arch = "wasm32"))]
#[test]
fn global_board_is_still_deletable() {
    run_with_storage_backup(|| {
        let board_key = create_board("FRB Deletable Board".to_string()).expect("create board");
        delete_board(board_key.clone()).expect("global board deletes");
        let boards = upeg_sources::pegboard::board_keys_in(&upeg_sources::pegboard::load_state());
        assert!(
            !boards.contains(&board_key),
            "deleted global board remains: {boards:?}"
        );
    });
}
