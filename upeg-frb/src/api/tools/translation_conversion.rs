use super::{
    InputFieldDto, InvokerDto, OutputFieldDto, OutputFieldType, PegboardUnitsDto, PinKindDto,
    SourceDto, ToolDto, ToolEffectDto, ToolFieldTranslationDto, ToolMeta, ToolMetaRuntimeExt,
    ToolPresentationDto, ToolTranslationDto, ToolTranslationsDto,
};

impl From<&upeg_runtime::ToolTranslation> for ToolTranslationDto {
    fn from(value: &upeg_runtime::ToolTranslation) -> Self {
        let fields =
            |items: &std::collections::BTreeMap<String, upeg_runtime::ToolFieldTranslation>| {
                items
                    .iter()
                    .map(|(key, field)| {
                        (
                            key.clone(),
                            ToolFieldTranslationDto {
                                label: field.label.clone(),
                                description: field.description.clone(),
                            },
                        )
                    })
                    .collect()
            };
        Self {
            display_label: value.display_label.clone(),
            description: value.description.clone(),
            inputs: fields(&value.inputs),
            outputs: fields(&value.outputs),
        }
    }
}

impl From<std::sync::Arc<ToolMeta>> for ToolDto {
    fn from(meta: std::sync::Arc<ToolMeta>) -> Self {
        Self::from(meta.as_ref())
    }
}

impl From<&ToolMeta> for ToolDto {
    fn from(meta: &ToolMeta) -> Self {
        let policy = upeg_runtime::tool_approval_policy(&meta.id);
        let input_fields = meta
            .input_spec
            .fields
            .iter()
            .map(InputFieldDto::from)
            .collect();
        let output_fields: Vec<OutputFieldDto> = meta
            .output_spec
            .fields
            .iter()
            .map(|field| {
                let key = field.name.clone();
                let label = field.label.clone().unwrap_or_else(|| field.name.clone());
                OutputFieldDto {
                    key,
                    label,
                    description: field.description.clone(),
                    field_type: OutputFieldType::from(&field.kind),
                }
            })
            .collect();
        Self {
            translations: upeg_runtime::toolbox_tool_translations(meta).map(|value| {
                ToolTranslationsDto {
                    en: value.en.as_ref().map(ToolTranslationDto::from),
                    ko: value.ko.as_ref().map(ToolTranslationDto::from),
                }
            }),
            id: meta.id.clone(),
            toolkit: meta.toolkit.clone(),
            label: meta.display_label.clone(),
            description: meta.description.clone(),
            tags: meta.tag_labels(),
            input_fields,
            output_fields,
            pin_kind: PinKindDto::from(meta.pin),
            invoker: InvokerDto::from(meta.invoker),
            pegboard_units: PegboardUnitsDto::from(meta.pegboard_units),
            source: SourceDto::from(&meta.source),
            credential_name: upeg_runtime::tool_credential_names(&meta.id)
                .into_iter()
                .next(),
            requires_approval: policy.requires_approval(),
            approval_surfaces: policy
                .surfaces()
                .iter()
                .map(|surface| surface.label().to_string())
                .collect(),
            effect: ToolEffectDto::from(meta.effect),
            presentation: meta.presentation.as_ref().map(ToolPresentationDto::from),
        }
    }
}
