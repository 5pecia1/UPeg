import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/rust/api/i18n.dart';
import 'package:upeg/src/state/locale_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/expanded_modal/file_metadata_output.dart';
import 'package:upeg/src/widgets/copy_to_clipboard_button.dart';

class MetadataRobot {
  MetadataRobot(this.tester);
  final WidgetTester tester;
  Future<void> pump() => tester.pumpWidget(
    ProviderScope(
      overrides: [
        localeProvider.overrideWithValue(LocaleDto.ko),
        i18nTranslateOverride.overrideWithValue(
          (key, _) => switch (key) {
            'metadata.summary' => '요약',
            'metadata.warnings' => '경고',
            'metadata.details' => '그룹별 메타데이터',
            'metadata.lens_model' => '렌즈 모델',
            'metadata.orientation' => '방향',
            'metadata.creator_tool' => '제작 도구',
            'metadata.frame_rate' => '프레임 속도 (fps)',
            _ => key,
          },
        ),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: FileMetadataOutput(
              tokens: UpegTokens.dark,
              value: {
                'file': {'name': 'photo.jpg'},
                'summary': {
                  'latitude': 37.5,
                  'lens_model': 'Prime',
                  'orientation': 1,
                  'creator_tool': 'Editor',
                  'frame_rate': 24.0,
                },
                'warnings': ['partial'],
                'tags': {
                  'EXIF': {'Camera': 'Example'},
                },
              },
            ),
          ),
        ),
      ),
    ),
  );
  Future<void> check() async {
    expect(find.text('요약'), findsOneWidget);
    expect(find.text('37.5'), findsOneWidget);
    expect(find.text('렌즈 모델'), findsOneWidget);
    expect(find.text('방향'), findsOneWidget);
    expect(find.text('제작 도구'), findsOneWidget);
    expect(find.text('프레임 속도 (fps)'), findsOneWidget);
    expect(find.text('경고'), findsOneWidget);
    expect(find.text('partial'), findsOneWidget);
    expect(find.text('Example'), findsNothing);
    await tester.tap(find.text('EXIF'));
    await tester.pumpAndSettle();
    expect(find.text('Example'), findsOneWidget);
  }
}

class _Writer extends ClipboardWriter {
  String? copied;
  @override
  Future<void> write(String text) async => copied = text;
}

class _LazyCopyRobot {
  _LazyCopyRobot(this.tester);
  final WidgetTester tester;
  final writer = _Writer();
  int calls = 0;

  Future<void> verify() async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localeProvider.overrideWithValue(LocaleDto.en),
          i18nTranslateOverride.overrideWithValue((key, _) => key),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: CopyToClipboardButton(
              textToCopy: '',
              writer: writer,
              textToCopyBuilder: () {
                calls++;
                return 'metadata JSON';
              },
            ),
          ),
        ),
      ),
    );
    expect(calls, 0);
    await tester.tap(find.byType(IconButton));
    await tester.pump();
    expect(calls, 1);
    expect(writer.copied, 'metadata JSON');
  }
}

void main() {
  testWidgets('should encode metadata only when copied', (tester) async {
    await _LazyCopyRobot(tester).verify();
  });

  testWidgets('should show summary and warnings and expand grouped tags', (
    tester,
  ) async {
    final robot = MetadataRobot(tester);
    await robot.pump();
    await robot.check();
  });
}
