//! The Toolbox — one call hierarchy, four Tool sources, one dispatch
//! boundary.
//!
//! # Hierarchy
//!
//! ```text
//! Toolkit (grouping/distribution unit — never callable)
//! └── Tool (call unit; full id `{toolkit}.{tool}`)
//! ```
//!
//! Ids are canonical — manifests reject surrounding whitespace rather
//! than normalize it. Personal tools live under a personal-namespace
//! Toolkit (`my.<name>`).
//!
//! # Sources
//!
//! | Source | Method | Unit |
//! |---|---|---|
//! | Static | Rust `#[upeg::toolkit]` / `#[upeg::tool]` | built-in Toolkit compiled into core |
//! | Declarative | TOML (`~/.upeg/toolkits/*.toml`, project `upeg.toml`) | one file = one Toolkit |
//! | Wasm | `~/.upeg/wasm/*.wasm` | one binary = one Toolkit |
//! | MCP Import | upstream servers declared in `~/.upeg/mcp-imports/*.toml` | one file = one namespace |
//!
//! # Invoker — the call mechanism (closed enum)
//!
//! `Function` (direct Rust call, static source only) · `External`
//! (subprocess — hosts that can spawn only) · `Http` (credential
//! reference + declared URL) · `Static` (dispatch is a no-op;
//! `PinKind::Embed` only) · `Embed` (WebView selector adapter;
//! `PinKind::ControlledEmbed` only, bindings required) · `Chain`
//! (declarative composition — itself a single Tool) · `Llm` (provider
//! is adapter config, not domain) · `Wasm` (extism host,
//! feature-gated). `Invoker::Embed` and `PinKind::Embed` are *not* a
//! pair — each pairs with the other side's counterpart.
//!
//! # Tags
//!
//! Toolkit tags are inherited by every child Tool; Tool tags are
//! additive. Effective tags = `toolkit.tags ∪ tool.tags ∪ toolkit id ∪
//! capability tags`. `category` is retired — never reintroduce it.
//!
//! # Dispatch boundary
//!
//! Every surface calls Tools through this one toolbox + dispatcher
//! boundary — no per-surface ad-hoc code. `ToolMeta` is pure metadata
//! (id, toolkit, tags, description, schema, pin kind, pegboard units,
//! invoker, surfaces, boards); `ToolkitMeta` is grouping metadata. A
//! runtime dispatcher is registered by id and receives JSON args; a
//! surface gates on `Surface` before running; the result is the
//! canonical `ToolResult` — CLI stdout picks a representation
//! (primary/`--json`/`--field`/`--pretty`), transports and UI surfaces
//! consume the same output rows.
//!
//! Dispatch order: built-in dispatchers are guaranteed → the toolbox
//! must hold the metadata → a runtime dispatcher runs → metadata with
//! no dispatcher is a clear not-implemented Tool error. Before metadata
//! becomes visible, every accepted invoker registers either an
//! executable dispatcher or a capability-explicit error. The single CLI
//! path is the dynamic route `upeg {toolkit} {tool} <pos…>` — hardcoded
//! per-Toolkit subcommands are never reintroduced, and adding a Toolkit
//! must not require a CLI change.
//!
//! # Boards
//!
//! A Tool's `boards = [...]` only chooses which tab it sits on — it does
//! not create a board. Boards come from `upeg_core::BUILTIN_BOARDS` or
//! the project manifest's top-level `[[boards]]` (declaration and
//! persistence rules: `upeg_sources::project` module docs).

#![allow(
    clippy::expect_used,
    clippy::panic,
    reason = "toolbox lock poisoning is fatal (another thread already panicked); collision panics are honest assertions about programmer-facing invariants the tool macro should have already enforced"
)]

use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use upeg_core::{
    BoardExecutionContext, RuntimeToolkitMeta, StaticToolMeta, Surface, ToolKey, ToolMeta,
    ToolResult, ToolkitMeta,
};

use crate::manifest::{CollisionError, validate_tool_identity};

use crate::ToolTranslations;

mod mcp;

pub use mcp::{McpToolConflict, McpToolRegistration, register_mcp_tools, validate_mcp_tool_id};

#[derive(Clone)]
pub(crate) struct RuntimeToolEntry {
    pub(crate) meta: Arc<ToolMeta>,
    generation: u64,
    pub(crate) translations: Option<Arc<ToolTranslations>>,
    mcp: Option<mcp::McpTool>,
}

