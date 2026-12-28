import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/expanded_modal/presentation_table.dart';

class TableRobot {
  TableRobot(this.tester);
  final WidgetTester tester;
  Future<void> pumpTable(
    ValueChanged<PresentationTableRow> onSelect, {
    int rowCount = 1000,
  }) async {
    final theme = UpegTheme.darkTheme();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: PresentationTable(
              columns: const [PresentationTableColumn(label: 'Name')],
              rows: [
                for (var i = 0; i < rowCount; i++)
                  PresentationTableRow(
                    key: '$i',
                    cells: ['row-$i'],
                    rawJson: '{}',
                  ),
              ],
              actions: const [],
              rowActionsEnabled: true,
              diagnostics: const [],
              onReadRowNavigate: onSelect,
              tokens: theme.extension<UpegTokens>()!,
              searchHint: 'Search',
              emptyLabel: 'Empty',
            ),
          ),
        ),
      ),
    );
  }

  String? get focusedRow {
    String? key;
    FocusManager.instance.primaryFocus?.context?.visitAncestorElements((node) {
      final widgetKey = node.widget.key;
      if (widgetKey is ValueKey<String> &&
          widgetKey.value.startsWith('presentation-table-row-')) {
        key = widgetKey.value;
        return false;
      }
      return true;
    });
    return key;
  }

  Future<void> expectKeyboardTraversal() async {
    final forward = <String>{};
    for (var i = 0; i < 130 && focusedRow != 'presentation-table-row-59'; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      if (focusedRow case final row?) forward.add(row);
    }
    expect(focusedRow, 'presentation-table-row-59');
    expect(
      forward,
      containsAll([for (var i = 0; i < 60; i++) 'presentation-table-row-$i']),
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(focusedRow, 'presentation-table-row-58');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    final reverse = <String>{
      'presentation-table-row-59',
      'presentation-table-row-58',
    };
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    for (var i = 0; i < 130 && focusedRow != 'presentation-table-row-0'; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      if (focusedRow case final row?) reverse.add(row);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(focusedRow, 'presentation-table-row-0');
    expect(
      reverse,
      containsAll([for (var i = 0; i < 60; i++) 'presentation-table-row-$i']),
    );
  }

  void expectBoundedRows() {
    final count = find
        .byWidgetPredicate(
          (widget) =>
              widget is InkWell &&
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'presentation-table-row-',
              ),
          skipOffstage: false,
        )
        .evaluate()
        .length;
    expect(count, lessThan(100));
  }

  Future<void> filterAndSelect() async {
    await tester.enterText(find.byType(TextField), 'row-999');
    await tester.pump();
    await tester.tap(find.byKey(const Key('presentation-table-sort-0')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('presentation-table-row-999')));
    await tester.pump();
  }

  Future<void> selectLast() async {
    final list = find.byKey(const Key('presentation-table-rows'));
    final scroll = tester.state<ScrollableState>(
      find.descendant(of: list, matching: find.byType(Scrollable)),
    );
    scroll.position.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('presentation-table-row-999')));
    await tester.pump();
  }
}

void main() {
  testWidgets('large table supports forward and reverse keyboard traversal', (
    tester,
  ) async {
    PresentationTableRow? selected;
    final robot = TableRobot(tester);
    await robot.pumpTable((row) => selected = row, rowCount: 60);
    await robot.expectKeyboardTraversal();
    expect(selected?.key, '58');
  });

  testWidgets('large table lazily builds and selects its last row', (
    tester,
  ) async {
    PresentationTableRow? selected;
    final robot = TableRobot(tester);
    await robot.pumpTable((row) => selected = row);
    robot.expectBoundedRows();
    await robot.selectLast();
    robot.expectBoundedRows();
    expect(selected?.key, '999');
    selected = null;
    await robot.filterAndSelect();
    expect(selected?.key, '999');
  });
}
