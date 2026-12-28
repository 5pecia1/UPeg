use std::borrow::Cow;
use std::io::{Cursor, Read, Write};

use upeg_core::{FileContent, FileValue, OutputValue, StaticInputKind, ToolResult};

use super::*;

const TINY_OUTPUT_CAP: usize = 1;
const MAX_MEDIA_OUTPUT_BYTES_F64: f64 = 67_108_864.0;

fn png_bytes() -> Vec<u8> {
    solid_png(2, 2)
}

fn solid_png(width: u32, height: u32) -> Vec<u8> {
    let image = image::RgbaImage::from_pixel(width, height, image::Rgba([20, 40, 60, u8::MAX]));
    let mut bytes = Vec::new();
    image
        .write_to(&mut Cursor::new(&mut bytes), image::ImageFormat::Png)
        .expect("PNG fixture should encode");
    bytes
}

fn image_zip_bytes() -> Vec<u8> {
    let mut bytes = Vec::new();
    {
        let mut archive = zip::ZipWriter::new(Cursor::new(&mut bytes));
        archive
            .start_file("image.png", zip::write::SimpleFileOptions::default())
            .expect("zip entry should start");
        archive
            .write_all(&png_bytes())
            .expect("zip entry should write");
        archive.finish().expect("zip fixture should finalize");
    }
    bytes
}

fn byte_file(name: &str, bytes: Vec<u8>) -> FileValue {
    FileValue {
        name: name.to_string(),
        mime: None,
        content: FileContent::Bytes(bytes),
    }
}

fn output_file(result: &str) -> FileValue {
    serde_json::from_str(result).expect("tool output should be FileValue JSON")
}

fn output_bytes(result: &str) -> Vec<u8> {
    match output_file(result).content {
        FileContent::Bytes(bytes) => bytes,
        FileContent::Directory(_) => panic!("tool output should be a byte file"),
    }
}

fn tiny_pdf() -> Vec<u8> {
    let result = image_to_pdf(
        &byte_file("images.zip", image_zip_bytes()),
        MAX_MEDIA_OUTPUT_BYTES,
    )
    .expect("fixture PDF should build");
    output_bytes(&result)
}

fn dispatched_output_file(result: Option<ToolResult>) -> FileValue {
    let success = match result {
        Some(ToolResult::Success(success)) => success,
        Some(ToolResult::Failure(failure)) => {
            panic!("dispatcher should succeed, got {:?}", failure.error)
        }
        None => panic!("dispatcher should be registered"),
    };
    let output = success
        .outputs
        .iter()
        .find(|output| output.id == "result")
        .expect("result output should exist");
    match &output.value {
        OutputValue::File(file) => file.clone(),
        other => panic!("result should be File output, got {other:?}"),
    }
}

#[test]
fn pdf_tool_meta_exposes_max_output_bytes_contract() {
    for tool_id in ["media.image_to_pdf", "media.pdf_to_images"] {
        let meta = upeg_core::inventory::iter::<upeg_core::StaticToolMeta>()
            .find(|meta| meta.id == tool_id)
            .expect("PDF tool metadata should exist");
        let field = meta
            .input_spec
            .fields
            .iter()
            .find(|field| field.name == "max_output_bytes")
            .expect("max_output_bytes field should exist");

        assert!(!field.required);
        assert_eq!(field.kind, StaticInputKind::Integer);
        let constraints = field
            .constraints
            .number
            .expect("max_output_bytes should have numeric constraints");
        assert_eq!(constraints.min, Some(1.0));
        assert_eq!(constraints.max, Some(MAX_MEDIA_OUTPUT_BYTES_F64));
        assert_eq!(constraints.default, Some(MAX_MEDIA_OUTPUT_BYTES_F64));
    }
}

#[test]
fn image_to_pdf_rejects_invalid_max_output_bytes() {
    let input = byte_file("images.zip", image_zip_bytes());

    for invalid in [0, MAX_MEDIA_OUTPUT_BYTES + 1] {
        let error = image_to_pdf(&input, invalid).expect_err("out-of-range output cap should fail");
        assert!(error.contains("max_output_bytes"), "got {error:?}");
    }
}

#[test]
fn pdf_to_images_rejects_invalid_max_output_bytes() {
    let input = byte_file("document.pdf", tiny_pdf());

    for invalid in [0, MAX_MEDIA_OUTPUT_BYTES + 1] {
        let error =
            pdf_to_images(&input, 72.0, invalid).expect_err("out-of-range output cap should fail");
        assert!(error.contains("max_output_bytes"), "got {error:?}");
    }
}