impl RuntimeToolEntry {
    pub(crate) fn is_registered(&self) -> bool {
        self.mcp.as_ref().is_none_or(mcp::McpTool::is_registered)
    }

    pub(crate) const fn is_mcp(&self) -> bool {
        self.mcp.is_some()
    }

    pub(crate) fn mcp_provenance(&self) -> Option<crate::ToolProvenance> {
        self.mcp.as_ref().map(|mcp| mcp.provenance.clone())
    }
}

type ToolEntries = indexmap::IndexMap<String, RuntimeToolEntry>;
type BuiltinTools = indexmap::IndexMap<String, Arc<ToolMeta>>;
type Toolkits = indexmap::IndexMap<String, Arc<RuntimeToolkitMeta>>;

static TOOLBOX_TOOLS: std::sync::OnceLock<std::sync::Mutex<ToolEntries>> =
    std::sync::OnceLock::new();
static INVENTORY_TOOLS: std::sync::OnceLock<BuiltinTools> = std::sync::OnceLock::new();
static CATALOG_BUILTIN_TOOLS: std::sync::OnceLock<std::sync::Mutex<BuiltinTools>> =
    std::sync::OnceLock::new();
static TOOLBOX_TOOLKITS: std::sync::OnceLock<std::sync::Mutex<Toolkits>> =
    std::sync::OnceLock::new();
static INVENTORY_TOOLKITS: std::sync::OnceLock<Toolkits> = std::sync::OnceLock::new();
static BOARD_CONTEXTS: std::sync::OnceLock<
    std::sync::Mutex<std::collections::HashMap<String, BoardExecutionContext>>,
> = std::sync::OnceLock::new();

static NEXT_RUNTIME_TOOL_GENERATION: AtomicU64 = AtomicU64::new(1);

fn runtime_tools_lock() -> &'static std::sync::Mutex<ToolEntries> {
    TOOLBOX_TOOLS.get_or_init(|| std::sync::Mutex::new(ToolEntries::new()))
}

fn catalog_builtin_tools_lock() -> &'static std::sync::Mutex<BuiltinTools> {
    CATALOG_BUILTIN_TOOLS.get_or_init(|| std::sync::Mutex::new(BuiltinTools::new()))
}

/// Register trusted generated built-in metadata without treating it as a
/// user runtime source. Plugin collision and project shadow checks use this
/// same built-in tier as link-time inventory entries.
pub fn toolbox_add_builtin_catalog_tool(meta: ToolMeta) {
    meta.assert_valid();
    if inventory_tools().contains_key(&meta.id) {
        return;
    }
    catalog_builtin_tools_lock()
        .lock()
        .expect("catalog builtin toolbox poisoned")
        .entry(meta.id.clone())
        .or_insert_with(|| Arc::new(meta));
}

fn inventory_tools() -> &'static BuiltinTools {
    INVENTORY_TOOLS.get_or_init(|| {
        upeg_core::inventory::iter::<StaticToolMeta>()
            .map(|meta| {
                let owned =
                    ToolMeta::from_static(meta).expect("inventory StaticToolMeta must materialize");
                owned.assert_valid();
                (owned.id.clone(), Arc::new(owned))
            })
            .collect()
    })
}

fn runtime_toolkits_lock() -> &'static std::sync::Mutex<Toolkits> {
    TOOLBOX_TOOLKITS.get_or_init(|| std::sync::Mutex::new(Toolkits::new()))
}

fn inventory_toolkits() -> &'static Toolkits {
    INVENTORY_TOOLKITS.get_or_init(|| {
        upeg_core::inventory::iter::<ToolkitMeta>()
            .map(|meta| {
                let owned = RuntimeToolkitMeta::from(meta);
                owned.assert_valid();
                (owned.id.clone(), Arc::new(owned))
            })
            .collect()
    })
}

fn board_contexts_lock()
-> &'static std::sync::Mutex<std::collections::HashMap<String, BoardExecutionContext>> {
    BOARD_CONTEXTS.get_or_init(|| std::sync::Mutex::new(std::collections::HashMap::new()))
}

fn push_tag(tags: &mut Vec<String>, tag: &str) {
    let tag = tag.trim();
    if tag.is_empty() || tags.iter().any(|existing| existing == tag) {
        return;
    }
    tags.push(tag.to_string());
}

