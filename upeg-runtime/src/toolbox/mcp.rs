use std::collections::HashSet;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

use upeg_core::{ToolKey, ToolMeta};

use crate::dispatch::{ToolDispatcher, dispatchers_lock, single_text_result_for};
use crate::{DispatchArgs, ToolProvenance, project_scope};

use super::{RuntimeToolEntry, ToolEntries, runtime_tools_lock, toolbox_is_builtin};

/// One MCP tool's execution and provenance live in the same entry as its metadata.
#[derive(Clone)]
pub(super) struct McpTool {
    pub(super) dispatcher: ToolDispatcher,
    pub(super) provenance: ToolProvenance,
    registered: Arc<AtomicBool>,
}

impl McpTool {
    pub(super) fn is_registered(&self) -> bool {
        self.registered.load(Ordering::Acquire)
    }
}

#[derive(Debug)]
pub enum McpToolConflict {
    BuiltIn { id: String },
    Occupied { id: String, toolkit: String },
}

#[derive(Debug)]
pub struct McpToolRegistration {
    ids: Vec<String>,
    registered: Arc<AtomicBool>,
}

impl McpToolRegistration {
    pub fn ids(&self) -> &[String] {
        &self.ids
    }
}

impl Drop for McpToolRegistration {
    fn drop(&mut self) {
        let removed = {
            let _catalog = project_scope::catalog_read_guard();
            self.registered.store(false, Ordering::Release);
            let Ok(mut tools) = runtime_tools_lock().lock() else {
                return;
            };
            self.ids
                .iter()
                .filter_map(|id| {
                    let tool = tools.get(id)?.mcp.as_ref()?;
                    if Arc::ptr_eq(&tool.registered, &self.registered) {
                        crate::execution_requirements::set_tool_execution_requirements(id, None);
                        return tools.shift_remove(id);
                    }
                    None
                })
                .collect::<Vec<_>>()
        };
        // Dropping the last dispatch closure may shut down its upstream.
        drop(removed);
    }
}

fn check_id(
    entries: &ToolEntries,
    id: &str,
    toolkit: &str,
    has_dispatcher: bool,
) -> Result<(), McpToolConflict> {
    let occupied = |toolkit: &str| McpToolConflict::Occupied {
        id: id.to_owned(),
        toolkit: toolkit.to_owned(),
    };
    if toolbox_is_builtin(id) {
        return Err(McpToolConflict::BuiltIn { id: id.to_owned() });
    }
    if let Some(existing) = entries.get(id) {
        return Err(occupied(&existing.meta.toolkit));
    }
    if project_scope::is_project_tool_blocked(id) || has_dispatcher {
        return Err(occupied(toolkit));
    }
    Ok(())
}

/// Check an MCP declaration before building its metadata. Publication checks
/// the entire batch again while holding the registry lock.
pub fn validate_mcp_tool_id(key: ToolKey<'_>) -> Result<(), McpToolConflict> {
    let id = format!("{}.{}", key.toolkit(), key.local());
    let _catalog = project_scope::catalog_read_guard();
    let tools = runtime_tools_lock().lock().expect("toolbox poisoned");
    let dispatchers = dispatchers_lock()
        .lock()
        .expect("runtime dispatcher registry poisoned");
    check_id(&tools, &id, key.toolkit(), dispatchers.contains_key(&id))
}

