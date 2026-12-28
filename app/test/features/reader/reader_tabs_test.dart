// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/reader/reader_tabs.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final released = <String>[];
  ReaderTab tab(String key) => ReaderTab(
    key: key,
    title: key,
    source: FileSource('/$key'),
    release: () async => released.add(key),
  );
  setUp(released.clear);

  group('reader tabs (FR-FILE-007)', () {
    test('moving a tab keeps the shown one shown', () {
      final tabs = ReaderTabs()
        ..open(tab('a'))
        ..open(tab('b'))
        ..open(tab('c'))
        ..activate(0);
      tabs.move(0, 2);
      expect(tabs.tabs.map((t) => t.key), ['b', 'c', 'a']);
      expect(tabs.active?.key, 'a');
      tabs.move(2, 0);
      expect(tabs.tabs.map((t) => t.key), ['a', 'b', 'c']);
      expect(tabs.activeIndex, 0);
    });

    test('closing a tab left of the shown one keeps showing it', () async {
      final tabs = ReaderTabs()
        ..open(tab('a'))
        ..open(tab('b'))
        ..open(tab('c'));
      tabs.close(0);
      expect(tabs.active?.key, 'c');
      await pumpEventQueue();
      expect(released, ['a']);
    });

    test('a restored tab gets its source once, then releases it', () async {
      var reopened = 0;
      final restored = ReaderTab(
        key: 'r',
        title: 'r',
        reopen: () async {
          reopened++;
          return (
            source: const FileSource('/r') as DocumentSource,
            release: () async => released.add('r'),
          );
        },
      );
      final tabs = ReaderTabs()..restore([restored], active: 0);
      await Future.wait([tabs.acquire(restored), tabs.acquire(restored)]);
      expect(reopened, 1);
      tabs.close(0);
      await pumpEventQueue();
      expect(released, ['r']);
    });

    // Back stops at an active tool or the open search first, but closing the
    // last tab leaves the reader whatever is active (#422).
    for (final active in ['no tool', 'a tool', 'the search']) {
      testWidgets('closing the last tab leaves the reader with $active on', (
        tester,
      ) async {
        tester.view
          ..physicalSize = const Size(1280, 800)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final tools = AnnotationTools();
        addTearDown(tools.dispose);
        final tabs = ReaderTabs()..open(tab('a'));
        addTearDown(tabs.dispose);
        final engine = FakePdfEngine({
          '/a': const FakeDocument(pages: [FakePage()]),
        });
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ReaderWorkspace(
                      tabs: tabs,
                      engine: Future.value(engine),
                      tools: tools,
                    ),
                  ),
                ),
                child: const Text('Library'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Library'));
        await tester.pumpAndSettle();
        if (active == 'a tool') tools.select(AnnotationTool.pen);
        if (active == 'the search') {
          await tester.tap(find.byTooltip('Search'));
        }
        await tester.pumpAndSettle();

        if (active == 'the search') {
          // The search bar covers the tabs; the tab closes from elsewhere.
          tabs.close(0);
        } else {
          // The second tap comes before the row is gone.
          final close = find.byTooltip('Close a');
          await tester.tap(close);
          await tester.tap(close);
        }
        await tester.pumpAndSettle();
        expect(tabs.isEmpty, isTrue);
        expect(find.byType(ReaderWorkspace), findsNothing);
        expect(find.text('Library'), findsOneWidget);
      });
    }
  });
}