pub trait ToolMetaRuntimeExt {
    fn tag_labels(&self) -> Vec<String>;
    fn has_tag(&self, tag: &str) -> bool;
    fn to_json_object(&self, id_key: &str) -> serde_json::Value;
    /// Does dispatching this Tool stop at a human-approval barrier?
    ///
    /// A UI asks this *before* dispatch so it can put the confirmation
    /// in front of the run instead of letting the run fail with
    /// `approval_required` and no affordance to answer it. Backed by
    /// [`crate::tool_approval_policy`]; false for every Tool without a
    /// gated Chain step.
    fn requires_approval(&self) -> bool;
    /// The effective set of surfaces whose approval this Tool honors —
    /// empty when it has no barrier. A UI compares its own surface
    /// against this to know whether its confirmation would count.
    fn approval_surfaces(&self) -> Vec<Surface>;
}

pub fn tool_json_entries_for_surface(surface: Surface, id_key: &str) -> Vec<serde_json::Value> {
    let _catalog = crate::project_scope::catalog_read_guard();
    let mut tools: Vec<_> = toolbox_tools()
        .filter(|tool| tool.is_on_surface(surface))
        .collect();
    tools.sort_unstable_by(|left, right| left.id.cmp(&right.id));
    tools
        .iter()
        .map(|tool| tool.to_json_object(id_key))
        .collect()
}

pub fn tools_list_json_for_surface(surface: Surface, id_key: &str) -> serde_json::Value {
    serde_json::json!({ "tools": tool_json_entries_for_surface(surface, id_key) })
}

impl ToolMetaRuntimeExt for ToolMeta {
    fn requires_approval(&self) -> bool {
        crate::tool_approval_policy(&self.id).requires_approval()
    }

    fn approval_surfaces(&self) -> Vec<Surface> {
        crate::tool_approval_policy(&self.id).surfaces().to_vec()
    }

    fn tag_labels(&self) -> Vec<String> {
        let mut tags = Vec::new();
        let toolkit = match crate::tool_provenance(&self.id) {
            crate::ToolProvenance::ProjectManifest { .. } => {
                crate::project_scope::project_toolkit_meta(self.toolkit_id())
            }
            _ => toolbox_toolkit(self.toolkit_id()),
        };
        if let Some(toolkit) = toolkit {
            for tag in &toolkit.tags {
                push_tag(&mut tags, tag);
            }
        }
        push_tag(&mut tags, self.toolkit_id());
        for tag in &self.tags {
            push_tag(&mut tags, tag);
        }
        for tag in default_invoker_tags(self) {
            push_tag(&mut tags, tag);
        }
        for tag in default_pin_tags(self) {
            push_tag(&mut tags, tag);
        }
        tags
    }

    fn has_tag(&self, tag: &str) -> bool {
        let tag = tag.trim();
        !tag.is_empty() && self.tag_labels().iter().any(|t| t == tag)
    }

    fn to_json_object(&self, id_key: &str) -> serde_json::Value {
        let mut obj = serde_json::Map::new();
        obj.insert(id_key.into(), self.id.as_str().into());
        obj.insert("toolkit".into(), self.toolkit_id().into());
        obj.insert("tool".into(), self.tool_id().into());
        obj.insert(
            "tags".into(),
            serde_json::Value::Array(self.tag_labels().into_iter().map(Into::into).collect()),
        );
        obj.insert("displayLabel".into(), self.display_label.as_str().into());
        obj.insert("description".into(), self.description.as_str().into());
        obj.insert("inputSchema".into(), self.input_spec.to_json_schema_value());
        obj.insert(
            "outputSchema".into(),
            self.output_spec.to_json_schema_value(),
        );
        obj.insert("pin".into(), self.pin.label().into());
        obj.insert("pegboardUnits".into(), self.pegboard_units.label().into());
        let (cols, rows) = self.pegboard_units.grid_span();
        obj.insert(
            "pegboardSpan".into(),
            serde_json::json!({ "cols": cols, "rows": rows }),
        );
        obj.insert("invoker".into(), self.invoker.label().into());
        obj.insert(
            "surfaces".into(),
            serde_json::Value::Array(self.surface_labels().into_iter().map(Into::into).collect()),
        );
        obj.insert(
            "boards".into(),
            serde_json::Value::Array(
                self.boards
                    .iter()
                    .map(|board| board.as_str().into())
                    .collect(),
            ),
        );
        obj.insert(
            "source".into(),
            crate::tool_provenance(&self.id).label().into(),
        );
        obj.insert(
            "embedUrl".into(),
            match crate::embed_url_for(&self.id) {
                Some(u) => u.into(),
                None => serde_json::Value::Null,
            },
        );
        obj.insert(
            "selectorBindings".into(),
            serde_json::Value::Array(crate::selector_bindings_json_for(&self.id)),
        );
        obj.insert(
            "triggers".into(),
            serde_json::Value::Array(crate::trigger_bindings_json_for(&self.id)),
        );
        serde_json::Value::Object(obj)
    }
}