/// Publish one upstream's tools together, without replacing an existing Tool.
pub fn register_mcp_tools<F>(
    server: &str,
    tools: Vec<(ToolMeta, F)>,
) -> Result<McpToolRegistration, McpToolConflict>
where
    F: for<'a> Fn(DispatchArgs<'a>) -> Result<String, String> + Send + Sync + 'static,
{
    let registered = Arc::new(AtomicBool::new(true));
    let mut prepared = Vec::with_capacity(tools.len());
    let mut unique = HashSet::with_capacity(tools.len());
    for (meta, f) in tools {
        meta.assert_valid();
        let id = meta.id.clone();
        if !unique.insert(id.clone()) {
            return Err(McpToolConflict::Occupied {
                id,
                toolkit: meta.toolkit,
            });
        }
        let meta = Arc::new(meta);
        let dispatch_meta = Arc::clone(&meta);
        let mcp = McpTool {
            dispatcher: Arc::new(move |args| {
                single_text_result_for(&dispatch_meta.id, Some(&dispatch_meta), f(args))
            }),
            provenance: ToolProvenance::McpImport {
                server: server.to_owned(),
            },
            registered: Arc::clone(&registered),
        };
        prepared.push((
            id,
            RuntimeToolEntry {
                meta,
                generation: super::NEXT_RUNTIME_TOOL_GENERATION.fetch_add(1, Ordering::Relaxed),
                translations: None,
                mcp: Some(mcp),
            },
        ));
    }

    let ids = prepared.iter().map(|(id, _)| id.clone()).collect();
    let _catalog = project_scope::catalog_read_guard();
    let mut tools = runtime_tools_lock().lock().expect("toolbox poisoned");
    let dispatchers = dispatchers_lock()
        .lock()
        .expect("runtime dispatcher registry poisoned");
    for (id, entry) in &prepared {
        check_id(
            &tools,
            id,
            &entry.meta.toolkit,
            dispatchers.contains_key(id),
        )?;
    }
    for (id, _) in &prepared {
        crate::execution_requirements::set_tool_execution_requirements(id, None);
    }
    tools.extend(prepared);
    Ok(McpToolRegistration { ids, registered })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use std::sync::Barrier;
    use upeg_core::{Invoker, OutputFieldSpec, OutputKind, OutputSpec, ToolResult};

    fn meta(id: &str, output: &str) -> ToolMeta {
        let identity = upeg_core::ToolId::parse_canonical_in_toolkit(id, "mcp_batch").unwrap();
        ToolMeta {
            id: id.to_owned(),
            toolkit: "mcp_batch".into(),
            local_id: identity.local().into(),
            tags: Vec::new(),
            display_label: output.into(),
            description: String::new(),
            input_spec: upeg_core::InputSpec::empty(),
            output_spec: OutputSpec::new(vec![OutputFieldSpec {
                name: output.into(),
                label: None,
                description: None,
                kind: OutputKind::String,
                constraints: upeg_core::FieldConstraints::default(),
            }])
            .unwrap(),
            primary_output_id: Some(output.into()),
            effect: upeg_core::ToolEffect::Unknown,
            presentation: None,
            source: upeg_core::Source::UserInput,
            pin: upeg_core::PinKind::Inline,
            pegboard_units: upeg_core::PegboardUnits::U1,
            invoker: Invoker::External,
            surfaces: upeg_core::ALL_SURFACES.to_vec(),
            boards: Vec::new(),
        }
    }

    fn text(args: DispatchArgs<'_>) -> Result<String, String> {
        args.get("input")
            .and_then(serde_json::Value::as_str)
            .map(str::to_owned)
            .ok_or_else(|| "input was not supplied".to_owned())
    }

    #[test]
    fn a_collision_after_preflight_leaves_the_entire_batch_unpublished() {
        let existing = meta("mcp_batch.preflight_conflict", "existing");
        validate_mcp_tool_id(existing.key()).unwrap();
        let _existing =
            crate::toolbox_add_single_text_tool_with_dispatcher_managed(existing.clone(), text);
        let unique = meta("mcp_batch.preflight_unique", "unique");
        let result = register_mcp_tools(
            "mcp_batch",
            vec![(unique.clone(), text), (existing.clone(), text)],
        );
        assert!(matches!(result, Err(McpToolConflict::Occupied { id, .. }) if id == existing.id));
        assert!(crate::toolbox_tool(&unique.id).is_none());
        assert!(!crate::has_runtime_dispatcher(&unique.id));
        assert_eq!(
            crate::toolbox_tool(&existing.id).unwrap().display_label,
            "existing"
        );
        assert_eq!(crate::tool_provenance(&existing.id), ToolProvenance::Local);
    }

    #[test]
    fn surface_dispatch_checks_a_new_import_before_running_it() {
        let _serial = project_scope::test_guard();
        let id = "mcp_batch.late_visibility";
        let args = json!({});
        let mut tool = meta(id, "result");
        tool.surfaces = upeg_core::ALL_SURFACES_EXCEPT_MCP.to_vec();
        let calls = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let worker_calls = Arc::clone(&calls);

        assert!(matches!(
            crate::dispatch_registered_tool(id, &args, Some(upeg_core::Surface::Mcp)),
            crate::RegistryDispatch::NotFound,
        ));
        let _registration = register_mcp_tools(
            "mcp_batch",
            vec![(tool, move |_: DispatchArgs<'_>| {
                worker_calls.fetch_add(1, Ordering::Relaxed);
                Ok("called".into())
            })],
        )
        .unwrap();

        assert!(matches!(
            crate::dispatch_registered_tool(id, &args, Some(upeg_core::Surface::Mcp)),
            crate::RegistryDispatch::Hidden,
        ));
        assert_eq!(calls.load(Ordering::Relaxed), 0);
        assert!(matches!(
            crate::dispatch_registered_tool(id, &args, Some(upeg_core::Surface::Http)),
            crate::RegistryDispatch::Ran(ToolResult::Success(_)),
        ));
        assert_eq!(calls.load(Ordering::Relaxed), 1);
    }

    #[test]
    fn in_flight_dispatch_retains_the_published_schema_after_unload_and_replacement() {
        let _serial = project_scope::test_guard();
        let id = "mcp_batch.in_flight";
        let started = Arc::new(Barrier::new(2));
        let finish = Arc::new(Barrier::new(2));
        let worker_started = Arc::clone(&started);
        let worker_finish = Arc::clone(&finish);
        let imported = register_mcp_tools(
            "mcp_batch",
            vec![(meta(id, "original"), move |_: DispatchArgs<'_>| {
                worker_started.wait();
                worker_finish.wait();
                Ok("running".into())
            })],
        )
        .unwrap();
        assert_eq!(
            crate::tool_provenance(id),
            ToolProvenance::McpImport {
                server: "mcp_batch".into()
            }
        );

        let job = std::thread::spawn(move || crate::try_runtime_dispatch(id, &json!({})).unwrap());
        started.wait();
        drop(imported);
        let _replacement = crate::toolbox_add_single_text_tool_with_dispatcher_managed(
            meta(id, "replacement"),
            text,
        );
        finish.wait();
        let ToolResult::Success(success) = job.join().unwrap() else {
            panic!("original dispatch failed");
        };
        assert_eq!(success.primary_output_id.as_deref(), Some("original"));
        assert_eq!(
            crate::toolbox_tool(id).unwrap().display_label,
            "replacement"
        );
    }
}
