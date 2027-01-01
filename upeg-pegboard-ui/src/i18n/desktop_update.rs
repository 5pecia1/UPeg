//! Desktop update dialog and settings translations.

use phf::{Map, phf_map};

pub(super) static EN: Map<&'static str, &'static str> = phf_map! {
    "desktop.update.check" => "Check for updates",
    "desktop.update.installed" => "Desktop version: {version}",
    "desktop.update.checking" => "Checking for updates…",
    "desktop.update.up_to_date" => "You are up to date.",
    "desktop.update.check_failed" => "Could not check for updates. Try again.",
    "desktop.update.available" => "Update available",
    "desktop.update.title" => "Update available: v{version}",
    "desktop.update.message" => "Install and restart? If automatic installation is unavailable, the official release page will open.",
    "desktop.update.windows_message" => "Open the official release page to download the Windows update. Windows requires a trusted package signature.",
    "desktop.update.approve" => "Install and restart",
    "desktop.update.open_download" => "Open download page",
    "desktop.update.later" => "Later",
    "desktop.update.busy" => "Preparing update…",
    "desktop.update.progress_title" => "Updating to v{version}",
    "desktop.update.restarting" => "Restarting UPeg…",
    "desktop.update.opening" => "Opening the download page…",
    "desktop.update.restart_failed" => "UPeg could not restart. Please try again.",
    "desktop.update.retry_restart" => "Retry restart",
    "desktop.update.failed" => "The update could not be started. Please try again.",
};

pub(super) static KO: Map<&'static str, &'static str> = phf_map! {
    "desktop.update.check" => "업데이트 확인",
    "desktop.update.installed" => "Desktop 버전: {version}",
    "desktop.update.checking" => "업데이트 확인 중…",
    "desktop.update.up_to_date" => "최신 버전을 사용 중입니다.",
    "desktop.update.check_failed" => "업데이트를 확인하지 못했습니다. 다시 시도해 주세요.",
    "desktop.update.available" => "업데이트 사용 가능",
    "desktop.update.title" => "업데이트 사용 가능: v{version}",
    "desktop.update.message" => "설치 후 다시 시작할까요? 자동 설치를 사용할 수 없으면 공식 릴리스 페이지가 열립니다.",
    "desktop.update.windows_message" => "Windows 업데이트를 다운로드할 공식 릴리스 페이지를 엽니다. Windows에는 신뢰할 수 있는 패키지 서명이 필요합니다.",
    "desktop.update.approve" => "설치 후 재시작",
    "desktop.update.open_download" => "다운로드 페이지 열기",
    "desktop.update.later" => "나중에",
    "desktop.update.busy" => "업데이트 준비 중…",
    "desktop.update.progress_title" => "v{version} 업데이트 중",
    "desktop.update.restarting" => "UPeg 재시작 중…",
    "desktop.update.opening" => "다운로드 페이지 여는 중…",
    "desktop.update.restart_failed" => "UPeg를 재시작하지 못했습니다. 다시 시도해 주세요.",
    "desktop.update.retry_restart" => "재시작 다시 시도",
    "desktop.update.failed" => "업데이트를 시작하지 못했습니다. 다시 시도해 주세요.",
};