const fn default_invoker_tags(meta: &ToolMeta) -> &'static [&'static str] {
    match meta.invoker {
        upeg_core::Invoker::Function => &["pure"],
        upeg_core::Invoker::External => &["local", "external"],
        upeg_core::Invoker::Http => &["network"],
        // Static = no invocation, just a presentation. No network/local
        // tag because the tool itself doesn't reach out — the user
        // interacts with the rendered surface directly.
        upeg_core::Invoker::Static => &["static"],
        upeg_core::Invoker::Embed => &["network", "embed"],
        upeg_core::Invoker::Chain => &["chain"],
        upeg_core::Invoker::Llm => &["network", "llm"],
        upeg_core::Invoker::Wasm => &["wasm"],
    }
}

const fn default_pin_tags(meta: &ToolMeta) -> &'static [&'static str] {
    match meta.pin {
        upeg_core::PinKind::Chain => &["chain"],
        upeg_core::PinKind::Llm => &["llm"],
        upeg_core::PinKind::Embed => &["embed"],
        upeg_core::PinKind::ControlledEmbed => &["embed", "controlled"],
        _ => &[],
    }
}

pub fn toolbox_add_toolkit(meta: impl Into<RuntimeToolkitMeta>) {
    let meta = meta.into();
    meta.assert_valid();
    runtime_toolkits_lock()
        .lock()
        .expect("toolbox poisoned")
        .insert(meta.id.clone(), Arc::new(meta));
}

pub fn toolbox_toolkits() -> impl Iterator<Item = Arc<RuntimeToolkitMeta>> {
    let catalog = crate::project_scope::catalog_read_guard();
    let mut toolkits = runtime_toolkits_lock()
        .lock()
        .map(|guard| guard.clone())
        .unwrap_or_default();
    for (id, meta) in inventory_toolkits() {
        if !toolkits.contains_key(id) {
            toolkits.insert(id.clone(), Arc::clone(meta));
        }
    }
    for toolkit in crate::project_scope::project_toolkit_metas() {
        toolkits.entry(toolkit.id.clone()).or_insert(toolkit);
    }
    toolkits.into_values().inspect(move |_| {
        let _keep_catalog = &catalog;
    })
}

pub fn toolbox_toolkit(id: &str) -> Option<Arc<RuntimeToolkitMeta>> {
    let _catalog = crate::project_scope::catalog_read_guard();
    runtime_toolkits_lock()
        .lock()
        .ok()?
        .get(id)
        .cloned()
        .or_else(|| inventory_toolkits().get(id).cloned())
        .or_else(|| crate::project_scope::project_toolkit_meta(id))
}

pub fn register_board_context(context: BoardExecutionContext) {
    board_contexts_lock()
        .lock()
        .expect("board context store poisoned")
        .insert(context.board.clone(), context);
}

pub fn board_context(board: &str) -> BoardExecutionContext {
    board_contexts_lock()
        .lock()
        .expect("board context store poisoned")
        .get(board)
        .cloned()
        .unwrap_or_else(|| BoardExecutionContext::new(board))
}

pub fn toolbox_add_tool(meta: ToolMeta) {
    toolbox_add_tool_with_translations(meta, None);
}

/// Register runtime metadata and its optional localized display text together.
pub fn toolbox_add_tool_with_translations(
    meta: ToolMeta,
    translations: Option<Arc<ToolTranslations>>,
) {
    let _ = insert_runtime_tool(meta, translations);
}

pub(crate) fn take_runtime_tool(id: &str) -> Option<RuntimeToolEntry> {
    runtime_tools_lock().lock().ok()?.shift_remove(id)
}

pub(crate) fn restore_runtime_tool(id: String, entry: RuntimeToolEntry) {
    runtime_tools_lock()
        .lock()
        .expect("toolbox poisoned")
        .insert(id, entry);
}