#[test]
fn image_to_pdf_applies_small_output_cap_to_real_pdf() {
    let input = byte_file("images.zip", image_zip_bytes());

    let error = image_to_pdf(&input, TINY_OUTPUT_CAP).expect_err("one-byte PDF cap should fail");

    assert!(
        error.contains("output PDF") && error.contains("1-byte limit"),
        "got {error:?}"
    );
}

#[test]
fn pdf_to_images_stops_page_encoding_early_on_small_cap() {
    let input = byte_file("document.pdf", tiny_pdf());

    let error = pdf_to_images(&input, 72.0, TINY_OUTPUT_CAP)
        .expect_err("one-byte page output cap should fail");

    assert!(
        error.contains("rendered pages") && error.contains("1-byte limit"),
        "got {error:?}"
    );
}

#[test]
fn pdf_input_keeps_the_original_allocation_until_render() {
    let bytes = tiny_pdf();
    let original = bytes.as_ptr();
    let file = byte_file("document.pdf", bytes);
    let borrowed = pdf_render::pdf_input_bytes(Cow::Borrowed(&file)).unwrap();
    assert!(matches!(borrowed, Cow::Borrowed(_)));
    assert_eq!(borrowed.as_ptr(), original);
    let owned = pdf_render::pdf_input_bytes(Cow::Owned(file))
        .unwrap()
        .into_owned();
    assert_eq!(owned.as_ptr(), original);
}

#[test]
fn pdf_to_images_counts_all_png_bytes_including_the_final_trailer() {
    // A flat fill compresses further inside the ZIP, so the PNG budget
    // is reached first. Keep distinct page sizes to verify ordering.
    let pages = FileValue {
        name: "pages".into(),
        mime: None,
        content: FileContent::Directory(vec![
            byte_file("a.png", solid_png(512, 384)),
            byte_file("b.png", solid_png(320, 240)),
        ]),
    };
    let pdf = image_to_pdf(&pages, MAX_MEDIA_OUTPUT_BYTES).unwrap();
    let input = byte_file("문서.pdf", output_bytes(&pdf));
    let zip = output_bytes(&pdf_to_images(&input, 72.0, MAX_MEDIA_OUTPUT_BYTES).unwrap());
    let mut archive = zip::ZipArchive::new(Cursor::new(&zip)).unwrap();
    assert_eq!(archive.len(), 2);

    let mut total = 0;
    for (i, dimensions) in [(512, 384), (320, 240)].into_iter().enumerate() {
        let mut entry = archive.by_index(i).unwrap();
        assert_eq!(entry.name().unwrap(), format!("문서-p{}.png", i + 1));
        assert_eq!(entry.compression(), zip::CompressionMethod::Deflated);
        let mut png = Vec::new();
        entry.read_to_end(&mut png).unwrap();
        let image = image::load_from_memory(&png).unwrap().into_rgba8();
        assert_eq!(image.dimensions(), dimensions);
        assert_eq!(image.get_pixel(1, 1).0, [20, 40, 60, 255]);
        total += png.len();
    }
    assert!(zip.len() < total);
    assert_eq!(
        output_bytes(&pdf_to_images(&input, 72.0, total).unwrap()),
        zip
    );
    // The last byte belongs to IEND, which the PNG writer emits during Drop.
    let cap = total - 1;
    assert_eq!(
        pdf_to_images(&input, 72.0, cap).unwrap_err(),
        format!("rendered pages exceeds the {cap}-byte limit")
    );
}

#[test]
fn image_to_pdf_allows_output_cap_equal_to_pdf_size() {
    let input = byte_file("images.zip", image_zip_bytes());
    let default_result =
        image_to_pdf(&input, MAX_MEDIA_OUTPUT_BYTES).expect("default cap should succeed");
    let exact_bytes = output_bytes(&default_result).len();

    let exact_result =
        image_to_pdf(&input, exact_bytes).expect("inclusive exact PDF cap should succeed");

    assert_eq!(output_bytes(&exact_result).len(), exact_bytes);
}

