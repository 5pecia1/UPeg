use super::*;

#[test]
fn recent_signals_keep_sparse_tools_and_rank_by_timestamp_before_insert_id() {
    let mut store = Store::open_in_memory().expect("in-memory store");
    store
        .append_execution_record(&log_record("sparse.first", 70))
        .expect("append");
    for timestamp in 1..=100 {
        store
            .append_execution_record(&log_record("busy.tool", timestamp))
            .expect("append");
    }
    for (id, timestamp) in [("sparse.tied", 100), ("busy.tool", 3), ("sparse.last", 69)] {
        store
            .append_execution_record(&log_record(id, timestamp))
            .expect("append");
    }

    let ids = store
        .recent_execution_search_signals()
        .expect("recent signals")
        .recent
        .into_iter()
        .map(|signal| (signal.tool_id, signal.rank))
        .collect::<Vec<_>>();
    assert_eq!(
        ids,
        [
            ("sparse.tied".to_owned(), 0),
            ("busy.tool".to_owned(), 1),
            ("sparse.first".to_owned(), 2),
            ("sparse.last".to_owned(), 3),
        ]
    );
}
