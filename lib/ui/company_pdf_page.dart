import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/store.dart';
import '../export/companies_period_pdf.dart';
import '../logic/period.dart';
import '../models/day_data.dart';
import '../util/dates.dart';
import 'keys.dart';
import 'share.dart';
import 'theme.dart';
import 'widgets.dart';

/// What the company PDF covers.
enum CompanyPdfKind {
  /// All companies: how many cylinders each one has on one date.
  stock,

  /// One month.
  month,

  /// A business year (April - March).
  year,

  /// Any From - To dates.
  dates,

  /// Everything, from the starting stock.
  all,
}

/// Send (phone) or download (PC) a company PDF for the company and period
/// you choose: one company's statement for a month, a business year, any
/// dates or everything; or all companies - their stock on a date, or what
/// each one got and gave back in a period.
class CompanyPdfPage extends StatefulWidget {
  final AppStore store;

  /// The company chosen at the start (null = all companies).
  final String? companyId;

  /// The day being looked at (for "stock on one date").
  final String date;
  final CompanyPdfKind? kind;
  final DateTime? month;
  final DateTime? from;
  final DateTime? to;

  const CompanyPdfPage({
    super.key,
    required this.store,
    required this.date,
    this.companyId,
    this.kind,
    this.month,
    this.from,
    this.to,
  });

  @override
  State<CompanyPdfPage> createState() => _CompanyPdfPageState();
}

class _CompanyPdfPageState extends State<CompanyPdfPage> {
  late String? _companyId = widget.companyId;
  late CompanyPdfKind _kind =
      widget.kind ??
      (widget.companyId == null ? CompanyPdfKind.stock : CompanyPdfKind.month);
  late DateTime _day = parseDayKey(widget.date);
  late DateTime _month = widget.month == null
      ? DateTime(today().year, today().month)
      : DateTime(widget.month!.year, widget.month!.month);
  late int _fy = businessYearOfDate(today());
  late DateTime _from = widget.from ?? DateTime(today().year, today().month);
  late DateTime _to = widget.to ?? today();
  bool _busy = false;

  AppStore get store => widget.store;
  NamedItem? get _company =>
      _companyId == null ? null : store.company(_companyId!);
  bool get _one => _company != null;

  Period get _period => switch (_kind) {
    CompanyPdfKind.month => Period.month(_month),
    CompanyPdfKind.year => Period.businessYear(_fy),
    CompanyPdfKind.dates => Period.dates(_from, _to),
    CompanyPdfKind.all || CompanyPdfKind.stock => Period.all,
  };

  void _setKind(CompanyPdfKind k) {
    if (k == CompanyPdfKind.stock && _one) return;
    setState(() => _kind = k);
  }

  Future<void> _chooseCompany() async {
    final r = await askCompany(context, store, date: widget.date);
    if (r == null || !mounted) return;
    setState(() {
      _companyId = r.isEmpty ? null : r;
      // One company has no "stock on one date": its statement is shown
      // for a month instead.
      if (_one && _kind == CompanyPdfKind.stock) _kind = CompanyPdfKind.month;
    });
  }

