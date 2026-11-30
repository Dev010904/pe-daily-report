import 'package:daily_report/export/companies_period_pdf.dart';
import 'package:daily_report/export/company_pdf.dart';
import 'package:daily_report/export/day_pdf.dart';
import 'package:daily_report/export/pdf_kit.dart';
import 'package:daily_report/export/plant_pdf.dart';
import 'package:daily_report/export/register_pdf.dart';
import 'package:daily_report/logic/period.dart';
import 'package:daily_report/logic/plant_report.dart';
import 'package:daily_report/models/day_data.dart';
import 'package:daily_report/models/gas.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// PDFs are shared with companies: the filling plants (where cylinders are
/// filled and loan cylinders come from) must never be named in them.
void main() {
  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  test('no filling plant is named in any shared PDF', () async {
    final store = await newStore();
    final p1 = await store.addPlant('Alpha Test Plant');
    final p2 = await store.addPlant('Beta Gas Works');
    final c = await store.addCompany('Gamma Fabricators');
    await store.saveDay(
      DayData(
        '2026-11-01',
        openFull: {'O2': 20, kArgon: 10},
        openEmpty: {'O2': 12, kArgon: 8},
        plantSent: {
          'O2': {p1.id: 5, p2.id: 3},
          kArgon: {p1.id: 4},
        },
        plantFilled: {
          'O2': {p1.id: 2},
        },
        fillingRemarks: {fillingRemarkKey(kArgon, p1.id): 'SPL 2'},
        loanIn: {
          kArgon: {p1.id: 6, p2.id: 4},
        },
        entries: [
          Entry(
            id: 'e1',
            companyId: c.id,
            company: c.name,
            challan: '101',
            full: {'O2': 3},
            empty: {'O2': 1},
            loanFull: {
              kArgon: {p1.id: 2, p2.id: 1},
            },
            remarks: {
              kArgon: 'ARGON SPL',
              '$kArgon|${p1.id}': 'loan from the plant',
            },
          ),
        ],
      ),
    );
    await store.saveDay(
      DayData(
        '2026-11-02',
        entries: [
          Entry(
            id: 'e2',
            companyId: c.id,
            company: c.name,
            challan: '102',
            loanEmpty: {
              kArgon: {p2.id: 1},
            },
          ),
        ],
      ),
    );

    // The loan of one gas from two plants is shown once, added up.
    expect(
      loanLines({
        kArgon: {p1.id: 2, p2.id: 1},
      }),
      'LOAN ARGON : 3',
    );

    Future<List<String>> texts(Future<List<int>> Function() build) async {
      debugPdfTexts = [];
      try {
        final bytes = await build();
        expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
        return debugPdfTexts!;
      } finally {
        debugPdfTexts = null;
      }
    }

    final shared = {
      'day report': () => buildDayPdf(store, ['2026-11-01', '2026-11-02']),
      'register': () => buildRegisterPdf(store, '2026-11-01', '2026-11-30'),
      'company statement': () => buildCompanyStatementPdf(store, c.id),
      'company statement for a month': () => buildCompanyStatementPdf(
        store,
        c.id,
        from: '2026-11-01',
        to: '2026-11-30',
        label: 'November 2026',
      ),
      'all companies': () => buildCompanySummaryPdf(store, '2026-11-02'),
      'all companies for a month': () => buildCompaniesPeriodPdf(
        store,
        Period.month(DateTime(2026, 11), now: DateTime(2026, 11, 30)),
      ),
    };
    for (final e in shared.entries) {
      final all = (await texts(e.value)).join('\n');
      expect(all, isNotEmpty, reason: e.key);
      for (final name in ['Alpha', 'Beta']) {
        expect(all.contains(name), isFalse, reason: '${e.key} names $name');
      }
    }
    // The loans are still there, just without names.
    final day = (await texts(shared['day report']!)).join('\n');
    expect(day, contains('LOAN ARGON : 3'));
    expect(day, contains('Filling plant'));
    expect(day, contains('SPL 2'));
    final statement = (await texts(shared['company statement']!)).join('\n');
    expect(statement, contains('LOAN ARGON : 3'));

    // A plant's own filling report names only that plant.
    final own = (await texts(
      () => buildPlantReportPdf(
        store,
        p1.id,
        group: PlantGroup.day,
        period: 'November 2026',
      ),
    )).join('\n');
    expect(own, contains('Alpha Test Plant'));
    expect(own.contains('Beta'), isFalse);
  });
}
