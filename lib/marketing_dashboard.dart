import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'primary_data_store.dart';
import 'visitor_analytics.dart';

class MarketingDashboardPage extends StatefulWidget {
  const MarketingDashboardPage({
    super.key,
    required this.administratorUid,
    required this.onOpenGrowthAgent,
  });
  final String administratorUid;
  final VoidCallback onOpenGrowthAgent;
  @override
  State<MarketingDashboardPage> createState() => _MarketingDashboardPageState();
}

class _MarketingDashboardPageState extends State<MarketingDashboardPage> {
  late Future<Map<String, dynamic>> _data;
  String _period = '30 days';
  String _section = 'overview';

  @override
  void initState() {
    super.initState();
    _data = _load();
  }

  Future<Map<String, dynamic>> _load() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.uid != widget.administratorUid)
      throw StateError('Sign in again with an active Admin account.');
    final token = await user.getIdToken();
    if (token == null || token.isEmpty)
      throw StateError('The Admin session could not be verified.');
    final endpoint = Uri.base
        .resolve('../admin_api.php')
        .replace(
          queryParameters: {
            'action': 'marketing',
            '_fresh': DateTime.now().microsecondsSinceEpoch.toString(),
          },
        );
    final response = await http
        .get(
          endpoint,
          headers: {
            'Authorization': 'Bearer ' + token,
            'Accept': 'application/json',
          },
        )
        .timeout(const Duration(seconds: 30));
    final decoded = jsonDecode(response.body);
    if (decoded is! Map)
      throw StateError('The marketing service returned unreadable data.');
    final data = Map<String, dynamic>.from(decoded);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        (data['error'] ??
                data['message'] ??
                'Marketing data could not be loaded.')
            .toString(),
      );
    }
    return data;
  }

  void _refresh() => setState(() {
    _data = _load();
  });

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
        child: Align(
          alignment: Alignment.centerLeft,
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: 'overview',
                icon: Icon(Icons.insights_outlined),
                label: Text('Marketing overview'),
              ),
              ButtonSegment(
                value: 'visitors',
                icon: Icon(Icons.public_rounded),
                label: Text('Website visits'),
              ),
            ],
            selected: {_section},
            onSelectionChanged: (selection) =>
                setState(() => _section = selection.first),
          ),
        ),
      ),
      Expanded(
        child: _section == 'overview'
            ? _overview(context)
            : WebsiteVisitDashboard(administratorUid: widget.administratorUid),
      ),
    ],
  );

  Widget _overview(BuildContext context) => RefreshIndicator(
    onRefresh: () async {
      _refresh();
      await _data;
    },
    child: FutureBuilder<Map<String, dynamic>>(
      future: _data,
      builder: (context, snapshot) {
        if (!snapshot.hasData && !snapshot.hasError)
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              _header(context),
              const SizedBox(height: 24),
              const LinearProgressIndicator(),
            ],
          );
        if (snapshot.hasError)
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              _header(context),
              const SizedBox(height: 16),
              _panel(
                context,
                'Marketing data is unavailable',
                Text(snapshot.error.toString().replaceFirst('Bad state: ', '')),
              ),
            ],
          );
        final data = snapshot.data!;
        final daily = _rows(data['daily']);
        final monthly = _rows(data['monthly']);
        final visits30d = _sum(daily, 'visits');
        final leads30d = _sum(daily, 'leads');
        final rows = _period == '30 days' ? daily : monthly;
        final visits = _sum(rows, 'visits');
        final leads = _sum(rows, 'leads');
        final actions = _sum(rows, 'actions');
        final rate = visits == 0 ? 0.0 : leads * 100 / visits;
        final overview = _map(data['overview']);
        final month = _map(overview['month']);
        final today = _map(overview['today']);
        final geo = _map(data['geo']);
        final sources = _rows(data['sources']);
        final pages = _rows(data['landing_pages']);
        final cities = _rows(geo['topCities']);
        return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 28),
          children: [
            _header(context),
            const SizedBox(height: 14),
            Row(
              children: [
                Text(
                  'Reporting period',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const Spacer(),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: '30 days', label: Text('30 days')),
                    ButtonSegment(value: '12 months', label: Text('12 months')),
                  ],
                  selected: {_period},
                  onSelectionChanged: (value) =>
                      setState(() => _period = value.first),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 18,
              runSpacing: 4,
              children: [
                Text(
                  'Last consented pageview · ${_timestamp(data['lastConsentPageView'])}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Text(
                  'Last measured action · ${_timestamp(data['lastMarketingEvent'])}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, box) {
                final columns = box.maxWidth > 1050
                    ? 6
                    : box.maxWidth > 650
                    ? 3
                    : 2;
                const gap = 8.0;
                final width = (box.maxWidth - gap * (columns - 1)) / columns;
                final metrics = <(String, String, IconData)>[
                  ('Consented visits', _fmt(visits), Icons.visibility_outlined),
                  (
                    'Unique visitors · current month',
                    _fmt(_num(month['visitors'])),
                    Icons.person_search_outlined,
                  ),
                  ('Enquiries', _fmt(leads), Icons.mark_email_read_outlined),
                  ('Contact actions', _fmt(actions), Icons.touch_app_outlined),
                  (
                    'Consented visits today',
                    _fmt(_num(today['visits'])),
                    Icons.today_outlined,
                  ),
                  (
                    'Enquiry rate',
                    rate.toStringAsFixed(1) + '%',
                    Icons.percent_rounded,
                  ),
                ];
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: metrics
                      .map(
                        (m) => SizedBox(
                          width: width,
                          child: Card(
                            child: ListTile(
                              leading: Icon(
                                m.$3,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                              title: Text(
                                m.$2,
                                style: Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                              subtitle: Text(m.$1),
                            ),
                          ),
                        ),
                      )
                      .toList(),
                );
              },
            ),
            if (visits30d == 0) ...[
              const SizedBox(height: 12),
              _panel(
                context,
                'Why visits can show as zero',
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'This dashboard counts only visits after a visitor allows '
                      'Analytical Cookies. Visitors who reject or skip analytics '
                      'are excluded. If you allow analytics and the visit still '
                      'does not appear, use the tracker check to see whether the '
                      'website server accepted the event.',
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () async {
                          await launchUrl(
                            Uri.parse(
                              'https://echelbee.in/?ebMarketingDebug=1',
                            ),
                            mode: LaunchMode.externalApplication,
                          );
                        },
                        icon: const Icon(Icons.monitor_heart_outlined),
                        label: const Text('Check website tracker'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            _panel(
              context,
              'Visits and enquiries',
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _period == '30 days'
                        ? 'Daily · most recent 14 days'
                        : 'Monthly · last 12 months',
                  ),
                  const SizedBox(height: 12),
                  SizedBox(height: 145, child: _barChart(context, rows)),
                  const SizedBox(height: 8),
                  const Wrap(
                    spacing: 16,
                    children: [
                      _Legend(color: Color(0xFFB85A32), text: 'Visits'),
                      _Legend(color: Color(0xFF398F7D), text: 'Enquiries'),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _strategy(context, data, geo),
            const SizedBox(height: 12),
            _googleReportingPanel(context, _map(data['googleReporting'])),
            const SizedBox(height: 12),
            _measurementConnections(context, _map(data['googleReporting'])),
            const SizedBox(height: 12),
            _searchConsoleSnapshot(context),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, box) {
                final left = _panel(
                  context,
                  'Traffic sources · 30 days',
                  sources.isEmpty
                      ? const Text('No consented source data yet.')
                      : Column(
                          children: sources
                              .take(7)
                              .map(
                                (row) => ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  leading: const Icon(Icons.link_rounded),
                                  title: Text(
                                    (row['source'] ?? 'Unknown').toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    (row['medium'] ?? '—').toString() +
                                        ' · ' +
                                        (row['campaign'] ?? '—').toString(),
                                  ),
                                  trailing: Text(
                                    _fmt(_num(row['visits'])) +
                                        ' visits\n' +
                                        _fmt(_num(row['leads'])) +
                                        ' leads',
                                    textAlign: TextAlign.end,
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                );
                final right = _panel(
                  context,
                  'Top pages and local visits',
                  Column(
                    children: [
                      ...pages
                          .take(5)
                          .map(
                            (row) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.web_outlined),
                              title: Text(
                                (row['page'] ?? '/').toString(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                _fmt(_num(row['visitors'])) + ' visitors',
                              ),
                              trailing: Text(
                                _fmt(_num(row['leads'])) + ' enquiries',
                              ),
                            ),
                          ),
                      const Divider(),
                      if (cities.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(8),
                          child: Text(
                            'City-level location is not collected by consent-based tracking. Connect Google local-search reporting to measure Jaipur visibility.',
                          ),
                        ),
                      ...cities
                          .take(5)
                          .map(
                            (row) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.place_outlined),
                              title: Text(
                                (row['city'] ?? 'Unknown').toString(),
                              ),
                              subtitle: Text((row['region'] ?? '').toString()),
                              trailing: Text(_fmt(_num(row['visits']))),
                            ),
                          ),
                    ],
                  ),
                );
                if (box.maxWidth >= 900)
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: left),
                      const SizedBox(width: 12),
                      Expanded(child: right),
                    ],
                  );
                return Column(
                  children: [left, const SizedBox(height: 12), right],
                );
              },
            ),
            const SizedBox(height: 12),
            _workLog(context, visits30d, leads30d),
            const SizedBox(height: 10),
            Text(
              (data['tracking_note'] ??
                          'Only analytics events allowed by visitor consent are included.')
                      .toString() +
                  ' Search Console snapshots are manual; Google Maps positions and AI answer citations need their own reporting evidence. None are guessed from visits.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(height: 1.4),
            ),
          ],
        );
      },
    ),
  );

  Widget _header(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [scheme.primaryContainer, scheme.surfaceContainerHighest],
        ),
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(22),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final title = Row(
            children: [
              CircleAvatar(
                backgroundColor: scheme.primary,
                child: Icon(Icons.insights_rounded, color: scheme.onPrimary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'MARKETING PERFORMANCE',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: scheme.primary,
                        letterSpacing: 1.1,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      'Reach, enquiries and growth',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      'SEO · Jaipur local visibility · AI answer discovery',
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
                onPressed: widget.onOpenGrowthAgent,
                icon: const Icon(Icons.travel_explore_rounded),
                label: const Text('Website audit'),
              ),
              FilledButton.tonalIcon(
                onPressed: _refresh,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Refresh'),
              ),
            ],
          );
          return box.maxWidth < 680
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

  Widget _strategy(
    BuildContext context,
    Map<String, dynamic> data,
    Map<String, dynamic> geo,
  ) => StreamBuilder<List<Map<String, dynamic>>>(
    stream: const PrimaryDataStore().watchQuery(
      collectionPath: 'crawlRuns',
      orderBy: 'createdAt',
      descending: true,
      limit: 40,
    ),
    builder: (context, snapshot) {
      final audits =
          snapshot.data
              ?.map((row) => Map<String, dynamic>.from(row['data'] as Map))
              .where((row) => row['runType'] == 'website_audit')
              .toList() ??
          <Map<String, dynamic>>[];
      final audit = audits.isEmpty ? null : audits.first;
      final score = audit == null ? null : _num(audit['score']);
      final auditPages = audit == null ? 0 : _num(audit['pagesScanned']);
      final auditHighIssues = audit == null ? 0 : _num(audit['highIssueCount']);
      final ai = _num(data['aiReferralVisits']);
      final localVisitsAvailable = _num(geo['locationTaggedVisits']) > 0;
      final cards = <(String, String, String, IconData)>[
        (
          'SEO · search',
          score == null
              ? 'Audit pending'
              : 'Score ' + score.toString() + ' / 100',
          score == null
              ? 'Run a website audit for a technical baseline. Record a dated Search Console snapshot to compare clicks and impressions.'
              : auditPages.toString() +
                    ' pages scanned · ' +
                    auditHighIssues.toString() +
                    ' high-priority issues.',
          Icons.search_rounded,
        ),
        (
          'GEO · Jaipur',
          localVisitsAvailable
              ? _fmt(_num(geo['jaipurVisits'])) + ' Jaipur visits'
              : 'Local visits not collected',
          localVisitsAvailable
              ? _fmt(_num(geo['rajasthanVisits'])) + ' estimated Rajasthan visits in 30 days. Approximate visitor location is not a Maps ranking.'
              : 'Consent-based tracking stores no city or state. Google local-search data is needed to measure Jaipur visibility.',
          Icons.location_on_outlined,
        ),
        (
          'AEO · AI discovery',
          _fmt(ai) + ' AI referrals',
          'Identifiable AI referrals only. This does not report citations shown inside AI answers.',
          Icons.auto_awesome_outlined,
        ),
      ];
      return LayoutBuilder(
        builder: (context, box) {
          final gap = 9.0;
          final columns = box.maxWidth >= 1000 ? 3 : 1;
          final width = columns == 1
              ? box.maxWidth
              : (box.maxWidth - 2 * gap) / 3;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: cards
                .map(
                  (item) => SizedBox(
                    width: width,
                    child: Card(
                      child: InkWell(
                        onTap: widget.onOpenGrowthAgent,
                        borderRadius: BorderRadius.circular(18),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                item.$4,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                item.$1,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                              Text(
                                item.$2,
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                              const SizedBox(height: 5),
                              Text(
                                item.$3,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                )
                .toList(),
          );
        },
      );
    },
  );

  Widget _searchConsoleSnapshot(BuildContext context) => _panel(
    context,
    'Search Console snapshots · manual archive',
    StreamBuilder<List<Map<String, dynamic>>>(
      stream: const PrimaryDataStore().watchQuery(
        collectionPath: 'crawlRuns',
        orderBy: 'createdAt',
        descending: true,
        limit: 50,
      ),
      builder: (context, snapshot) {
        final records =
            snapshot.data
                ?.where(
                  (row) =>
                      (row['data'] as Map?)?['runType'] ==
                      'search_console_snapshot',
                )
                .toList() ??
            const [];
        final latest = records.isEmpty
            ? null
            : Map<String, dynamic>.from(records.first['data'] as Map);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This archive keeps previously recorded Search Console totals with dates. Live Search Console data appears in Google reporting above.',
            ),
            if (snapshot.hasError)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Snapshot data unavailable: ${snapshot.error}'),
              )
            else if (latest == null)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('No Search Console snapshot recorded yet.'),
              )
            else ...[
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (context, box) {
                  const gap = 8.0;
                  final columns = box.maxWidth >= 700 ? 4 : 2;
                  final width = (box.maxWidth - gap * (columns - 1)) / columns;
                  final metrics = <(String, String)>[
                    ('Clicks', '${latest['clicks'] ?? 0}'),
                    (
                      'Impressions',
                      (latest['impressionsDisplay'] ??
                              _fmt(_num(latest['impressionsApprox'])))
                          .toString(),
                    ),
                    (
                      'Average CTR',
                      (latest['averageCtrDisplay'] ??
                              '${latest['averageCtr'] ?? 0}%')
                          .toString(),
                    ),
                    ('Average position', '${latest['averagePosition'] ?? 0}'),
                  ];
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: metrics
                        .map(
                          (metric) => SizedBox(
                            width: width,
                            child: Card(
                              margin: EdgeInsets.zero,
                              child: ListTile(
                                title: Text(
                                  metric.$2,
                                  style: Theme.of(context).textTheme.titleLarge
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                ),
                                subtitle: Text(metric.$1),
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  );
                },
              ),
              const SizedBox(height: 8),
              Text(
                'Report period: ${latest['periodStart'] ?? '—'} to ${latest['periodEnd'] ?? '—'} · saved ${_snapshotTimestamp(latest['createdAt'])}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if ((latest['notes'] ?? '').toString().trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    latest['notes'].toString(),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                onPressed: () => _recordSearchConsoleSnapshot(context),
                icon: const Icon(Icons.add_chart_rounded),
                label: const Text('Add Search Console snapshot'),
              ),
            ),
          ],
        );
      },
    ),
  );

  Future<void> _recordSearchConsoleSnapshot(BuildContext context) async {
    final formKey = GlobalKey<FormState>();
    final periodStart = TextEditingController();
    final periodEnd = TextEditingController();
    final clicks = TextEditingController();
    final impressions = TextEditingController();
    final ctr = TextEditingController();
    final position = TextEditingController();
    final notes = TextEditingController();

    Future<void> pickDate(TextEditingController controller) async {
      final today = DateTime.now();
      final current = DateTime.tryParse(controller.text.trim());
      final picked = await showDatePicker(
        context: context,
        initialDate: current != null && !current.isAfter(today)
            ? current
            : today,
        firstDate: DateTime(2010),
        lastDate: today,
      );
      if (picked != null) {
        controller.text = picked.toIso8601String().substring(0, 10);
      }
    }

    String? dateValidator(String? value) =>
        DateTime.tryParse((value ?? '').trim()) == null
        ? 'Choose a valid report date.'
        : null;
    String? countValidator(String? value) {
      final parsed = int.tryParse((value ?? '').trim());
      return parsed == null || parsed < 0 ? 'Enter a whole number.' : null;
    }

    String? metricValidator(String? value, {required bool zeroAllowed}) {
      final parsed = double.tryParse((value ?? '').trim());
      return parsed == null || parsed < 0 || (!zeroAllowed && parsed == 0)
          ? 'Enter a valid number.'
          : null;
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Add Search Console snapshot'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Copy totals from the verified echelbee.in property. If Google abbreviates a number (such as 1.74k), keep that displayed value.',
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: periodStart,
                    readOnly: true,
                    validator: dateValidator,
                    onTap: () => pickDate(periodStart),
                    decoration: const InputDecoration(
                      labelText: 'Report starts',
                      suffixIcon: Icon(Icons.calendar_month_outlined),
                    ),
                  ),
                  TextFormField(
                    controller: periodEnd,
                    readOnly: true,
                    validator: dateValidator,
                    onTap: () => pickDate(periodEnd),
                    decoration: const InputDecoration(
                      labelText: 'Report ends',
                      suffixIcon: Icon(Icons.calendar_month_outlined),
                    ),
                  ),
                  TextFormField(
                    controller: clicks,
                    keyboardType: TextInputType.number,
                    validator: countValidator,
                    decoration: const InputDecoration(labelText: 'Clicks'),
                  ),
                  TextFormField(
                    controller: impressions,
                    validator: (value) =>
                        RegExp(r'^\s*\d+(?:\.\d+)?\s*[kKmM]?\s*$')
                            .hasMatch(value ?? '')
                        ? null
                        : 'Enter the displayed total, such as 1740 or 1.74k.',
                    decoration: const InputDecoration(
                      labelText: 'Impressions as displayed (for example 1.74k)',
                    ),
                  ),
                  TextFormField(
                    controller: ctr,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    validator: (value) {
                      final error = metricValidator(value, zeroAllowed: true);
                      final parsed = double.tryParse((value ?? '').trim());
                      return error ??
                          (parsed! > 100 ? 'CTR cannot exceed 100%.' : null);
                    },
                    decoration: const InputDecoration(
                      labelText: 'Average CTR (%)',
                    ),
                  ),
                  TextFormField(
                    controller: position,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    validator: (value) =>
                        metricValidator(value, zeroAllowed: false),
                    decoration: const InputDecoration(
                      labelText: 'Average position',
                    ),
                  ),
                  TextFormField(
                    controller: notes,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Notes (optional)',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (!(formKey.currentState?.validate() ?? false)) return;
              final start = DateTime.parse(periodStart.text.trim());
              final end = DateTime.parse(periodEnd.text.trim());
              if (start.isAfter(end)) {
                ScaffoldMessenger.of(dialog).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'The report end date must follow its start date.',
                    ),
                  ),
                );
                return;
              }
              Navigator.pop(dialog, true);
            },
            child: const Text('Save snapshot'),
          ),
        ],
      ),
    );

    if (saved == true) {
      try {
        final now = DateTime.now().toUtc();
        final id = 'search_console_${now.microsecondsSinceEpoch}';
        await const PrimaryDataStore().commitAdminChanges([
          {
            'path': 'crawlRuns/$id',
            'operation': 'set',
            'merge': false,
            'data': {
              'runType': 'search_console_snapshot',
              'status': 'captured',
              'source': 'Google Search Console · manual report',
              'property': 'https://echelbee.in/',
              'periodStart': periodStart.text.trim(),
              'periodEnd': periodEnd.text.trim(),
              'clicks': int.parse(clicks.text.trim()),
              'impressionsDisplay': impressions.text.trim(),
              'impressionsApprox': _approximateCount(impressions.text.trim()),
              'averageCtr': double.parse(ctr.text.trim()),
              'averageCtrDisplay': '${double.parse(ctr.text.trim())}%',
              'averagePosition': double.parse(position.text.trim()),
              'notes': notes.text.trim(),
              'requestedByUid': widget.administratorUid,
              'createdAt': now,
            },
          },
        ]);
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Snapshot was not saved: $error')),
          );
        }
      }
    }
    periodStart.dispose();
    periodEnd.dispose();
    clicks.dispose();
    impressions.dispose();
    ctr.dispose();
    position.dispose();
    notes.dispose();
  }

  Widget _googleReportingPanel(
    BuildContext context,
    Map<String, dynamic> google,
  ) {
    final status = (google['status'] ?? 'not_configured').toString();
    final report = _map(google['report']);
    final analytics = _map(report['analytics']);
    final gaCurrent = _map(analytics['current']);
    final gaPrevious = _map(analytics['previous']);
    final search = _map(report['searchConsole']);
    final scCurrent = _map(search['current']);
    final scPrevious = _map(search['previous']);
    final connected = google['connected'] == true;
    final hasReport = gaCurrent.isNotEmpty && scCurrent.isNotEmpty;
    final statusText = switch (status) {
      'connected' when hasReport =>
        'Connected · live reports refreshed ${_timestamp(google['fetchedAt'])}',
      'connected' => 'Connected · waiting for the first successful report',
      'not_connected' => 'Ready to connect · read-only access',
      'reconnect_required' => 'Reconnect Google reporting to resume updates',
      'report_error' => 'Connected, but Google did not return a report',
      _ => 'Google OAuth setup is required on the hosting account',
    };

    Widget metric(
      String label,
      Object? value,
      String? previous, {
      String suffix = '',
    }) {
      final oldValue = int.tryParse(previous ?? '');
      final nowValue = int.tryParse(value?.toString() ?? '');
      final change = oldValue == null || nowValue == null
          ? ''
          : oldValue == 0
          ? (nowValue > 0 ? ' · new' : '')
          : ' · ${((nowValue - oldValue) * 100 / oldValue).toStringAsFixed(0)}% vs prior period';
      return Card(
        margin: EdgeInsets.zero,
        child: ListTile(
          title: Text(
            '${value ?? '—'}$suffix',
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          subtitle: Text('$label$change'),
        ),
      );
    }

    return _panel(
      context,
      'Google reporting · GA4 and Search Console',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(statusText),
          if (connected && hasReport) ...[
            const SizedBox(height: 10),
            Text('GA4 · ${analytics['currentRange'] ?? 'last 30 days'}'),
            const SizedBox(height: 6),
            LayoutBuilder(
              builder: (context, box) {
                final columns = box.maxWidth >= 900 ? 3 : 2;
                const gap = 8.0;
                final width = (box.maxWidth - gap * (columns - 1)) / columns;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children:
                      [
                            (
                              'Active users',
                              gaCurrent['activeUsers'],
                              gaPrevious['activeUsers'],
                            ),
                            (
                              'Sessions',
                              gaCurrent['sessions'],
                              gaPrevious['sessions'],
                            ),
                            (
                              'Page views',
                              gaCurrent['pageViews'],
                              gaPrevious['pageViews'],
                            ),
                          ]
                          .map(
                            (item) => SizedBox(
                              width: width,
                              child: metric(
                                item.$1,
                                item.$2,
                                item.$3?.toString(),
                              ),
                            ),
                          )
                          .toList(),
                );
              },
            ),
            const SizedBox(height: 10),
            Text(
              'Search Console · ${search['currentRange'] ?? 'latest complete 28 days'}',
            ),
            const SizedBox(height: 6),
            LayoutBuilder(
              builder: (context, box) {
                final columns = box.maxWidth >= 900 ? 4 : 2;
                const gap = 8.0;
                final width = (box.maxWidth - gap * (columns - 1)) / columns;
                final ctr =
                    ((double.tryParse(scCurrent['ctr']?.toString() ?? '') ??
                                0) *
                            100)
                        .toStringAsFixed(2);
                final position =
                    (double.tryParse(
                              scCurrent['averagePosition']?.toString() ?? '',
                            ) ??
                            0)
                        .toStringAsFixed(1);
                final items = <Widget>[
                  metric(
                    'Search clicks',
                    scCurrent['clicks'],
                    scPrevious['clicks']?.toString(),
                  ),
                  metric(
                    'Impressions',
                    scCurrent['impressions'],
                    scPrevious['impressions']?.toString(),
                  ),
                  metric('Average CTR', ctr, null, suffix: '%'),
                  metric('Average position', position, null),
                ];
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: items
                      .map((item) => SizedBox(width: width, child: item))
                      .toList(),
                );
              },
            ),
          ] else if (google['error'] != null) ...[
            const SizedBox(height: 6),
            Text(google['error'].toString()),
          ],
          if (!connected && google['configured'] == true ||
              status == 'reconnect_required') ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _connectGoogleReporting,
                icon: const Icon(Icons.link_rounded),
                label: const Text('Connect Google reports'),
              ),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            'Read-only metrics come directly from Google. Search Console uses its latest complete data window; internal consented visits and enquiries remain separate.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Future<void> _connectGoogleReporting() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null || user.uid != widget.administratorUid) {
        throw StateError('Sign in again with an active Admin account.');
      }
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) {
        throw StateError('The Admin session could not be verified.');
      }
      final endpoint = Uri.base
          .resolve('../admin_api.php')
          .replace(queryParameters: {'action': 'google-connect'});
      final response = await http
          .post(
            endpoint,
            headers: {
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: '{}',
          )
          .timeout(const Duration(seconds: 20));
      final decoded = jsonDecode(response.body);
      if (decoded is! Map)
        throw StateError('Google connection setup returned unreadable data.');
      final result = Map<String, dynamic>.from(decoded);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError(
          (result['error'] ?? 'Google reporting setup is incomplete.')
              .toString(),
        );
      }
      final uri = Uri.tryParse((result['authorizationUrl'] ?? '').toString());
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host != 'accounts.google.com') {
        throw StateError('Google authorization link was not valid.');
      }
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw StateError('Could not open Google authorization.');
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error.toString().replaceFirst('Bad state: ', '')),
          ),
        );
      }
    }
  }

  Widget _measurementConnections(
    BuildContext context,
    Map<String, dynamic> google,
  ) => _panel(
    context,
    'Measurement connections',
    LayoutBuilder(
      builder: (context, box) {
        final gap = 10.0;
        final columns = box.maxWidth >= 1050
            ? 3
            : box.maxWidth >= 650
            ? 2
            : 1;
        final width = (box.maxWidth - gap * (columns - 1)) / columns;
        final status = (google['status'] ?? 'not_configured').toString();
        final liveStatus = google['connected'] == true
            ? (status == 'connected'
                  ? 'Connected · read-only'
                  : 'Connected · report issue')
            : (google['configured'] == true
                  ? 'Ready to connect'
                  : 'Setup pending');
        final items = <(String, String, String, IconData, String?)>[
          (
            'Google Analytics 4',
            liveStatus,
            'Live users, sessions and page views from the connected GA4 property.',
            Icons.analytics_outlined,
            'https://analytics.google.com/',
          ),
          (
            'Google Search Console',
            liveStatus,
            'Live search clicks, impressions, CTR and average position for the verified site property.',
            Icons.search_rounded,
            'https://search.google.com/search-console',
          ),
          (
            'Google Business Profile',
            'Not connected',
            'Profile views, calls and local search actions are not available until reporting access is connected.',
            Icons.storefront_outlined,
            'https://business.google.com/',
          ),
          (
            'AI answer citations',
            'Not measured',
            'The portal counts identifiable AI referral visits only. It does not claim to track citations in generated answers.',
            Icons.auto_awesome_outlined,
            null,
          ),
        ];
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: items
              .map(
                (item) => SizedBox(
                  width: width,
                  child: Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                item.$4,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  item.$1,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            item.$2,
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                          const SizedBox(height: 5),
                          Text(
                            item.$3,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          if (item.$5 != null) ...[
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                onPressed: () => _openReportingLink(item.$5!),
                                icon: const Icon(
                                  Icons.open_in_new_rounded,
                                  size: 16,
                                ),
                                label: const Text('Open provider'),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              )
              .toList(),
        );
      },
    ),
  );

  Future<void> _openReportingLink(String value) async {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the provider page.')),
        );
      }
    }
  }

  Widget _workLog(BuildContext context, int visits, int leads) => _panel(
    context,
    'Marketing work and measured trend · 30 days',
    StreamBuilder<List<Map<String, dynamic>>>(
      stream: const PrimaryDataStore().watchQuery(
        collectionPath: 'crawlRuns',
        orderBy: 'createdAt',
        descending: true,
        limit: 50,
      ),
      builder: (context, snapshot) {
        final records =
            snapshot.data
                ?.where(
                  (row) =>
                      (row['data'] as Map?)?['runType'] == 'marketing_action',
                )
                .toList() ??
            const [];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                onPressed: () => _recordWork(context, visits, leads),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Record completed work'),
              ),
            ),
            if (records.isEmpty)
              const Text(
                'No marketing actions logged yet. Use the button to record SEO, GEO or AEO changes and save a before-change baseline.',
              ),
            ...records.take(10).map((row) {
              final item = Map<String, dynamic>.from(row['data'] as Map);
              final deltaVisits = visits - _num(item['baselineVisits30d']);
              final deltaLeads = leads - _num(item['baselineLeads30d']);
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.check_circle_outline),
                title: Text((item['title'] ?? 'Marketing change').toString()),
                subtitle: Text(
                  (item['category'] ?? 'SEO').toString() +
                      ' · since baseline: ' +
                      _signed(deltaVisits) +
                      ' visits · ' +
                      _signed(deltaLeads) +
                      ' enquiries. Trend only; not proof that the change caused the difference.',
                ),
              );
            }),
          ],
        );
      },
    ),
  );

  Future<void> _recordWork(BuildContext context, int visits, int leads) async {
    final title = TextEditingController();
    var area = 'SEO';
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, setDialog) => AlertDialog(
          title: const Text('Record completed marketing work'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: area,
                items: const [
                  DropdownMenuItem(value: 'SEO', child: Text('SEO')),
                  DropdownMenuItem(value: 'GEO', child: Text('GEO · local')),
                  DropdownMenuItem(
                    value: 'AEO',
                    child: Text('AEO · answer engine'),
                  ),
                ],
                onChanged: (value) => setDialog(() => area = value ?? 'SEO'),
              ),
              TextField(
                controller: title,
                decoration: const InputDecoration(
                  labelText: 'What was completed?',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialog, title.text.trim().isNotEmpty),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      final now = DateTime.now().toUtc();
      final id = 'marketing_action_${now.microsecondsSinceEpoch}';
      await const PrimaryDataStore().commitAdminChanges([
        {
          'path': 'crawlRuns/$id',
          'operation': 'set',
          'merge': false,
          'data': {
            'runType': 'marketing_action',
            'status': 'recorded',
            'category': area,
            'title': title.text.trim(),
            'requestedByUid': widget.administratorUid,
            'createdAt': now,
            'baselineVisits30d': visits,
            'baselineLeads30d': leads,
          },
        },
      ]);
    }
    title.dispose();
  }
}