#[derive(Debug)]
pub struct ToolboxRegistration {
    id: String,
    generation: u64,
}

impl ToolboxRegistration {
    pub fn id(&self) -> &str {
        &self.id
    }
}

impl Drop for ToolboxRegistration {
    fn drop(&mut self) {
        let Ok(mut guard) = runtime_tools_lock().lock() else {
            return;
        };
        if guard
            .get(&self.id)
            .is_some_and(|entry| entry.generation == self.generation)
        {
            guard.shift_remove(&self.id);
            crate::execution_requirements::set_tool_execution_requirements(&self.id, None);
        }
    }
}

pub fn toolbox_add_tool_managed(meta: ToolMeta) -> ToolboxRegistration {
    let id = meta.id.clone();
    let generation = insert_runtime_tool(meta, None);
    ToolboxRegistration { id, generation }
}

fn insert_runtime_tool(meta: ToolMeta, translations: Option<Arc<ToolTranslations>>) -> u64 {
    meta.assert_valid();
    let key = meta.key();
    if let Err(error) = validate_tool_identity(&key, &[]) {
        panic_collision(error);
    }

    let mut guard = runtime_tools_lock().lock().expect("toolbox poisoned");
    // Distinct toolkit/local splits can spell the same full ID.
    if let Err(error) = validate_runtime_key(&key, &guard) {
        drop(guard);
        panic_collision(error);
    }
    let id = meta.id.clone();
    let generation = NEXT_RUNTIME_TOOL_GENERATION.fetch_add(1, Ordering::Relaxed);
    let entry = RuntimeToolEntry {
        meta: Arc::new(meta),
        generation,
        translations,
        mcp: None,
    };
    let replaced = guard.insert(id.clone(), entry);
    crate::execution_requirements::set_tool_execution_requirements(&id, None);
    drop(guard);
    drop(replaced);
    generation
}

/// Validate whether a runtime Tool key can be registered without colliding
/// with existing Tools. Runtime registrations for the same key replace it.
pub fn validate_toolbox_addition(key: &ToolKey<'_>) -> Result<(), CollisionError> {
    validate_tool_identity(key, &[])?;
    let guard = runtime_tools_lock().lock().expect("toolbox poisoned");
    validate_runtime_key(key, &guard)
}

fn validate_runtime_key(key: &ToolKey<'_>, entries: &ToolEntries) -> Result<(), CollisionError> {
    let id = format!("{}.{}", key.toolkit(), key.local());
    if entries
        .get(&id)
        .is_some_and(|entry| entry.meta.key() != *key)
    {
        return Err(CollisionError::DuplicateTool {
            id,
            toolkit: key.toolkit().to_owned(),
            local_id: key.local().to_owned(),
        });
    }
    Ok(())
}

#[track_caller]
fn panic_collision(error: CollisionError) -> ! {
    match error {
        CollisionError::ShadowsBuiltIn { id, toolkit, .. } => panic!(
            "ToolMeta id `{id}` shadows a built-in tool and cannot be registered at runtime under Toolkit `{toolkit}`"
        ),
        CollisionError::DuplicateTool { id, toolkit, .. } => panic!(
            "ToolMeta id `{id}` is already registered and cannot also be registered under Toolkit `{toolkit}`"
        ),
    }
}

pub fn toolbox_add_tool_with_dispatcher<F>(meta: ToolMeta, f: F) -> String
where
    F: for<'a> Fn(crate::DispatchArgs<'a>) -> ToolResult + Send + Sync + 'static,
{
    let id = meta.id.clone();
    toolbox_add_tool(meta);
    crate::register_runtime_dispatcher(&id, f);
    id
}

pub fn toolbox_add_single_text_tool_with_dispatcher<F>(meta: ToolMeta, f: F) -> String
where
    F: for<'a> Fn(crate::DispatchArgs<'a>) -> Result<String, String> + Send + Sync + 'static,
{
    let id = meta.id.clone();
    toolbox_add_tool(meta);
    crate::register_single_text_runtime_dispatcher(&id, f);
    id
}

#[derive(Debug, Default)]
pub struct ToolboxRegistrationGroup {
    tools: Vec<ToolboxRegistration>,
    dispatchers: Vec<crate::RuntimeDispatcherRegistration>,
}