  Future<void> _send() async {
    if (_busy) return;
    setState(() => _busy = true);
    final c = _company;
    final p = _period;
    if (c != null) {
      await sendCompanyStatement(
        context,
        store,
        c.id,
        from: p.from,
        to: p.to,
        label: p.label,
      );
    } else if (_kind == CompanyPdfKind.stock) {
      await sendCompanySummary(context, store, dayKey(_day));
    } else {
      await sendCompaniesPeriod(context, store, p);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _pickDate(bool from) async {
    // PC: type the date (keyboard); phone: pick it on a calendar.
    final d = isWide(context)
        ? await askTypedDate(
            context,
            current: from ? _from : _to,
            title: from ? 'From date' : 'To date',
          )
        : await pickDay(
            context,
            selected: from ? _from : _to,
            first: from ? null : _from,
            title: from ? 'From date' : 'To date',
            hasData: (d) => store.hasData(dayKey(d)),
          );
    if (d == null || !mounted) return;
    setState(() {
      _kind = CompanyPdfKind.dates;
      if (from) {
        _from = d;
        if (_to.isBefore(_from)) _to = _from;
      } else {
        _to = d;
        if (_to.isBefore(_from)) _from = _to;
      }
    });
  }

  Future<void> _pickStockDay() async {
    final d = isWide(context)
        ? await askTypedDate(context, current: _day, title: 'Stock on date')
        : await pickDay(
            context,
            selected: _day,
            title: 'Stock on date',
            hasData: (d) => store.hasData(dayKey(d)),
          );
    if (d != null && mounted) setState(() => _day = d);
  }

  bool get _canNext {
    final now = today();
    return switch (_kind) {
      CompanyPdfKind.month => !DateTime(
        _month.year,
        _month.month + 1,
      ).isAfter(now),
      CompanyPdfKind.year => _fy < businessYearOfDate(now),
      CompanyPdfKind.stock => _day.isBefore(now),
      _ => false,
    };
  }

  void _prev() => setState(() {
    switch (_kind) {
      case CompanyPdfKind.month:
        _month = DateTime(_month.year, _month.month - 1);
      case CompanyPdfKind.year:
        _fy--;
      case CompanyPdfKind.stock:
        _day = DateTime(_day.year, _day.month, _day.day - 1);
      default:
    }
  });

  void _next() {
    if (!_canNext) return;
    setState(() {
      switch (_kind) {
        case CompanyPdfKind.month:
          _month = DateTime(_month.year, _month.month + 1);
        case CompanyPdfKind.year:
          _fy++;
        case CompanyPdfKind.stock:
          _day = DateTime(_day.year, _day.month, _day.day + 1);
        default:
      }
    });
  }

  /// Keyboard: C company, S / M / Y / D / A choose, ← → before / after,
  /// F / T type the dates, Enter makes the PDF.
  KeyEventResult _onKey(KeyEvent e) {
    if (!isPress(e) || typingInTextField() || ctrlDown || altDown) {
      return KeyEventResult.ignored;
    }
    if (!onTopPage(context)) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowLeft) {
      _prev();
    } else if (k == LogicalKeyboardKey.arrowRight) {
      _next();
    } else if (e is KeyDownEvent &&
        (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter)) {
      _send();
    } else if (e is KeyDownEvent && letterOf(e) != null) {
      switch (letterOf(e)) {
        case 'c':
          _chooseCompany();
        case 's':
          if (_one) return KeyEventResult.ignored;
          _setKind(CompanyPdfKind.stock);
        case 'm':
          _setKind(CompanyPdfKind.month);
        case 'y':
          _setKind(CompanyPdfKind.year);
        case 'd':
          _setKind(CompanyPdfKind.dates);
        case 'a':
          _setKind(CompanyPdfKind.all);
        case 'f':
          _pickDate(true);
        case 't':
          _pickDate(false);
        default:
          return KeyEventResult.ignored;
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final c = _company;
        final wide = isWide(context);
        return EscBack(
          autofocus: false,
          child: Focus(
            autofocus: true,
            onKeyEvent: (n, e) => _onKey(e),
            child: Scaffold(
              appBar: AppBar(title: const Text('Company PDF')),
              bottomNavigationBar: wide
                  ? KeyHints([
                      ('C', 'Change company'),
                      if (!_one) ('S', 'Stock on one date'),
                      ('M', 'One month'),
                      ('Y', 'Business year'),
                      ('D', 'Choose dates'),
                      ('A', 'All dates'),
                      ('← →', 'Before / after'),
                      ('F / T', 'From / To date'),
                      ('Enter', 'Make PDF'),
                      ('Esc', 'Back'),
                    ])
                  : null,
              body: PageWidth(
                max: 720,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    _companyBox(c),
                    const SizedBox(height: 16),
                    if (!_one) ...[
                      _option(
                        CompanyPdfKind.stock,
                        Icons.inventory_2_outlined,
                        'Stock on one date',
                        'How many cylinders every company has',
                      ),
                      if (_kind == CompanyPdfKind.stock)
                        _stepper(
                          fmtLong(_day),
                          onPrev: _prev,
                          onNext: _canNext ? _next : null,
                          onTapLabel: _pickStockDay,
                        ),
                      const SizedBox(height: 10),
                    ],
                    _option(
                      CompanyPdfKind.month,
                      Icons.calendar_view_month,
                      'One month',
                      _one
                          ? 'Every supply and empty received, with the stock after each'
                          : 'Supplied, empty received and stock of every company',
                    ),
                    if (_kind == CompanyPdfKind.month)
                      _stepper(
                        _period.label,
                        onPrev: _prev,
                        onNext: _canNext ? _next : null,
                      ),
                    const SizedBox(height: 10),
                    _option(
                      CompanyPdfKind.year,
                      Icons.date_range,
                      'Business year (April - March)',
                      'The whole year in one PDF',
                    ),
                    if (_kind == CompanyPdfKind.year)
                      _stepper(
                        _period.label,
                        onPrev: _prev,
                        onNext: _canNext ? _next : null,
                      ),
                    const SizedBox(height: 10),
                    _option(
                      CompanyPdfKind.dates,
                      Icons.edit_calendar,
                      'Choose dates',
                      'Any From and To date',
                    ),
                    if (_kind == CompanyPdfKind.dates) ...[
                      const SizedBox(height: 8),
                      _dateBox(
                        'FROM',
                        _from,
                        () => _pickDate(true),
                        const Key('pdfFromDate'),
                      ),
                      const SizedBox(height: 8),
                      _dateBox(
                        'TO',
                        _to,
                        () => _pickDate(false),
                        const Key('pdfToDate'),
                      ),
                    ],
                    const SizedBox(height: 10),
                    _option(
                      CompanyPdfKind.all,
                      Icons.all_inclusive,
                      'All dates',
                      _one
                          ? 'The whole statement, from the starting stock'
                          : 'Everything from the start, for every company',
                    ),
                    const SizedBox(height: 16),
                    _summary(c),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      key: const Key('sendCompanyPdf'),
                      onPressed: _busy ? null : _send,
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.full,
                        minimumSize: const Size.fromHeight(58),
                      ),
                      icon: _busy
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 3,
                                color: Colors.white,
                              ),
                            )
                          : Icon(shareIcon),
                      label: Text(
                        wide ? 'Download PDF  (Enter)' : 'Send PDF',
                        style: const TextStyle(fontSize: 19),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _companyBox(NamedItem? c) => Material(
    color: AppColors.emptyBg,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: const BorderSide(color: AppColors.navy, width: 1.5),
    ),
    child: InkWell(
      key: const Key('pdfCompany'),
      borderRadius: BorderRadius.circular(12),
      onTap: _chooseCompany,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            const Icon(Icons.business, color: AppColors.navy, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'COMPANY',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                      color: AppColors.muted,
                    ),
                  ),
                  Text(
                    c?.name ?? 'All companies',
                    key: const Key('pdfCompanyName'),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ),
            Text(
              isWide(context) ? 'Change (C)' : 'Change',
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                color: AppColors.navy,
              ),
            ),
            const Icon(Icons.arrow_drop_down, color: AppColors.navy),
          ],
        ),
      ),
    ),
  );

