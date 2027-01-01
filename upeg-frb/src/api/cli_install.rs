//! Desktop-only CLI installation. Rust retains the trusted release plan.

use super::boot::FrbError;
#[cfg(not(target_arch = "wasm32"))]
use upeg_cli::cli_install;

#[derive(Debug, Clone)]
#[flutter_rust_bridge::frb(non_opaque)]
pub struct CliStatusDto {
    pub candidates: Vec<String>,
    pub path: Option<String>,
    pub version: Option<String>,
    pub install_path: String,
    pub can_install: bool,
    pub reason_kind: Option<CliStatusReasonDto>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[flutter_rust_bridge::frb(non_opaque)]
pub enum CliStatusReasonDto {
    Unsupported,
    Occupied,
    SelectCandidate,
    InvalidCandidate,
}

#[derive(Debug, Clone)]
#[flutter_rust_bridge::frb(non_opaque)]
pub struct CliInstallPlanDto {
    pub version: String,
    pub path: String,
    pub bytes: u32,
    pub sha256: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[flutter_rust_bridge::frb(non_opaque)]
pub enum CliInstallPhaseDto {
    Idle,
    Downloading,
    Installing,
    Verifying,
}

#[cfg(not(target_arch = "wasm32"))]
fn status_dto(status: cli_install::CliStatus) -> CliStatusDto {
    CliStatusDto {
        candidates: status.candidates,
        path: status.path,
        version: status.version,
        install_path: status.install_path,
        can_install: status.can_install,
        reason_kind: status.reason.map(|reason| match reason {
            cli_install::CliStatusReason::Unsupported => CliStatusReasonDto::Unsupported,
            cli_install::CliStatusReason::Occupied => CliStatusReasonDto::Occupied,
            cli_install::CliStatusReason::SelectCandidate => CliStatusReasonDto::SelectCandidate,
            cli_install::CliStatusReason::InvalidCandidate => CliStatusReasonDto::InvalidCandidate,
        }),
    }
}

#[cfg(not(target_arch = "wasm32"))]
fn install_error(error: cli_install::CliInstallError) -> FrbError {
    use cli_install::CliInstallError;
    let field = match error {
        CliInstallError::Prepare => "cli_prepare",
        CliInstallError::Download | CliInstallError::Cancelled => "cli_download",
        CliInstallError::Install => "cli_install",
        CliInstallError::Verify => "cli_verify",
        CliInstallError::Changed => "cli_changed",
    };
    FrbError::Validation {
        field: field.into(),
        reason: error.to_string(),
    }
}

/// External paths are probed only following an explicit selection.
pub fn load_cli_status(selected_path: Option<String>) -> Result<CliStatusDto, FrbError> {
    #[cfg(not(target_arch = "wasm32"))]
    {
        Ok(status_dto(cli_install::status(selected_path.as_deref())))
    }
    #[cfg(target_arch = "wasm32")]
    {
        let _ = selected_path;
        Err(FrbError::HostUnavailable)
    }
}

/// Fetch release metadata without changing the installation.
pub fn prepare_cli_install() -> Result<CliInstallPlanDto, FrbError> {
    #[cfg(not(target_arch = "wasm32"))]
    {
        let plan = cli_install::prepare().map_err(install_error)?;
        Ok(CliInstallPlanDto {
            version: plan.version,
            path: plan.path,
            bytes: plan.bytes,
            sha256: plan.sha256,
        })
    }
    #[cfg(target_arch = "wasm32")]
    Err(FrbError::HostUnavailable)
}

/// Run only after the user approves the displayed plan.
pub fn install_cli(plan: CliInstallPlanDto) -> Result<CliStatusDto, FrbError> {
    #[cfg(not(target_arch = "wasm32"))]
    {
        cli_install::install(cli_install::CliInstallPlan {
            version: plan.version,
            path: plan.path,
            bytes: plan.bytes,
            sha256: plan.sha256,
        })
        .map(status_dto)
        .map_err(install_error)
    }
    #[cfg(target_arch = "wasm32")]
    {
        let _ = plan;
        Err(FrbError::HostUnavailable)
    }
}

/// Keep cancellation responsive even on a single-worker FRB pool.
#[flutter_rust_bridge::frb(sync)]
pub fn cancel_cli_install() -> bool {
    #[cfg(not(target_arch = "wasm32"))]
    {
        cli_install::cancel()
    }
    #[cfg(target_arch = "wasm32")]
    {
        false
    }
}

/// Reads a short-lived in-memory lock, never waiting for I/O.
#[flutter_rust_bridge::frb(sync)]
pub fn cli_install_phase() -> CliInstallPhaseDto {
    #[cfg(not(target_arch = "wasm32"))]
    {
        use cli_install::CliInstallPhase;
        match cli_install::phase() {
            CliInstallPhase::Idle => CliInstallPhaseDto::Idle,
            CliInstallPhase::Downloading => CliInstallPhaseDto::Downloading,
            CliInstallPhase::Installing => CliInstallPhaseDto::Installing,
            CliInstallPhase::Verifying => CliInstallPhaseDto::Verifying,
        }
    }
    #[cfg(target_arch = "wasm32")]
    {
        CliInstallPhaseDto::Idle
    }
}
