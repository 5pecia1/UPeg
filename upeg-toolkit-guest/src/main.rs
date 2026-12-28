use std::io::{self, BufRead, Write};

use upeg_toolkit_guest::{Request, run_result};

fn main() -> io::Result<()> {
    let stdin = io::stdin();
    // Buffer small serializer writes without materializing the entire result.
    let mut stdout = io::BufWriter::new(io::stdout().lock());
    for line in stdin.lock().lines() {
        let request = serde_json::from_str::<Request>(&line?);
        let response = match request {
            Ok(request) => run_result(request),
            Err(error) => upeg_core::ToolResult::Failure(upeg_core::ToolFailure {
                error: upeg_core::ToolError {
                    code: "invalid_request".to_owned(),
                    message: error.to_string(),
                    details: None,
                },
            }),
        };
        serde_json::to_writer(&mut stdout, &response)?;
        stdout.write_all(b"\n")?;
        stdout.flush()?;
    }
    Ok(())
}