impl ToolboxRegistrationGroup {
    pub fn push_tool(&mut self, guard: ToolboxRegistration) {
        self.tools.push(guard);
    }

    pub fn push_dispatcher(&mut self, guard: crate::RuntimeDispatcherRegistration) {
        self.dispatchers.push(guard);
    }

    pub fn ids(&self) -> impl Iterator<Item = &str> {
        self.tools.iter().map(ToolboxRegistration::id)
    }
}

pub fn toolbox_add_tool_with_dispatcher_managed<F>(meta: ToolMeta, f: F) -> ToolboxRegistrationGroup
where
    F: for<'a> Fn(crate::DispatchArgs<'a>) -> ToolResult + Send + Sync + 'static,
{
    let id = meta.id.clone();
    let mut group = ToolboxRegistrationGroup::default();
    group.push_tool(toolbox_add_tool_managed(meta));
    group.push_dispatcher(crate::register_runtime_dispatcher_managed(&id, f));
    group
}

pub fn toolbox_add_single_text_tool_with_dispatcher_managed<F>(
    meta: ToolMeta,
    f: F,
) -> ToolboxRegistrationGroup
where
    F: for<'a> Fn(crate::DispatchArgs<'a>) -> Result<String, String> + Send + Sync + 'static,
{
    let id = meta.id.clone();
    let mut group = ToolboxRegistrationGroup::default();
    group.push_tool(toolbox_add_tool_managed(meta));
    group.push_dispatcher(crate::register_single_text_runtime_dispatcher_managed(
        &id, f,
    ));
    group
}

pub fn toolbox_tools() -> impl Iterator<Item = Arc<ToolMeta>> {
    let catalog = crate::project_scope::catalog_read_guard();
    let runtime_snapshot: Vec<_> = runtime_tools_lock()
        .lock()
        .map(|guard| {
            guard
                .values()
                .map(|entry| Arc::clone(&entry.meta))
                .collect()
        })
        .unwrap_or_default();
    let builtin_snapshot: Vec<_> = catalog_builtin_tools_lock()
        .lock()
        .map(|guard| guard.values().cloned().collect())
        .unwrap_or_default();
    inventory_tools()
        .values()
        .cloned()
        .chain(builtin_snapshot)
        .chain(runtime_snapshot)
        .filter(|meta| !crate::project_scope::is_project_tool_blocked(&meta.id))
        .inspect(move |_| {
            let _keep_catalog = &catalog;
        })
}

pub fn toolbox_tool(id: &str) -> Option<Arc<ToolMeta>> {
    let _catalog = crate::project_scope::catalog_read_guard();
    if crate::project_scope::is_project_tool_blocked(id) {
        return None;
    }
    toolbox_registered_tool(id)
}

/// Look up authored display text for a currently visible registered metadata reference.
pub fn toolbox_tool_translations(meta: &ToolMeta) -> Option<Arc<ToolTranslations>> {
    let _catalog = crate::project_scope::catalog_read_guard();
    if crate::project_scope::is_project_tool_blocked(&meta.id) {
        return None;
    }
    runtime_tools_lock()
        .lock()
        .ok()?
        .get(&meta.id)
        .filter(|entry| std::ptr::eq(entry.meta.as_ref(), meta))?
        .translations
        .clone()
}

pub fn toolbox_registered_tool(id: &str) -> Option<Arc<ToolMeta>> {
    inventory_tools()
        .get(id)
        .cloned()
        .or_else(|| catalog_builtin_tools_lock().lock().ok()?.get(id).cloned())
        .or_else(|| {
            runtime_tools_lock()
                .lock()
                .ok()?
                .get(id)
                .map(|entry| Arc::clone(&entry.meta))
        })
}

/// Snapshot the dispatcher and metadata together. No registry lock is held
/// while validating inputs or invoking the tool.
pub(crate) fn dispatch_target(
    id: &str,
) -> Option<(
    Option<Arc<ToolMeta>>,
    Option<crate::dispatch::ToolDispatcher>,
)> {
    let tools = runtime_tools_lock().lock().ok()?;
    let entry = tools.get(id);
    if let Some(entry) = entry
        && let Some(mcp) = &entry.mcp
    {
        return Some((
            Some(Arc::clone(&entry.meta)),
            Some(Arc::clone(&mcp.dispatcher)),
        ));
    }

    let dispatcher = crate::dispatch::runtime_dispatcher(id);
    let meta = inventory_tools()
        .get(id)
        .cloned()
        .or_else(|| catalog_builtin_tools_lock().lock().ok()?.get(id).cloned())
        .or_else(|| entry.map(|entry| Arc::clone(&entry.meta)));
    Some((meta, dispatcher))
}

