//! Read embedded metadata from a single local file with bundled ExifTool.

use serde_json::Value;
use upeg_core::{FileValue, tool};

#[cfg(not(target_arch = "wasm32"))]
mod native;

/// The single structured inspection report output.
pub const FILE_METADATA_RESULT_OUTPUT_ID: &str = "result";

#[tool(
    id = "media.file_metadata",
    display_label = "File metadata",
    description = "Inspect metadata in images, videos, PDFs, and other files locally with ExifTool.",
    toolkit = "media",
    inputs = [
        required input: File(max_count=1, max_file_bytes=52428800, max_total_bytes=52428800) = "File to inspect (up to 50 MiB)",
    ],
    outputs = [result: Json = "File details, metadata summary, grouped tags, and warnings"],
    pin = Launcher,
    pegboard_units = U2,
    invoker = Function,
    surfaces = [Cli, Desktop],
)]
/// Read metadata from a single file without modifying the input.
///
/// # Errors
///
/// Returns an error if the input is invalid or exceeds the size limit, or if
/// the bundled reader cannot complete the inspection.
pub fn file_metadata(input: &FileValue) -> Result<Value, String> {
    #[cfg(not(target_arch = "wasm32"))]
    {
        native::inspect(input)
    }

    #[cfg(target_arch = "wasm32")]
    {
        let _ = input;
        Err("File metadata requires a native Upeg runtime.".into())
    }
}
