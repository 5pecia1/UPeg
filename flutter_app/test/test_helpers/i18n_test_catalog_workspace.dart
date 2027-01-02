import 'package:upeg/src/rust/api/i18n.dart' show LocaleDto;

const Map<String, Map<LocaleDto, String>> workspaceTestCatalog = {
  'workspace.pin_copy': {
    LocaleDto.en: 'Pin a copy to {board}',
    LocaleDto.ko: '{board}에 새 핀 추가',
  },
  'workspace.kind.inline': {LocaleDto.en: 'Inline', LocaleDto.ko: '보드 입력'},
  'workspace.kind.launcher': {LocaleDto.en: 'Launcher', LocaleDto.ko: '바로가기'},
  'workspace.kind.live': {LocaleDto.en: 'Live', LocaleDto.ko: '실시간'},
  'workspace.kind.action': {LocaleDto.en: 'Action', LocaleDto.ko: '즉시 실행'},
  'workspace.kind.embed': {LocaleDto.en: 'EMBED', LocaleDto.ko: '웹 보기'},
  'workspace.kind.controlledEmbed': {
    LocaleDto.en: 'Web action',
    LocaleDto.ko: '웹 자동화',
  },
  'workspace.kind.chain': {LocaleDto.en: 'Chain', LocaleDto.ko: '연결 실행'},
  'workspace.kind.llm': {LocaleDto.en: 'AI', LocaleDto.ko: 'AI'},
  'workspace.quit_title': {
    LocaleDto.en: 'Quit UPeg?',
    LocaleDto.ko: 'UPeg을 종료할까요?',
  },
  'workspace.quit_body': {
    LocaleDto.en:
        'This will close the desktop app and stop its local services.',
    LocaleDto.ko: '데스크톱 앱과 이 앱에서 제공하는 로컬 서비스가 종료됩니다.',
  },
  'workspace.quit': {LocaleDto.en: 'Quit', LocaleDto.ko: '종료'},
  'workspace.tool_missing': {
    LocaleDto.en: 'Tool not found: {tool_id}',
    LocaleDto.ko: '도구를 찾을 수 없습니다. {tool_id}',
  },
  'workspace.pin_scope': {
    LocaleDto.en: 'On this board only',
    LocaleDto.ko: '이 보드의 핀만',
  },
  'workspace.pin_mode': {
    LocaleDto.en: 'Go to the selected pin without running it.',
    LocaleDto.ko: '실행하지 않고 선택한 핀으로 이동합니다.',
  },
  'workspace.boards': {LocaleDto.en: 'Boards', LocaleDto.ko: '내 보드'},
  'workspace.search': {
    LocaleDto.en: 'Search tools and pins',
    LocaleDto.ko: '도구와 핀 검색',
  },
  'workspace.filter': {LocaleDto.en: 'Filter by tag', LocaleDto.ko: '태그로 필터'},
  'workspace.all': {LocaleDto.en: 'All', LocaleDto.ko: '전체'},
  'workspace.empty_filter': {
    LocaleDto.en: 'No pins match this tag',
    LocaleDto.ko: '이 태그에 해당하는 핀이 없습니다',
  },
  'workspace.show_all': {
    LocaleDto.en: 'Show all pins',
    LocaleDto.ko: '모든 핀 보기',
  },
  'workspace.retry': {LocaleDto.en: 'Try again', LocaleDto.ko: '다시 시도'},
  'workspace.layout_failed': {
    LocaleDto.en: 'Could not load this board.',
    LocaleDto.ko: '보드를 불러오지 못했습니다.',
  },
  'workspace.pin': {LocaleDto.en: 'Pin to board', LocaleDto.ko: '보드에 고정'},
  'workspace.shortcuts': {LocaleDto.en: 'Shortcuts', LocaleDto.ko: '단축키'},
  'workspace.english': {LocaleDto.en: 'English', LocaleDto.ko: 'English'},
  'workspace.korean': {LocaleDto.en: '한국어', LocaleDto.ko: '한국어'},
  'workspace.memo': {LocaleDto.en: 'Write a note…', LocaleDto.ko: '메모를 입력하세요'},
  'workspace.run_on_input': {
    LocaleDto.en: 'Runs as you type',
    LocaleDto.ko: '입력하면 바로 실행됩니다',
  },
  'tool.convert.base64_encode.input.input.hint': {
    LocaleDto.en: 'UTF-8 text',
    LocaleDto.ko: '인코딩할 텍스트',
  },
  'tool.convert.base64_decode.input.input.hint': {
    LocaleDto.en: 'Base64 text',
    LocaleDto.ko: 'Base64 문자열',
  },
  "board.canvas.add_tool": {LocaleDto.en: "Add tool", LocaleDto.ko: "도구 추가"},
  "workbench.theme.label": {LocaleDto.en: "Board theme", LocaleDto.ko: "보드 테마"},
  "workbench.theme.change": {
    LocaleDto.en: "Change board theme",
    LocaleDto.ko: "보드 테마 변경",
  },
  "workbench.theme.close": {
    LocaleDto.en: "Close themes",
    LocaleDto.ko: "테마 닫기",
  },
  "workbench.theme.soda": {LocaleDto.en: "Soda", LocaleDto.ko: "소다"},
  "workbench.theme.citrus": {LocaleDto.en: "Citrus", LocaleDto.ko: "시트러스"},
  "workbench.theme.mint": {LocaleDto.en: "Mint", LocaleDto.ko: "민트"},
  "workbench.theme.berry": {LocaleDto.en: "Berry", LocaleDto.ko: "베리"},
  "workbench.theme.paper": {LocaleDto.en: "Color Paper", LocaleDto.ko: "색종이"},
  "workbench.theme.classic": {LocaleDto.en: "Classic", LocaleDto.ko: "기본"},
  "workbench.mode.light": {
    LocaleDto.en: "Switch to light mode",
    LocaleDto.ko: "라이트 모드로 전환",
  },
  "workbench.mode.dark": {
    LocaleDto.en: "Switch to dark mode",
    LocaleDto.ko: "다크 모드로 전환",
  },
  "settings.theme.system": {LocaleDto.en: "System", LocaleDto.ko: "시스템"},
  "workbench.pins": {
    LocaleDto.en: "{count} pinned",
    LocaleDto.ko: "핀 {count}개",
  },
  "workbench.done": {LocaleDto.en: "Done editing", LocaleDto.ko: "편집 완료"},
  "workbench.edit_hint": {
    LocaleDto.en: "Drag a peg to move a tool or drag its corner to resize it.",
    LocaleDto.ko: "주황 핀을 끌면 이동하고 모서리를 끌면 크기가 바뀝니다.",
  },
  "workbench.filtered": {
    LocaleDto.en: "{tag} · {count}",
    LocaleDto.ko: "{tag} · {count}개",
  },
  "pin.result.plain_text": {LocaleDto.en: "Plain text", LocaleDto.ko: "일반 텍스트"},
  "pin.result.formatted_json": {
    LocaleDto.en: "Formatted JSON",
    LocaleDto.ko: "정렬 결과",
  },
  "workbench.default_accent": {LocaleDto.en: "Default", LocaleDto.ko: "테마 기본"},
};