pub(crate) fn has_mcp_dispatcher(id: &str) -> bool {
    runtime_tools_lock()
        .lock()
        .ok()
        .and_then(|tools| tools.get(id).map(RuntimeToolEntry::is_mcp))
        .unwrap_or(false)
}

pub(crate) fn mcp_tool_provenance(id: &str) -> Option<crate::ToolProvenance> {
    runtime_tools_lock().lock().ok()?.get(id)?.mcp_provenance()
}

pub(crate) fn mcp_tool_count() -> usize {
    runtime_tools_lock().lock().map_or(0, |tools| {
        tools.values().filter(|entry| entry.is_mcp()).count()
    })
}

pub fn toolbox_is_builtin(id: &str) -> bool {
    inventory_tools().contains_key(id)
        || catalog_builtin_tools_lock()
            .lock()
            .is_ok_and(|guard| guard.contains_key(id))
}

pub fn toolbox_tool_in_toolkit(toolkit: &str, local: &str) -> Option<Arc<ToolMeta>> {
    let key = ToolKey::parse_canonical(toolkit, local).ok()?;
    let id = format!("{}.{}", key.toolkit(), key.local());
    toolbox_tool(&id).filter(|tool| tool.key() == key)
}

fn sorted_tools_for_surface(surface: Surface) -> Vec<Arc<ToolMeta>> {
    let mut tools: Vec<_> = toolbox_tools()
        .filter(|t| t.is_on_surface(surface))
        .collect();
    tools.sort_unstable_by(|left, right| left.id.cmp(&right.id));
    tools
}

pub fn toolkits_for_surface(surface: Surface) -> Vec<String> {
    let _catalog = crate::project_scope::catalog_read_guard();
    let mut ids: Vec<_> = sorted_tools_for_surface(surface)
        .into_iter()
        .map(|t| t.toolkit.clone())
        .collect();
    ids.sort_unstable();
    ids.dedup();
    ids
}

pub fn tools_for_toolkit_on_surface(toolkit: &str, surface: Surface) -> Vec<Arc<ToolMeta>> {
    let _catalog = crate::project_scope::catalog_read_guard();
    sorted_tools_for_surface(surface)
        .into_iter()
        .filter(|t| t.toolkit == toolkit)
        .collect()
}

pub fn tags_for_surface(surface: Surface) -> Vec<String> {
    let _catalog = crate::project_scope::catalog_read_guard();
    let mut tags: Vec<_> = sorted_tools_for_surface(surface)
        .into_iter()
        .flat_map(|t| t.tag_labels().into_iter())
        .collect();
    tags.sort();
    tags.dedup();
    tags
}

pub fn tools_with_tag_on_surface(tag: &str, surface: Surface) -> Vec<Arc<ToolMeta>> {
    let _catalog = crate::project_scope::catalog_read_guard();
    sorted_tools_for_surface(surface)
        .into_iter()
        .filter(|t| t.has_tag(tag))
        .collect()
}

pub fn boards_for_surface(surface: Surface) -> Vec<String> {
    let _catalog = crate::project_scope::catalog_read_guard();
    let mut boards: Vec<_> = sorted_tools_for_surface(surface)
        .iter()
        .flat_map(|t| t.boards.iter().cloned())
        .collect();
    boards.sort_unstable();
    boards.dedup();
    boards
}

pub fn tools_on_board_for_surface(board: &str, surface: Surface) -> Vec<Arc<ToolMeta>> {
    let _catalog = crate::project_scope::catalog_read_guard();
    sorted_tools_for_surface(surface)
        .into_iter()
        .filter(|t| t.is_on_board(board))
        .collect()
}

pub fn toolbox_has_id(id: &str) -> bool {
    toolbox_is_builtin(id)
}

pub fn toolbox_has_tool_key(key: ToolKey<'_>) -> bool {
    let id = format!("{}.{}", key.toolkit(), key.local());
    inventory_tools()
        .get(&id)
        .is_some_and(|tool| tool.key() == key)
        || catalog_builtin_tools_lock()
            .lock()
            .is_ok_and(|guard| guard.get(&id).is_some_and(|tool| tool.key() == key))
}