#[test]
fn typed_file_dispatch_matches_public_wire_and_declared_metadata() {
    crate::register_all();
    let image = byte_file("사진.png", png_bytes());
    let directory = FileValue {
        name: "photos".into(),
        mime: None,
        content: FileContent::Directory(vec![image.clone()]),
    };
    let pdf = byte_file("document.pdf", tiny_pdf());
    let office = byte_file("slides.pptx", image_zip_bytes());
    let cap = MAX_MEDIA_OUTPUT_BYTES;
    for (id, args, wire) in [
        (
            crate::IMAGE_CONVERT_TOOL_ID,
            serde_json::json!({"input": image, "output_format": "png"}),
            image_convert(&image, "png", 90, "#FFFFFF", 0, cap, 144.0, "poster"),
        ),
        (
            crate::IMAGES_CONVERT_TOOL_ID,
            serde_json::json!({"images": directory, "output_format": "png"}),
            images_convert(&directory, "png", 90, "#FFFFFF", 0, cap, 144.0, "poster"),
        ),
        (
            crate::IMAGE_TO_PDF_TOOL_ID,
            serde_json::json!({"input": image}),
            image_to_pdf(&image, cap),
        ),
        (
            crate::PDF_TO_IMAGES_TOOL_ID,
            serde_json::json!({"input": pdf}),
            pdf_to_images(&pdf, 144.0, cap),
        ),
        (
            crate::PDF_EXTRACT_IMAGES_TOOL_ID,
            serde_json::json!({"input": pdf}),
            pdf_extract_images(&pdf),
        ),
        (
            crate::PPTX_EXTRACT_IMAGES_TOOL_ID,
            serde_json::json!({"input": office}),
            pptx_extract_images(&office),
        ),
    ] {
        assert!(wire.is_ok(), "{id}: {wire:?}");
        let result = upeg_runtime::try_runtime_dispatch(id, &args).unwrap();
        assert_eq!(result, upeg_runtime::single_text_result(id, wire), "{id}");
    }
}

#[test]
fn pdf_to_images_allows_output_cap_equal_to_zip_size() {
    let input = byte_file("document.pdf", tiny_pdf());
    let default_result =
        pdf_to_images(&input, 72.0, MAX_MEDIA_OUTPUT_BYTES).expect("default cap should succeed");
    let exact_bytes = output_bytes(&default_result).len();

    let exact_result =
        pdf_to_images(&input, 72.0, exact_bytes).expect("inclusive exact zip cap should succeed");

    assert_eq!(output_bytes(&exact_result).len(), exact_bytes);
}

#[test]
fn pdf_to_images_rejects_cap_above_page_sum_when_zip_exceeds_it() {
    let input = byte_file("document.pdf", tiny_pdf());
    let default_result =
        pdf_to_images(&input, 72.0, MAX_MEDIA_OUTPUT_BYTES).expect("default cap should succeed");
    let zip_bytes = output_bytes(&default_result);
    let zip_cap = zip_bytes
        .len()
        .checked_sub(1)
        .expect("fixture zip should not be empty");
    let mut archive =
        zip::ZipArchive::new(Cursor::new(&zip_bytes)).expect("output zip should open");
    let page_bytes = (0..archive.len())
        .try_fold(0_usize, |total, index| {
            let entry_bytes = usize::try_from(
                archive
                    .by_index(index)
                    .expect("page entry should open")
                    .size(),
            )
            .expect("page size should fit usize");
            total.checked_add(entry_bytes)
        })
        .expect("page byte sum should fit usize");
    assert!(
        page_bytes <= zip_cap,
        "fixture must reach the zip writer cap"
    );

    let error =
        pdf_to_images(&input, 72.0, zip_cap).expect_err("zip overhead should exceed the cap");

    assert!(
        error.contains("PDF pages output zip") && error.contains(&format!("{zip_cap}-byte limit")),
        "got {error:?}"
    );
}

#[test]
fn image_to_pdf_dispatcher_defaults_omitted_output_cap() {
    crate::register_all();
    let input = byte_file("images.zip", image_zip_bytes());

    for args in [
        serde_json::json!({
            "input": serde_json::to_value(&input).expect("input should serialize"),
        }),
        serde_json::json!({
            "input": serde_json::to_value(&input).expect("input should serialize"),
            "max_output_bytes": null,
        }),
    ] {
        let output = dispatched_output_file(upeg_runtime::try_runtime_dispatch(
            crate::IMAGE_TO_PDF_TOOL_ID,
            &args,
        ));
        assert!(matches!(output.content, FileContent::Bytes(bytes) if bytes.starts_with(b"%PDF-")));
    }
}

#[test]
fn pdf_to_images_dispatcher_defaults_omitted_output_cap() {
    crate::register_all();
    let input = byte_file("document.pdf", tiny_pdf());

    for args in [
        serde_json::json!({
            "input": serde_json::to_value(&input).expect("input should serialize"),
            "dpi": 72,
        }),
        serde_json::json!({
            "input": serde_json::to_value(&input).expect("input should serialize"),
            "dpi": 72,
            "max_output_bytes": null,
        }),
    ] {
        let output = dispatched_output_file(upeg_runtime::try_runtime_dispatch(
            crate::PDF_TO_IMAGES_TOOL_ID,
            &args,
        ));
        assert!(matches!(output.content, FileContent::Bytes(bytes) if bytes.starts_with(b"PK")));
    }
}