  /// What the PDF will hold, before making it.
  Widget _summary(NamedItem? c) {
    final String text;
    var empty = false;
    if (c != null) {
      final p = _period;
      final led = store.ledger(c.id, from: p.from, to: p.to);
      int sum(Map<String, int> m) => m.values.fold(0, (a, b) => a + b);
      final head = '${c.name}  -  ${p.longText()}';
      if (led.lines.isEmpty) {
        empty = true;
        text =
            '$head\nNo supply or empty received in this period. The PDF '
            'shows their stock: ${plural(led.totalEnd, 'cylinder', 'cylinders')}.';
      } else {
        text =
            '$head\n${plural(led.lines.length, 'entry', 'entries')}:  '
            'supplied ${sum(led.supplied)},  empty received ${sum(led.received)},  '
            'stock at the end ${led.totalEnd}';
      }
    } else if (_kind == CompanyPdfKind.stock) {
      final bal = store.balancesOn(dayKey(_day));
      final withStock = bal.values.where((b) => b.isNotEmpty).length;
      final total = bal.values.fold(
        0,
        (a, b) => a + b.values.fold(0, (x, y) => x + y),
      );
      text =
          'All companies  -  stock on ${fmtLong(_day)}\n'
          '${plural(withStock, 'company has', 'companies have')} '
          '${plural(total, 'cylinder', 'cylinders')} in all';
    } else {
      final p = _period;
      final sums = companyPeriodSums(store, p);
      int add(Iterable<Map<String, int>> ms) =>
          ms.fold(0, (a, m) => a + m.values.fold(0, (x, y) => x + y));
      final supplied = add(sums.map((s) => s.supplied));
      final received = add(sums.map((s) => s.received));
      empty = supplied == 0 && received == 0;
      text =
          'All companies  -  ${p.longText()}\n'
          '${plural(sums.length, 'company', 'companies')}:  supplied $supplied,  '
          'empty received $received';
    }
    return Card(
      key: const Key('pdfSummary'),
      color: empty ? AppColors.amberBg : AppColors.fullBg,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Text(
          text,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  Widget _option(CompanyPdfKind k, IconData icon, String title, String sub) {
    final on = _kind == k;
    return Material(
      color: on ? AppColors.emptyBg : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: on ? AppColors.navy : AppColors.line,
          width: on ? 2 : 1,
        ),
      ),
      child: InkWell(
        key: Key('pdfOption_${k.name}'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => _setKind(k),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(
                on ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                color: on ? AppColors.navy : AppColors.muted,
              ),
              const SizedBox(width: 10),
              Icon(icon, color: AppColors.navy),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      sub,
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stepper(
    String label, {
    required VoidCallback onPrev,
    VoidCallback? onNext,
    VoidCallback? onTapLabel,
  }) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      children: [
        IconButton.filledTonal(
          key: const Key('pdfPrev'),
          tooltip: 'Before',
          onPressed: onPrev,
          icon: const Icon(Icons.chevron_left),
        ),
        Expanded(
          child: InkWell(
            onTap: onTapLabel,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                label,
                key: const Key('pdfPeriodLabel'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
        IconButton.filledTonal(
          key: const Key('pdfNext'),
          tooltip: 'After',
          onPressed: onNext,
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    ),
  );

  Widget _dateBox(String label, DateTime d, VoidCallback onTap, Key key) =>
      Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: AppColors.line),
        ),
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                SizedBox(
                  width: 56,
                  child: Text(
                    label,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      color: AppColors.muted,
                    ),
                  ),
                ),
                const Icon(Icons.calendar_month, color: AppColors.navy),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    fmtLong(d),
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const Icon(Icons.edit_calendar, color: AppColors.muted),
              ],
            ),
          ),
        ),
      );
}

