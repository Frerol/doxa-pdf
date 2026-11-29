// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_pdf/features/reader/reader_chrome.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(Widget child) => MaterialApp(
  localizationsDelegates: const [
    AppLocalizations.delegate,
    ...GlobalMaterialLocalizations.delegates,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  home: Scaffold(appBar: AppBar(actions: [child])),
);

void main() {
  testWidgets('the reader opens the settings from its app bar', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      _app(
        ReaderDocumentActions(
          library: null,
          libraryId: null,
          compact: false,
          onViewOptions: () {},
          onSettings: () => opened++,
        ),
      ),
    );
    await tester.tap(find.byTooltip('Settings'));
    expect(opened, 1);
  });

  testWidgets('without settings there is no settings button', (tester) async {
    await tester.pumpWidget(
      _app(
        ReaderDocumentActions(
          library: null,
          libraryId: null,
          compact: false,
          onViewOptions: () {},
        ),
      ),
    );
    expect(find.byTooltip('Settings'), findsNothing);
    expect(find.byTooltip('View options'), findsOneWidget);
  });
}