class AdminMarketingSummary extends StatefulWidget {
  const AdminMarketingSummary({
    super.key,
    required this.onOpen,
    required this.administratorUid,
  });
  final VoidCallback onOpen;
  final String administratorUid;
  @override
  State<AdminMarketingSummary> createState() => _AdminMarketingSummaryState();
}

class _AdminMarketingSummaryState extends State<AdminMarketingSummary> {
  late Future<Map<String, dynamic>> _data;
  @override
  void initState() {
    super.initState();
    _data = _load();
  }

  Future<Map<String, dynamic>> _load() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.uid != widget.administratorUid)
      throw StateError('Admin sign-in required.');
    final token = await user.getIdToken();
    final endpoint = Uri.base
        .resolve('../admin_api.php')
        .replace(
          queryParameters: {
            'action': 'marketing',
            '_fresh': DateTime.now().microsecondsSinceEpoch.toString(),
          },
        );
    final response = await http
        .get(
          endpoint,
          headers: {
            'Authorization': 'Bearer ' + (token ?? ''),
            'Accept': 'application/json',
          },
        )
        .timeout(const Duration(seconds: 20));
    final decoded = jsonDecode(response.body);
    if (decoded is! Map ||
        response.statusCode < 200 ||
        response.statusCode >= 300)
      throw StateError('Marketing metrics unavailable.');
    return Map<String, dynamic>.from(decoded);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
    future: _data,
    builder: (context, snapshot) {
      final overview = _map(_map(snapshot.data?['overview'])['month']);
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.campaign_outlined,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Marketing performance',
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        const Text('Website reach and enquiries · SEO/GEO/AEO'),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: widget.onOpen,
                    icon: const Icon(Icons.arrow_forward_rounded),
                  ),
                ],
              ),
              if (snapshot.connectionState == ConnectionState.waiting)
                const LinearProgressIndicator()
              else if (snapshot.data == null)
                const Text(
                  'Marketing data will appear when the website tracking connection is available.',
                )
              else
                Wrap(
                  spacing: 8,
                  children: [
                    Chip(
                      label: Text(
                        'Month visits · ' + _fmt(_num(overview['visits'])),
                      ),
                    ),
                    Chip(
                      label: Text(
                        'Month enquiries · ' + _fmt(_num(overview['leads'])),
                      ),
                    ),
                  ],
                ),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonalIcon(
                  onPressed: widget.onOpen,
                  icon: const Icon(Icons.insights_outlined),
                  label: const Text('Open marketing dashboard'),
                ),
              ),
            ],
          ),
        ),
      );
    },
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

