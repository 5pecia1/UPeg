use std::collections::BTreeMap;

use upeg_core::prefs::Locale;

/// Optional display text supplied by a tool's author for supported UI locales.
#[derive(Clone, Debug, Default, PartialEq, Eq, serde::Deserialize)]
#[serde(deny_unknown_fields)]
#[cfg_attr(
    feature = "manifest-schema",
    derive(schemars::JsonSchema),
    schemars(extend("x-doc-reference" = true, "x-doc-order" = 22))
)]
pub struct ToolTranslations {
    /// English display text.
    pub en: Option<ToolTranslation>,
    /// Korean display text.
    pub ko: Option<ToolTranslation>,
}

impl ToolTranslations {
    /// Return the authored text for the requested locale, if declared.
    pub fn for_locale(&self, locale: Locale) -> Option<&ToolTranslation> {
        match locale {
            Locale::En => self.en.as_ref(),
            Locale::Ko => self.ko.as_ref(),
        }
    }
}

/// Display text for one locale. Missing and empty strings use the base manifest text.
#[derive(Clone, Debug, Default, PartialEq, Eq, serde::Deserialize)]
#[serde(deny_unknown_fields)]
#[cfg_attr(
    feature = "manifest-schema",
    derive(schemars::JsonSchema),
    schemars(extend("x-doc-reference" = true, "x-doc-order" = 23))
)]
pub struct ToolTranslation {
    /// Localized tool label.
    #[serde(default, deserialize_with = "deserialize_nonempty_text")]
    pub display_label: Option<String>,
    /// Localized tool description.
    #[serde(default, deserialize_with = "deserialize_nonempty_text")]
    pub description: Option<String>,
    /// Input display text keyed by exact declared `inputs[].name`.
    #[serde(default)]
    pub inputs: BTreeMap<String, ToolFieldTranslation>,
    /// Output display text keyed by exact declared `outputs[].name`.
    #[serde(default)]
    pub outputs: BTreeMap<String, ToolFieldTranslation>,
}

/// Display text for one input or output field.
#[derive(Clone, Debug, Default, PartialEq, Eq, serde::Deserialize)]
#[serde(deny_unknown_fields)]
#[cfg_attr(
    feature = "manifest-schema",
    derive(schemars::JsonSchema),
    schemars(extend("x-doc-reference" = true, "x-doc-order" = 24))
)]
pub struct ToolFieldTranslation {
    /// Localized field label.
    #[serde(default, deserialize_with = "deserialize_nonempty_text")]
    pub label: Option<String>,
    /// Localized field description.
    #[serde(default, deserialize_with = "deserialize_nonempty_text")]
    pub description: Option<String>,
}

fn deserialize_nonempty_text<'de, D>(deserializer: D) -> Result<Option<String>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    let text: Option<String> = serde::Deserialize::deserialize(deserializer)?;
    Ok(text.filter(|value| !value.is_empty()))
}
