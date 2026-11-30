import 'package:pdf/widgets.dart' as pw;

import '../data/store.dart';
import '../logic/period.dart';
import '../models/day_data.dart';
import '../models/gas.dart';
import '../util/dates.dart';
import 'pdf_kit.dart';

/// e.g. PE_Companies_November_2026.pdf
String companiesPeriodFileName(Period p) =>
    'PE_Companies_${p.isAll ? 'All_dates_to_${fmtDmy(today())}' : safeName(p.label)}.pdf';

/// One company's figures for a period (in the all-companies report).
class CompanyPeriodSums {
  final NamedItem company;
  final Map<String, int> start;
  final Map<String, int> supplied;
  final Map<String, int> received;
  final Map<String, int> end;
  const CompanyPeriodSums(
    this.company,
    this.start,
    this.supplied,
    this.received,
    this.end,
  );

  bool get isEmpty =>
      start.isEmpty && supplied.isEmpty && received.isEmpty && end.isEmpty;

  /// Gases with anything in them, in the standard order.
  List<Gas> get gases => [
    for (final g in kGases)
      if ((start[g.code] ?? 0) != 0 ||
          (supplied[g.code] ?? 0) != 0 ||
          (received[g.code] ?? 0) != 0 ||
          (end[g.code] ?? 0) != 0)
        g,
  ];
}

Map<String, int> _noZeros(Map<String, int> m) => {
  for (final e in m.entries)
    if (e.value != 0) e.key: e.value,
};

int _total(Map<String, int> m) => m.values.fold(0, (a, b) => a + b);

/// Every company that had cylinders, got a supply or gave empties back in
/// [p]: stock at the start, supplied, empty received and stock at the end.
List<CompanyPeriodSums> companyPeriodSums(AppStore store, Period p) {
  final out = <CompanyPeriodSums>[];
  for (final c in store.companies) {
    final led = store.ledger(c.id, from: p.from, to: p.to);
    final s = CompanyPeriodSums(
      c,
      _noZeros(led.start),
      _noZeros(led.supplied),
      _noZeros(led.received),
      _noZeros(led.end),
    );
    if (!s.isEmpty) out.add(s);
  }
  return out..sort(
    (a, b) =>
        a.company.name.toLowerCase().compareTo(b.company.name.toLowerCase()),
  );
}

