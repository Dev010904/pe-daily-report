import 'package:daily_report/data/auth.dart';
import 'package:daily_report/data/store.dart';
import 'package:daily_report/export/companies_period_pdf.dart';
import 'package:daily_report/export/company_pdf.dart';
import 'package:daily_report/export/pdf_kit.dart';
import 'package:daily_report/logic/period.dart';
import 'package:daily_report/models/day_data.dart';
import 'package:daily_report/ui/company_page.dart';
import 'package:daily_report/ui/company_pdf_page.dart';
import 'package:daily_report/ui/idle_lock.dart';
import 'package:daily_report/ui/share.dart' as share;
import 'package:daily_report/util/dates.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import 'helpers.dart';

/// Company PDFs for the company and period the user chooses, and the
/// website's lock after a while without use.
void main() {
  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  group('periods', () {
    final now = DateTime(2026, 11, 15);

    test('a month that is over ends on its last day', () {
      final p = Period.month(DateTime(2026, 10), now: now);
      expect(p.from, '2026-10-01');
      expect(p.to, '2026-10-31');
      expect(p.label, 'October 2026');
      expect(p.longText(now: now), 'October 2026  (01-10-2026 to 31-10-2026)');
    });

    test('the running month and business year end today', () {
      expect(Period.month(DateTime(2026, 11), now: now).to, '2026-11-15');
      final fy = Period.businessYear(2026, now: now);
      expect(fy.from, '2026-04-01');
      expect(fy.to, '2026-11-15');
      expect(fy.label, 'April 2026 - March 2027');
      expect(Period.businessYear(2025, now: now).to, '2026-03-31');
      expect(businessYearOfDate(DateTime(2026, 3, 31)), 2025);
      expect(businessYearOfDate(DateTime(2026, 4, 1)), 2026);
    });

    test('February and leap years', () {
      expect(
        Period.month(DateTime(2028, 2), now: DateTime(2028, 12, 1)).to,
        '2028-02-29',
      );
      expect(
        Period.month(DateTime(2027, 2), now: DateTime(2028, 12, 1)).to,
        '2027-02-28',
      );
    });

    test('chosen dates and everything', () {
      final p = Period.dates(DateTime(2026, 11, 3), DateTime(2026, 11, 9));
      expect((p.from, p.to), ('2026-11-03', '2026-11-09'));
      expect(p.label, '03-11-2026 to 09-11-2026');
      expect(p.longText(now: now), '03-11-2026 to 09-11-2026');
      expect(Period.all.isAll, isTrue);
      expect(Period.all.longText(now: now), 'All dates up to 15-11-2026');
    });
  });

  group('PDFs', () {
    late AppStore store;
    late NamedItem a, b, quiet;

    setUp(() async {
      store = await newStore();
      a = await store.addCompany('Alpha Engineering');
      b = await store.addCompany('Bharat Steel');
      quiet = await store.addCompany('Chirag Works');
      await store.setCompanyOpening(quiet, {'O2': 2});
      Entry e(String id, NamedItem c, Map<String, int> full, Map<String, int> empty) =>
          Entry(id: id, companyId: c.id, company: c.name, full: full, empty: empty);
      await store.saveDay(
        DayData(
          '2026-10-05',
          entries: [
            e('o1', a, {'O2': 5, 'CO2': 2}, {}),
            e('o2', b, {'O2': 3}, {}),
          ],
        ),
      );
      await store.saveDay(
        DayData(
          '2026-11-02',
          entries: [
            e('n1', a, {'O2': 4}, {'O2': 3, 'CO2': 1}),
          ],
        ),
      );
    });

    test('all companies for one month: start, supplied, empty, end', () {
      final sums = companyPeriodSums(
        store,
        Period.month(DateTime(2026, 11), now: DateTime(2026, 11, 30)),
      );
      // Bharat had nothing in November but still has cylinders; Chirag
      // only has its starting stock. Both are listed.
      expect(sums.map((s) => s.company.name), [
        'Alpha Engineering',
        'Bharat Steel',
        'Chirag Works',
      ]);
      final alpha = sums.first;
      expect(alpha.start, {'O2': 5, 'CO2': 2});
      expect(alpha.supplied, {'O2': 4});
      expect(alpha.received, {'O2': 3, 'CO2': 1});
      expect(alpha.end, {'O2': 6, 'CO2': 1});
      expect(sums[1].supplied, isEmpty);
      expect(sums[1].end, {'O2': 3});
    });

    Future<String> texts(Future<List<int>> Function() build) async {
      debugPdfTexts = [];
      try {
        final bytes = await build();
        expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
        return debugPdfTexts!.join('\n');
      } finally {
        debugPdfTexts = null;
      }
    }

    test('the all-companies PDF for a month', () async {
      final p = Period.month(DateTime(2026, 11), now: DateTime(2026, 11, 30));
      final all = await texts(() => buildCompaniesPeriodPdf(store, p));
      expect(all, contains('COMPANY-WISE SUPPLY & EMPTY'));
      expect(all, contains('November 2026  (01-11-2026 to 30-11-2026)'));
      expect(all, contains('Alpha Engineering'));
      expect(all, contains('ALL COMPANIES TOGETHER'));
      expect(companiesPeriodFileName(p), 'PE_Companies_November_2026.pdf');
    });

    test('a company statement for a month shows the month', () async {
      final all = await texts(
        () => buildCompanyStatementPdf(
          store,
          a.id,
          from: '2026-11-01',
          to: '2026-11-30',
          label: 'November 2026',
        ),
      );
      expect(all, contains('Alpha Engineering'));
      expect(all, contains('November 2026  (01-11-2026 to 30-11-2026)'));
      expect(all, contains('STOCK AT START'));
      expect(all, contains('7 cylinders')); // 5 O2 + 2 CO2 from October
      expect(all, contains('+4 cylinders'));
      expect(all, contains('-4 cylinders'));
      expect(
        companyStatementFileName(
          a.name,
          from: '2026-11-01',
          to: '2026-11-30',
          label: 'November 2026',
        ),
        'PE_Company_Alpha_Engineering_November_2026.pdf',
      );
      // Everything: the date of the day it was made.
      expect(
        companyStatementFileName(a.name, label: 'All dates'),
        'PE_Company_Alpha_Engineering_${fmtDmy(today())}.pdf',
      );
    });
  });

  group('company PDF page', () {
    late AppStore store;
    late NamedItem a, b;
    final sent = <String>[];
    final thisMonth = DateTime(today().year, today().month);
    final lastMonth = DateTime(today().year, today().month - 1);

    setUp(() async {
      sent.clear();
      share.deliverFile = (bytes, name, mime, text) async {
        sent.add(name);
        return 'shared';
      };
      store = await newStore();
      a = await store.addCompany('Alpha Engineering');
      b = await store.addCompany('Bharat Steel');
      await store.saveDay(
        DayData(
          dayKey(lastMonth),
          entries: [
            Entry(
              id: 'x1',
              companyId: b.id,
              company: b.name,
              full: {'O2': 3},
            ),
          ],
        ),
      );
    });

    Future<void> pc(WidgetTester t, Widget page) async {
      t.view.physicalSize = const Size(1366, 768) * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: page));
      await t.pumpAndSettle();
    }

    Future<void> press(WidgetTester t, LogicalKeyboardKey k) async {
      await t.sendKeyEvent(k);
      await t.pumpAndSettle();
    }

    Future<void> makePdf(WidgetTester t) async {
      final before = sent.length;
      await t.runAsync(() async {
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        for (var i = 0; i < 300 && sent.length == before; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await t.pumpAndSettle();
      expect(sent.length, before + 1, reason: 'a PDF should have been made');
    }

    String name(Finder f) => t0!.widget<Text>(f).data!;

    testWidgets('PC: choose a company and last month with the keyboard', (
      t,
    ) async {
      t0 = t;
      await pc(t, CompanyPdfPage(store: store, date: dayKey(today())));
      // Starts with all companies' stock on the day: Enter makes it.
      expect(name(find.byKey(const Key('pdfCompanyName'))), 'All companies');
      await makePdf(t);
      expect(sent.last, startsWith('PE_Companies_Cylinders_'));

      // C: choose the company by typing, Enter.
      await press(t, LogicalKeyboardKey.keyC);
      expect(find.text('Choose company'), findsOneWidget);
      await t.enterText(find.byKey(const Key('companyChoiceSearch')), 'bha');
      await t.pumpAndSettle();
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(find.text('Choose company'), findsNothing);
      expect(name(find.byKey(const Key('pdfCompanyName'))), 'Bharat Steel');

      // One company: "One month" (this month) is chosen; ← = last month.
      expect(
        name(find.byKey(const Key('pdfPeriodLabel'))),
        DateFormat('MMMM yyyy').format(thisMonth),
      );
      await press(t, LogicalKeyboardKey.arrowLeft);
      expect(
        name(find.byKey(const Key('pdfPeriodLabel'))),
        DateFormat('MMMM yyyy').format(lastMonth),
      );
      expect(find.textContaining('1 entry'), findsOneWidget);
      await makePdf(t);
      expect(
        sent.last,
        'PE_Company_Bharat_Steel_${DateFormat('MMMM_yyyy').format(lastMonth)}.pdf',
      );

      // → cannot go past this month.
      await press(t, LogicalKeyboardKey.arrowRight);
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(
        name(find.byKey(const Key('pdfPeriodLabel'))),
        DateFormat('MMMM yyyy').format(thisMonth),
      );

      // Y: business year; A: all dates; S (stock) is only for all companies.
      await press(t, LogicalKeyboardKey.keyY);
      final fy = businessYearOfDate(today());
      expect(
        name(find.byKey(const Key('pdfPeriodLabel'))),
        'April $fy - March ${fy + 1}',
      );
      await press(t, LogicalKeyboardKey.keyS);
      expect(find.byKey(const Key('pdfOption_stock')), findsNothing);
      await press(t, LogicalKeyboardKey.keyA);
      await makePdf(t);
      expect(sent.last, 'PE_Company_Bharat_Steel_${fmtDmy(today())}.pdf');

      // Back to all companies: the first choice in the list.
      await press(t, LogicalKeyboardKey.keyC);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(name(find.byKey(const Key('pdfCompanyName'))), 'All companies');
      await press(t, LogicalKeyboardKey.keyM);
      await press(t, LogicalKeyboardKey.arrowLeft);
      await makePdf(t);
      expect(
        sent.last,
        'PE_Companies_${DateFormat('MMMM_yyyy').format(lastMonth)}.pdf',
      );
    });

    testWidgets('company chooser: arrows move, Esc keeps the old choice', (
      t,
    ) async {
      t0 = t;
      await pc(
        t,
        CompanyPdfPage(store: store, date: dayKey(today()), companyId: a.id),
      );
      expect(name(find.byKey(const Key('pdfCompanyName'))), 'Alpha Engineering');
      await press(t, LogicalKeyboardKey.keyC);
      await press(t, LogicalKeyboardKey.escape);
      expect(find.text('Choose company'), findsNothing);
      expect(name(find.byKey(const Key('pdfCompanyName'))), 'Alpha Engineering');
      // All companies, Alpha, Bharat: two down = Bharat.
      await press(t, LogicalKeyboardKey.keyC);
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.arrowDown);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(name(find.byKey(const Key('pdfCompanyName'))), 'Bharat Steel');
    });

    testWidgets('a company page opens the PDF page with its period', (t) async {
      t0 = t;
      await pc(t, CompanyPage(store: store, companyId: b.id));
      await press(t, LogicalKeyboardKey.keyL); // last month on the page
      await press(t, LogicalKeyboardKey.keyP);
      expect(find.text('Company PDF'), findsOneWidget);
      expect(name(find.byKey(const Key('pdfCompanyName'))), 'Bharat Steel');
      expect(
        name(find.byKey(const Key('pdfPeriodLabel'))),
        DateFormat('MMMM yyyy').format(lastMonth),
      );
      await makePdf(t);
      expect(
        sent.last,
        'PE_Company_Bharat_Steel_${DateFormat('MMMM_yyyy').format(lastMonth)}.pdf',
      );
    });
  });

  group('website lock', () {
    testWidgets(
      'locks after a while unused; the password brings back the same page',
      (t) async {
        var now = DateTime(2026, 11, 30, 10);
        final auth = FakeAuthService(signedInAs: 'demo'); // password1
        final nav = GlobalKey<NavigatorState>();
        final typed = TextEditingController(text: 'half typed entry');
        await t.pumpWidget(
          MaterialApp(
            navigatorKey: nav,
            builder: (context, child) => IdleLock(
              auth: auth,
              navigator: nav,
              after: const Duration(minutes: 30),
              enabled: true,
              clock: () => now,
              child: child!,
            ),
            home: Scaffold(
              body: TextField(key: const Key('work'), controller: typed),
            ),
          ),
        );
        await t.pumpAndSettle();

        // Using it keeps it open.
        now = now.add(const Duration(minutes: 20));
        await t.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
        now = now.add(const Duration(minutes: 20));
        await t.pump(const Duration(seconds: 21));
        expect(find.byType(LockPage), findsNothing);

        // 30 minutes without use: locked.
        now = now.add(const Duration(minutes: 31));
        await t.pump(const Duration(seconds: 21));
        await t.pumpAndSettle();
        expect(find.byType(LockPage), findsOneWidget);
        expect(find.text('demo'), findsOneWidget);

        // Wrong password: stays locked. Esc / back cannot get past it.
        await t.enterText(find.byKey(const Key('lockPassword')), 'nope');
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
        expect(find.text('Wrong username or password.'), findsOneWidget);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();
        expect(find.byType(LockPage), findsOneWidget);
        await nav.currentState!.maybePop();
        await t.pumpAndSettle();
        expect(find.byType(LockPage), findsOneWidget);

        // Right password: back to the page, nothing lost.
        await t.enterText(find.byKey(const Key('lockPassword')), 'password1');
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
        expect(find.byType(LockPage), findsNothing);
        expect(typed.text, 'half typed entry');
        expect(auth.signedIn, isTrue);

        // Locked again later; "Log out" signs out.
        now = now.add(const Duration(minutes: 45));
        await t.pump(const Duration(seconds: 21));
        await t.pumpAndSettle();
        expect(find.byType(LockPage), findsOneWidget);
        await t.tap(find.byKey(const Key('lockLogout')));
        await t.pumpAndSettle();
        expect(auth.signedIn, isFalse);
      },
    );

    testWidgets('off on the phone app', (t) async {
      var now = DateTime(2026, 11, 30, 10);
      final nav = GlobalKey<NavigatorState>();
      await t.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          builder: (context, child) => IdleLock(
            auth: FakeAuthService(signedInAs: 'demo'),
            navigator: nav,
            after: const Duration(minutes: 30),
            enabled: false,
            clock: () => now,
            child: child!,
          ),
          home: const Scaffold(body: Text('home')),
        ),
      );
      now = now.add(const Duration(hours: 5));
      await t.pump(const Duration(minutes: 1));
      expect(find.byType(LockPage), findsNothing);
    });
  });
}

/// The tester of the running test (for the small text helper above).
WidgetTester? t0;