Widget _barChart(BuildContext context, List<Map<String, dynamic>> original) {
  final rows = original.length > 14
      ? original.sublist(original.length - 14)
      : original;
  final max = rows.fold<int>(
    0,
    (m, r) => m > _num(r['visits']) ? m : _num(r['visits']),
  );
  if (rows.isEmpty) return const Center(child: Text('No data yet.'));
  return Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: rows.map((row) {
      final base = max == 0 ? 1 : max;
      final visits = _num(row['visits']);
      final leads = _num(row['leads']);
      return Expanded(
        child: Tooltip(
          message:
              visits.toString() +
              ' visits · ' +
              leads.toString() +
              ' enquiries',
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Container(
                    height: (visits / base * 115).clamp(2.0, 115.0).toDouble(),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                Expanded(
                  child: Container(
                    height: (leads / base * 115).clamp(2.0, 115.0).toDouble(),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.tertiary,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }).toList(),
  );
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.text});
  final Color color;
  final String text;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      const SizedBox(width: 5),
      Text(text),
    ],
  );
}

Map<String, dynamic> _map(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
List<Map<String, dynamic>> _rows(Object? value) => value is List
    ? value.whereType<Map>().map(Map<String, dynamic>.from).toList()
    : <Map<String, dynamic>>[];
int _num(Object? value) =>
    value is num ? value.round() : int.tryParse(value.toString()) ?? 0;
int _sum(List<Map<String, dynamic>> rows, String key) =>
    rows.fold<int>(0, (sum, row) => sum + _num(row[key]));
String _fmt(int value) => value.toString();
String _timestamp(Object? value) {
  final text = (value ?? '').toString().trim();
  if (text.isEmpty || text == 'null') return 'No activity recorded';
  return text.replaceFirst('T', ' ');
}

String _snapshotTimestamp(Object? value) {
  if (value is Timestamp) {
    final local = value.toDate().toLocal().toString();
    return local.length >= 16 ? local.substring(0, 16) : local;
  }
  return _timestamp(value);
}

int _approximateCount(String value) {
  final match = RegExp(r'^\s*(\d+(?:\.\d+)?)\s*([kKmM]?)\s*$')
      .firstMatch(value);
  if (match == null) return 0;
  final number = double.tryParse(match.group(1)!);
  if (number == null) return 0;
  final multiplier = switch (match.group(2)!.toLowerCase()) {
    'k' => 1000,
    'm' => 1000000,
    _ => 1,
  };
  return (number * multiplier).round();
}

String _signed(int value) =>
    value > 0 ? '+' + value.toString() : value.toString();