/// Choose a company (or all companies): type to find it, ↑ ↓ to move,
/// Enter to choose, Esc to cancel. Returns its id, '' for all companies,
/// or null when cancelled.
Future<String?> askCompany(
  BuildContext context,
  AppStore store, {
  required String date,
}) => showDialog<String>(
  context: context,
  builder: (_) => _CompanyChooser(store: store, date: date),
);

class _CompanyChooser extends StatefulWidget {
  final AppStore store;
  final String date;
  const _CompanyChooser({required this.store, required this.date});

  @override
  State<_CompanyChooser> createState() => _CompanyChooserState();
}

class _CompanyChooserState extends State<_CompanyChooser> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  int _hi = 0;
  static const double _row = 46;

  /// null = "All companies".
  late final Map<String, Map<String, int>> _bal = widget.store.balancesOn(
    widget.date,
  );

  @override
  void dispose() {
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<NamedItem?> get _options {
    final q = _text.text.trim().toLowerCase();
    final list = [
      for (final c in widget.store.companies)
        if ((c.active || (_bal[c.id]?.isNotEmpty ?? false)) &&
            (q.isEmpty || c.name.toLowerCase().contains(q)))
          c,
    ]..sort((a, b) {
        if (q.isNotEmpty) {
          final sa = a.name.toLowerCase().startsWith(q),
              sb = b.name.toLowerCase().startsWith(q);
          if (sa != sb) return sa ? -1 : 1;
        }
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return [if (q.isEmpty || 'all companies'.contains(q)) null, ...list];
  }

  void _pick(NamedItem? c) => Navigator.pop(context, c?.id ?? '');

  void _move(int by, int count) {
    if (count == 0) return;
    setState(() => _hi = (_hi + by).clamp(0, count - 1));
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    final top = _hi * _row, bottom = top + _row;
    var to = p.pixels;
    if (top < to) {
      to = top;
    } else if (bottom > to + p.viewportDimension) {
      to = bottom - p.viewportDimension;
    }
    _scroll.jumpTo(to.clamp(p.minScrollExtent, p.maxScrollExtent));
  }

  @override
  Widget build(BuildContext context) {
    final opts = _options;
    if (_hi >= opts.length) _hi = opts.isEmpty ? 0 : opts.length - 1;
    return AlertDialog(
      title: const Text('Choose company'),
      contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      content: SizedBox(
        width: 440,
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Focus(
              skipTraversal: true,
              canRequestFocus: false,
              onKeyEvent: (n, e) {
                if (!isPress(e)) return KeyEventResult.ignored;
                final k = e.logicalKey;
                if (k == LogicalKeyboardKey.arrowDown) {
                  _move(1, opts.length);
                } else if (k == LogicalKeyboardKey.arrowUp) {
                  _move(-1, opts.length);
                } else if (k == LogicalKeyboardKey.pageDown) {
                  _move(6, opts.length);
                } else if (k == LogicalKeyboardKey.pageUp) {
                  _move(-6, opts.length);
                } else {
                  return KeyEventResult.ignored;
                }
                return KeyEventResult.handled;
              },
              child: TextField(
                key: const Key('companyChoiceSearch'),
                controller: _text,
                autofocus: true,
                style: const TextStyle(fontSize: 18),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Type company name',
                ),
                onChanged: (_) => setState(() => _hi = 0),
                onSubmitted: (_) {
                  if (opts.isNotEmpty) _pick(opts[_hi]);
                },
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: opts.isEmpty
                  ? const Center(
                      child: Text(
                        'No company found',
                        style: TextStyle(color: AppColors.muted, fontSize: 16),
                      ),
                    )
                  : ListView.builder(
                      controller: _scroll,
                      itemExtent: _row,
                      itemCount: opts.length,
                      itemBuilder: (context, i) {
                        final c = opts[i];
                        final on = i == _hi;
                        return Material(
                          color: on ? kSelectBg : Colors.transparent,
                          child: InkWell(
                            key: Key('companyChoice_${c?.id ?? 'all'}'),
                            onTap: () => _pick(c),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              alignment: Alignment.centerLeft,
                              decoration: BoxDecoration(
                                border: Border(
                                  left: BorderSide(
                                    color: on
                                        ? kSelectLine
                                        : Colors.transparent,
                                    width: 4,
                                  ),
                                ),
                              ),
                              child: Text(
                                c == null
                                    ? 'All companies'
                                    : c.name + (c.active ? '' : ' (removed)'),
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: c == null
                                      ? FontWeight.w900
                                      : FontWeight.w700,
                                  color: c == null
                                      ? AppColors.navy
                                      : Colors.black87,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel (Esc)'),
        ),
      ],
    );
  }
}
