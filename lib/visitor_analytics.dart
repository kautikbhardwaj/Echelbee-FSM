import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

class WebsiteVisitDashboard extends StatefulWidget {
  const WebsiteVisitDashboard({super.key, required this.administratorUid});

  final String administratorUid;

  @override
  State<WebsiteVisitDashboard> createState() => _WebsiteVisitDashboardState();
}

class _WebsiteVisitDashboardState extends State<WebsiteVisitDashboard> {
  static const int _pageSize = 100;
  final TextEditingController _searchController = TextEditingController();
  late Future<Map<String, dynamic>> _data;
  DateTimeRange? _range;
  String _search = '';
  int _page = 0;
  DateTime? _lastRefresh;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    _data = _load();
    _refreshTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted)
        setState(() {
          _data = _load();
        });
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>> _load() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.uid != widget.administratorUid) {
      throw StateError('Sign in again with an active Admin account.');
    }
    final token = await user.getIdToken();
    if (token == null || token.isEmpty) {
      throw StateError('The Admin session could not be verified.');
    }
    final query = <String, String>{
      'action': 'data',
      'limit': '$_pageSize',
      'offset': '${_page * _pageSize}',
      '_fresh': DateTime.now().microsecondsSinceEpoch.toString(),
    };
    if (_range != null) {
      query['from'] = _dateKey(_range!.start);
      query['to'] = _dateKey(_range!.end);
    }
    if (_search.isNotEmpty) query['search'] = _search;
    final endpoint = Uri.base
        .resolve('../admin_api.php')
        .replace(queryParameters: query);
    final response = await http
        .get(
          endpoint,
          headers: {
            'Authorization': 'Bearer $token',
            'Accept': 'application/json',
          },
        )
        .timeout(const Duration(seconds: 25));
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw StateError(
        'The website analytics service returned unreadable data.',
      );
    }
    final result = Map<String, dynamic>.from(decoded);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        (result['error'] ??
                result['message'] ??
                'Visitor data could not be loaded.')
            .toString(),
      );
    }
    _lastRefresh = DateTime.now();
    return result;
  }

  Future<void> _refresh() async {
    final request = _load();
    setState(() {
      _data = request;
    });
    await request;
  }

  void _applyFilters() {
    setState(() {
      _search = _searchController.text.trim();
      _page = 0;
      _data = _load();
    });
  }

  Future<void> _chooseRange() async {
    final now = DateTime.now();
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year, now.month, now.day),
      initialDateRange: _range,
      helpText: 'Filter visitor records by date',
    );
    if (selected == null || !mounted) return;
    setState(() {
      _range = selected;
      _page = 0;
      _data = _load();
    });
  }

  void _clearFilters() {
    _searchController.clear();
    setState(() {
      _range = null;
      _search = '';
      _page = 0;
      _data = _load();
    });
  }

  void _changePage(int value) {
    setState(() {
      _page = value;
      _data = _load();
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
    future: _data,
    builder: (context, snapshot) {
      final data = snapshot.data;
      return RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 28),
          children: [
            _header(context),
            const SizedBox(height: 12),
            if (snapshot.hasError)
              _panel(
                context,
                'Visitor data is unavailable',
                Text(snapshot.error.toString().replaceFirst('Bad state: ', '')),
              )
            else if (data == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 36),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              _metrics(context, _visitMap(data['stats'])),
              const SizedBox(height: 12),
              _charts(
                context,
                _visitRows(data['daily']),
                _visitRows(data['hourly']),
              ),
              const SizedBox(height: 12),
              _breakdowns(
                context,
                _visitRows(data['top_countries']),
                _visitRows(data['top_pages']),
                _visitRows(data['devices']),
              ),
              const SizedBox(height: 12),
              _visitorRecords(context, data),
            ],
          ],
        ),
      );
    },
  );

  Widget _header(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [scheme.primaryContainer, scheme.surfaceContainerHighest],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final title = Row(
            children: [
              CircleAvatar(
                backgroundColor: scheme.primary,
                child: Icon(Icons.public_rounded, color: scheme.onPrimary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'WEBSITE ANALYTICS',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: scheme.primary,
                        letterSpacing: 1.05,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      'Website visits',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      _lastRefresh == null
                          ? 'Visitor traffic and page activity'
                          : 'Updated ${TimeOfDay.fromDateTime(_lastRefresh!).format(context)} · refreshes every minute',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          );
          final actions = Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _chooseRange,
                icon: const Icon(Icons.date_range_rounded),
                label: Text(
                  _range == null
                      ? 'Date range'
                      : '${_dateLabel(_range!.start)} – ${_dateLabel(_range!.end)}',
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: _refresh,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Refresh'),
              ),
            ],
          );
          return box.maxWidth < 760
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [title, const SizedBox(height: 12), actions],
                )
              : Row(
                  children: [
                    Expanded(child: title),
                    const SizedBox(width: 12),
                    actions,
                  ],
                );
        },
      ),
    );
  }

  Widget _metrics(BuildContext context, Map<String, dynamic> stats) {
    final items = <(String, String, IconData)>[
      (
        'Total visits',
        _visitFormat(stats['total_visits']),
        Icons.visibility_outlined,
      ),
      (
        'Unique visitors',
        _visitFormat(stats['unique_ips']),
        Icons.person_search_outlined,
      ),
      ('Countries', _visitFormat(stats['countries']), Icons.flag_outlined),
      ('Today', _visitFormat(stats['today']), Icons.today_outlined),
      (
        'Last 7 days',
        _visitFormat(stats['last_7d']),
        Icons.date_range_outlined,
      ),
      (
        'Last 30 days',
        _visitFormat(stats['last_30d']),
        Icons.calendar_month_outlined,
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth > 1120
            ? 6
            : box.maxWidth > 650
            ? 3
            : 2;
        const gap = 8.0;
        final width = (box.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: items
              .map(
                (item) => SizedBox(
                  width: width,
                  child: Card(
                    child: ListTile(
                      leading: Icon(
                        item.$3,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      title: Text(
                        item.$2,
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      subtitle: Text(item.$1),
                    ),
                  ),
                ),
              )
              .toList(),
        );
      },
    );
  }

  Widget _charts(
    BuildContext context,
    List<Map<String, dynamic>> daily,
    List<Map<String, dynamic>> hourly,
  ) => LayoutBuilder(
    builder: (context, box) {
      final dailyPanel = _panel(
        context,
        'Daily visits · last 30 days',
        SizedBox(height: 175, child: _barChart(daily, 'date', 'visits')),
      );
      final hourlyPanel = _panel(
        context,
        'Today by hour',
        Column(
          children: [
            SizedBox(
              height: 145,
              child: _barChart(hourly, 'hour', 'visits', hourly: true),
            ),
            const Text('00:00                                  23:00'),
          ],
        ),
      );
      if (box.maxWidth < 850) {
        return Column(
          children: [dailyPanel, const SizedBox(height: 10), hourlyPanel],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: dailyPanel),
          const SizedBox(width: 10),
          Expanded(child: hourlyPanel),
        ],
      );
    },
  );

  Widget _barChart(
    List<Map<String, dynamic>> rows,
    String labelKey,
    String valueKey, {
    bool hourly = false,
  }) {
    if (rows.isEmpty) {
      return const Center(child: Text('No visitor data in this period.'));
    }
    final visible = hourly && rows.length < 24
        ? List<Map<String, dynamic>>.generate(24, (index) {
            final found = rows.where(
              (row) => _visitInt(row[labelKey]) == index,
            );
            return found.isEmpty
                ? <String, dynamic>{labelKey: index, valueKey: 0}
                : found.first;
          })
        : rows;
    final maxValue = visible.fold<int>(
      0,
      (current, row) => current > _visitInt(row[valueKey])
          ? current
          : _visitInt(row[valueKey]),
    );
    final interval = visible.length > 20
        ? 5
        : visible.length > 12
        ? 3
        : 1;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (var index = 0; index < visible.length; index++)
          Expanded(
            child: Tooltip(
              message:
                  '${hourly ? _visitInt(visible[index][labelKey]).toString().padLeft(2, '0') + ':00' : visible[index][labelKey]} · ${_visitFormat(visible[index][valueKey])} visits',
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1.5),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          width: double.infinity,
                          height: maxValue == 0
                              ? 2
                              : (_visitInt(visible[index][valueKey]) /
                                        maxValue *
                                        112)
                                    .clamp(3.0, 112.0)
                                    .toDouble(),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.primary,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(4),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    SizedBox(
                      height: 15,
                      child: index % interval == 0
                          ? Text(
                              hourly
                                  ? _visitInt(visible[index][labelKey])
                                        .toString()
                                        .padLeft(2, '0')
                                  : _dateAxis(visible[index][labelKey]),
                              style: Theme.of(context).textTheme.labelSmall,
                              maxLines: 1,
                              overflow: TextOverflow.clip,
                            )
                          : null,
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _breakdowns(
    BuildContext context,
    List<Map<String, dynamic>> countries,
    List<Map<String, dynamic>> pages,
    List<Map<String, dynamic>> devices,
  ) => LayoutBuilder(
    builder: (context, box) {
      final panels = [
        _breakdownPanel(
          context,
          'Top countries',
          countries,
          'country',
          'visits',
        ),
        _breakdownPanel(context, 'Top pages', pages, 'page', 'visits'),
        _breakdownPanel(context, 'Devices', devices, 'device', 'count'),
      ];
      if (box.maxWidth < 850) {
        return Column(
          children: [
            panels[0],
            const SizedBox(height: 10),
            panels[1],
            const SizedBox(height: 10),
            panels[2],
          ],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < panels.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(child: panels[i]),
          ],
        ],
      );
    },
  );

  Widget _breakdownPanel(
    BuildContext context,
    String title,
    List<Map<String, dynamic>> rows,
    String labelKey,
    String countKey,
  ) {
    final maxValue = rows.fold<int>(
      0,
      (current, row) => current > _visitInt(row[countKey])
          ? current
          : _visitInt(row[countKey]),
    );
    return _panel(
      context,
      title,
      rows.isEmpty
          ? const Text('No data yet.')
          : Column(
              children: rows.take(8).map((row) {
                final value = _visitInt(row[countKey]);
                final name = (row[labelKey] ?? 'Unknown').toString();
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(_visitFormat(value)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      LinearProgressIndicator(
                        value: maxValue == 0 ? 0 : value / maxValue,
                        minHeight: 5,
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
    );
  }

  Widget _visitorRecords(BuildContext context, Map<String, dynamic> data) {
    final rows = _visitRows(data['logs']);
    final total = _visitInt(data['total_rows']);
    final totalPages = (total / _pageSize).ceil();
    return _panel(
      context,
      'Visitor records · ${_visitFormat(total)}',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Search by IP, city, page, browser or operating system. Anonymous consent-based visits are labelled Anonymous.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, box) {
              final search = SizedBox(
                width: box.maxWidth > 640 ? 390 : box.maxWidth,
                child: TextField(
                  controller: _searchController,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _applyFilters(),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: 'Search visitor records',
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              );
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  search,
                  FilledButton.tonalIcon(
                    onPressed: _applyFilters,
                    icon: const Icon(Icons.filter_alt_outlined),
                    label: const Text('Apply'),
                  ),
                  if (_range != null || _search.isNotEmpty)
                    TextButton.icon(
                      onPressed: _clearFilters,
                      icon: const Icon(Icons.clear_rounded),
                      label: const Text('Clear filters'),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          if (rows.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text('No visitor records match these filters.'),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, box) => box.maxWidth < 780
                  ? Column(
                      children: rows
                          .map((row) => _visitCard(context, row))
                          .toList(),
                    )
                  : _visitTable(rows),
            ),
          if (totalPages > 1) ...[
            const Divider(height: 24),
            Row(
              children: [
                Text(
                  '${_page * _pageSize + 1}–${(_page + 1) * _pageSize > total ? total : (_page + 1) * _pageSize} of ${_visitFormat(total)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Previous page',
                  onPressed: _page > 0 ? () => _changePage(_page - 1) : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Text('${_page + 1} / $totalPages'),
                IconButton(
                  tooltip: 'Next page',
                  onPressed: _page + 1 < totalPages
                      ? () => _changePage(_page + 1)
                      : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _visitTable(List<Map<String, dynamic>> rows) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: DataTable(
      columns: const [
        DataColumn(label: Text('Visitor')),
        DataColumn(label: Text('Country')),
        DataColumn(label: Text('City / region')),
        DataColumn(label: Text('ISP')),
        DataColumn(label: Text('Device')),
        DataColumn(label: Text('Browser / OS')),
        DataColumn(label: Text('Page')),
        DataColumn(label: Text('Referrer')),
        DataColumn(label: Text('Visited')),
      ],
      rows: rows.map((row) {
        final ip = (row['ip'] ?? '').toString();
        final city = [row['city'], row['region']]
            .where((value) => value != null && value.toString().isNotEmpty)
            .join(', ');
        return DataRow(
          cells: [
            DataCell(
              Text(
                ip.startsWith('anon:') ? 'Anonymous' : (ip.isEmpty ? '—' : ip),
              ),
            ),
            DataCell(Text((row['country'] ?? '—').toString())),
            DataCell(Text(city.isEmpty ? '—' : city)),
            DataCell(Text((row['isp'] ?? '—').toString())),
            DataCell(Text((row['device'] ?? '—').toString())),
            DataCell(Text('${row['browser'] ?? '—'} / ${row['os'] ?? '—'}')),
            DataCell(
              SizedBox(
                width: 180,
                child: Text(
                  (row['page'] ?? '—').toString(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            DataCell(
              SizedBox(
                width: 160,
                child: Text(
                  (row['referrer'] ?? '—').toString(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            DataCell(Text(_visitTime(row['visited_at']))),
          ],
        );
      }).toList(),
    ),
  );

  Widget _visitCard(BuildContext context, Map<String, dynamic> row) {
    final ip = (row['ip'] ?? '').toString();
    final city = [
      row['city'],
      row['region'],
    ].where((value) => value != null && value.toString().isNotEmpty).join(', ');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: const CircleAvatar(child: Icon(Icons.language_rounded)),
        title: Text(
          (row['page'] ?? '/').toString(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${ip.startsWith('anon:') ? 'Anonymous' : (ip.isEmpty ? 'Visitor' : ip)} · ${city.isEmpty ? (row['country'] ?? 'Location unavailable') : city} · ${row['device'] ?? 'Device unknown'}\n${row['browser'] ?? 'Browser unknown'} · ${row['os'] ?? 'OS unknown'} · ${_visitTime(row['visited_at'])}',
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        isThreeLine: true,
      ),
    );
  }

  Widget _panel(BuildContext context, String title, Widget child) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    ),
  );
}

Map<String, dynamic> _visitMap(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

List<Map<String, dynamic>> _visitRows(dynamic value) => value is List
    ? value
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList()
    : <Map<String, dynamic>>[];

int _visitInt(dynamic value) => int.tryParse(value?.toString() ?? '') ?? 0;

String _visitFormat(dynamic value) =>
    _visitInt(value)
        .toString()
        .replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (match) => ',');

String _dateKey(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

String _dateLabel(DateTime value) =>
    '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year}';

String _dateAxis(dynamic value) {
  final raw = value?.toString() ?? '';
  return raw.length >= 10 ? raw.substring(5, 10) : raw;
}

String _visitTime(dynamic value) {
  final raw = value?.toString() ?? '';
  if (raw.isEmpty) return '—';
  final parsed = DateTime.tryParse(
    raw.contains('T') ? raw : raw.replaceFirst(' ', 'T'),
  );
  if (parsed == null) return raw;
  final local = parsed.isUtc ? parsed.toLocal() : parsed;
  return '${_dateLabel(local)} ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}
