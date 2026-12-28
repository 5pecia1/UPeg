use std::sync::Arc;

use upeg_core::ToolMeta;
use upeg_core::prefs::Locale;
use upeg_runtime::{ToolTranslation, ToolTranslations, toolbox_tool_translations};

pub(super) struct ToolText {
    translations: Option<Arc<ToolTranslations>>,
    locale: Locale,
}

impl ToolText {
    pub(super) fn new(tool: Option<&ToolMeta>, locale: Locale) -> Self {
        Self {
            translations: tool.and_then(toolbox_tool_translations),
            locale,
        }
    }

    pub(super) fn translation(&self) -> Option<&ToolTranslation> {
        self.translations.as_ref()?.for_locale(self.locale)
    }

    pub(super) fn display_label<'a>(&'a self, tool: &'a ToolMeta) -> &'a str {
        self.translation()
            .and_then(|text| text.display_label.as_deref())
            .unwrap_or(&tool.display_label)
    }

    pub(super) fn description<'a>(&'a self, tool: &'a ToolMeta) -> &'a str {
        self.translation()
            .and_then(|text| text.description.as_deref())
            .unwrap_or(&tool.description)
    }
}