/// All companies for a period (a month, a business year...): for each
/// company and gas the stock at the start, supplied, empty received and the
/// stock at the end, then all companies together gas by gas.
Future<List<int>> buildCompaniesPeriodPdf(AppStore store, Period p) async {
  final kit = await PdfKit.load();
  final doc = kit.doc('Company Cylinders');
  final list = companyPeriodSums(store, p);
  String n(int v) => v == 0 ? '' : '$v';

  final rows = <pw.TableRow>[
    pw.TableRow(
      repeat: true,
      decoration: pw.BoxDecoration(color: PdfC.head),
      children: [
        headCell('Sr'),
        headCell('Company Name', align: pw.TextAlign.left),
        headCell('Gas', align: pw.TextAlign.left),
        headCell('Stock at\nstart'),
        headCell('Supplied', color: PdfC.green),
        headCell('Empty\nreceived'),
        pw.Container(color: PdfC.balBg, child: headCell('Stock at\nend')),
      ],
    ),
  ];
  final start = <String, int>{},
      supplied = <String, int>{},
      received = <String, int>{},
      end = <String, int>{};
  void add(Map<String, int> into, Map<String, int> m) =>
      m.forEach((k, v) => into[k] = (into[k] ?? 0) + v);

  for (var i = 0; i < list.length; i++) {
    final s = list[i];
    add(start, s.start);
    add(supplied, s.supplied);
    add(received, s.received);
    add(end, s.end);
    final gases = s.gases;
    for (var j = 0; j < gases.length; j++) {
      final g = gases[j].code;
      final e = s.end[g] ?? 0;
      rows.add(
        pw.TableRow(
          decoration: stripe(i),
          children: [
            cell(j == 0 ? '${i + 1}' : ''),
            cell(
              j == 0
                  ? s.company.name + (s.company.active ? '' : ' (removed)')
                  : '',
              bold: true,
              align: pw.TextAlign.left,
            ),
            cell(gasLabel(g), align: pw.TextAlign.left),
            cell('${s.start[g] ?? 0}'),
            cell(n(s.supplied[g] ?? 0), bold: true, color: PdfC.green),
            cell(n(s.received[g] ?? 0)),
            pw.Container(
              color: PdfC.balBg,
              child: cell(
                '$e',
                bold: true,
                color: e < 0 ? PdfC.red : PdfC.navy,
              ),
            ),
          ],
        ),
      );
    }
    if (gases.length > 1) {
      rows.add(
        pw.TableRow(
          decoration: stripe(i),
          children: [
            cell(''),
            cell(''),
            cell('Total', italic: true, bold: true, align: pw.TextAlign.left),
            cell('${_total(s.start)}', italic: true),
            cell(n(_total(s.supplied)), italic: true, color: PdfC.green),
            cell(n(_total(s.received)), italic: true),
            pw.Container(
              color: PdfC.balBg,
              child: cell('${_total(s.end)}', bold: true, color: PdfC.navy),
            ),
          ],
        ),
      );
    }
  }

  // All companies together, gas by gas.
  final totalGases = [
    for (final g in kGases)
      if ([start, supplied, received, end].any((m) => (m[g.code] ?? 0) != 0))
        g,
  ];
  final totals = <pw.TableRow>[
    pw.TableRow(
      repeat: true,
      decoration: pw.BoxDecoration(color: PdfC.head),
      children: [
        headCell('Gas', align: pw.TextAlign.left),
        headCell('Stock at start'),
        headCell('Supplied', color: PdfC.green),
        headCell('Empty received'),
        pw.Container(color: PdfC.balBg, child: headCell('Stock at end')),
      ],
    ),
    for (var i = 0; i < totalGases.length; i++)
      pw.TableRow(
        decoration: stripe(i),
        children: [
          cell(totalGases[i].label, bold: true, align: pw.TextAlign.left),
          cell('${start[totalGases[i].code] ?? 0}'),
          cell(
            n(supplied[totalGases[i].code] ?? 0),
            bold: true,
            color: PdfC.green,
          ),
          cell(n(received[totalGases[i].code] ?? 0)),
          pw.Container(
            color: PdfC.balBg,
            child: cell(
              '${end[totalGases[i].code] ?? 0}',
              bold: true,
              color: PdfC.navy,
            ),
          ),
        ],
      ),
    pw.TableRow(
      decoration: pw.BoxDecoration(color: PdfC.head),
      children: [
        cell('TOTAL', bold: true, align: pw.TextAlign.left),
        cell('${_total(start)}', bold: true),
        cell('${_total(supplied)}', bold: true, color: PdfC.green),
        cell('${_total(received)}', bold: true),
        cell('${_total(end)}', bold: true, color: PdfC.navy, size: 9.5),
      ],
    ),
  ];

  doc.addPage(
    pePage(
      format: a4,
      title: 'Company-wise Supply & Empty',
      detail: p.longText(),
      build: (ctx) => [
        if (list.isEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.all(8),
            child: pw.Text(
              pdfText('No company had cylinders or a supply in this period.'),
              style: pw.TextStyle(
                fontStyle: pw.FontStyle.italic,
                color: PdfC.muted,
              ),
            ),
          )
        else ...[
          pw.Table(
            border: thinBorder,
            defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
            columnWidths: const {
              0: pw.FixedColumnWidth(22),
              1: pw.FlexColumnWidth(3),
              2: pw.FixedColumnWidth(66),
              3: pw.FixedColumnWidth(50),
              4: pw.FixedColumnWidth(50),
              5: pw.FixedColumnWidth(50),
              6: pw.FixedColumnWidth(50),
            },
            children: rows,
          ),
          section('ALL COMPANIES TOGETHER'),
          pw.Table(
            border: thinBorder,
            defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
            columnWidths: const {0: pw.FlexColumnWidth(2)},
            children: totals,
          ),
        ],
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 6),
          child: pw.Text(
            pdfText(
              'Stock at the company = stock at start + cylinders supplied - empty cylinders received.',
            ),
            style: pw.TextStyle(fontSize: 7.5, color: PdfC.muted),
          ),
        ),
      ],
    ),
  );
  return finish(doc);
}
