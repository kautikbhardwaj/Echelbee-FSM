import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'primary_data_store.dart';

class GrowthAgentPage extends StatefulWidget {
  const GrowthAgentPage({
    super.key,
    required this.administratorUid,
    required this.onOpenLeads,
    required this.onOpenTenders,
  });

  final String administratorUid;
  final VoidCallback onOpenLeads;
  final VoidCallback onOpenTenders;

  @override
  State<GrowthAgentPage> createState() => _GrowthAgentPageState();
}

class _GrowthAgentPageState extends State<GrowthAgentPage> {
  Map<String, dynamic>? _report;
  String? _error;
  String? _historyNote;
  var _busy = false;

  Future<void> _runAudit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null || user.uid != widget.administratorUid) {
        throw StateError(
          'Sign in again with the Admin account to run this scan.',
        );
      }
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) {
        throw StateError('The Admin session could not be verified.');
      }
      final response = await http
          .post(
            Uri.base.resolve('api/growth-audit.php'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({'action': 'audit_website'}),
          )
          .timeout(const Duration(seconds: 100));
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        throw StateError('The website audit returned an unreadable response.');
      }
      final payload = Map<String, dynamic>.from(decoded);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError(
          '${payload['message'] ?? 'The website audit failed.'}',
        );
      }
      try {
        await _saveAuditHistory(payload, user.uid);
      } catch (_) {
        _historyNote =
            'This scan is visible now, but could not be saved to scan history.';
      }
      if (!mounted) return;
      setState(() => _report = payload);
    } on http.ClientException catch (error) {
      if (mounted) {
        setState(
          () => _error =
              'Could not connect to the audit service: ${error.message}',
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = '$error'.replaceFirst('Bad state: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<Map<String, dynamic>> _maps(Object? value) => value is List
      ? value.whereType<Map>().map(Map<String, dynamic>.from).toList()
      : <Map<String, dynamic>>[];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
      children: [
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [scheme.primaryContainer, scheme.surfaceContainerHighest],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 650;
              final intro = Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      Icons.auto_awesome_rounded,
                      color: scheme.onPrimary,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'GROWTH AGENT',
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(
                                letterSpacing: 1.3,
                                fontWeight: FontWeight.w800,
                                color: scheme.primary,
                              ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          'Turn Jaipur searches into enquiries',
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          'Scan echelbee.in for practical search and contact improvements, then jump straight into leads and tenders.',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              );
              final actions = Wrap(
                spacing: 9,
                runSpacing: 9,
                children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : _runAudit,
                    icon: _busy
                        ? const SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.travel_explore_rounded),
                    label: Text(_busy ? 'Checking pages…' : 'Audit website'),
                  ),
                  OutlinedButton.icon(
                    onPressed: widget.onOpenLeads,
                    icon: const Icon(Icons.groups_2_outlined),
                    label: const Text('Open leads'),
                  ),
                  OutlinedButton.icon(
                    onPressed: widget.onOpenTenders,
                    icon: const Icon(Icons.gavel_rounded),
                    label: const Text('Open tenders'),
                  ),
                ],
              );
              if (compact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [intro, const SizedBox(height: 18), actions],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(child: intro),
                  const SizedBox(width: 20),
                  Flexible(child: actions),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 14),
        _privacyNote(context),
        if (_error != null) ...[
          const SizedBox(height: 14),
          _errorCard(context, _error!),
        ],
        if (_report == null && _error == null) ...[
          const SizedBox(height: 14),
          _starterActions(context),
        ],
        if (_historyNote != null) ...[
          const SizedBox(height: 10),
          Text(_historyNote!, style: Theme.of(context).textTheme.bodySmall),
        ],
        if (_report case final report?) ...[
          const SizedBox(height: 18),
          _reportSummary(context, report),
          const SizedBox(height: 20),
          _sectionHeading(
            context,
            'Recommended fixes',
            'Highest-impact checks first',
          ),
          const SizedBox(height: 9),
          ..._maps(report['issues']).map((issue) => _issueCard(context, issue)),
          const SizedBox(height: 18),
          _sectionHeading(
            context,
            'Pages inspected',
            '${report['pagesScanned'] ?? 0} pages · up to ${report['pagesLimit'] ?? 18} per scan',
          ),
          const SizedBox(height: 8),
          ..._maps(report['pages']).map((page) => _pageCard(context, page)),
          const SizedBox(height: 10),
          Text(
            'Checked ${_dateLabel(report['scannedAt'])}. This scan checks visible technical and content signals; it does not measure search ranking or guarantee placement.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 18),
        _historySection(context),
      ],
    );
  }

  Future<void> _saveAuditHistory(
    Map<String, dynamic> report,
    String actorUid,
  ) async {
    final issues = _maps(report['issues']);
    final pages = _maps(report['pages']);
    int count(String priority) =>
        issues.where((issue) => issue['priority'] == priority).length;
    final now = DateTime.now().toUtc();
    final id = 'website_audit_${now.microsecondsSinceEpoch}';
    await const PrimaryDataStore().commitAdminChanges([
      {
        'path': 'crawlRuns/$id',
        'operation': 'set',
        'merge': false,
        'data': {
          'runType': 'website_audit',
          'status': 'complete',
          'site': report['site'] ?? 'https://echelbee.in',
          'requestedByUid': actorUid,
          'createdAt': now,
          'completedAt': now,
          'score': report['score'] ?? 0,
          'pagesScanned': report['pagesScanned'] ?? 0,
          'pagesLimit': report['pagesLimit'] ?? 18,
          'highIssueCount': count('high'),
          'mediumIssueCount': count('medium'),
          'lowIssueCount': count('low'),
          'issueSamples': issues
              .take(40)
              .map(
                (issue) => {
                  'priority': issue['priority'] ?? 'low',
                  'title': issue['title'] ?? '',
                  'url': issue['url'] ?? '',
                  'fix': issue['fix'] ?? '',
                },
              )
              .toList(),
          'pageSummaries': pages
              .map(
                (page) => {
                  'url': page['url'] ?? '',
                  'status': page['status'] ?? 0,
                  'title': page['title'] ?? '',
                  'wordCount': page['wordCount'] ?? 0,
                },
              )
              .toList(),
        },
      },
    ]);
    if (mounted) setState(() => _historyNote = null);
  }

  Widget _historySection(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeading(context, 'Recent agent runs', 'Website audit history'),
        const SizedBox(height: 8),
        StreamBuilder<List<Map<String, dynamic>>>(
          stream: const PrimaryDataStore().watchQuery(
            collectionPath: 'crawlRuns',
            orderBy: 'createdAt',
            descending: true,
            limit: 30,
          ),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Text(
                'Run history is unavailable. Your current scan can still be reviewed above.',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              );
            }
            final runs =
                snapshot.data
                    ?.where(
                      (row) =>
                          row['data'] is Map &&
                          row['data']['runType'] == 'website_audit',
                    )
                    .take(5)
                    .toList() ??
                const <Map<String, dynamic>>[];
            if (runs.isEmpty) {
              return Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    'No saved website audits yet. Run the first scan to create a dated report here.',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
              );
            }
            return Column(
              children: runs.map((row) {
                final data = Map<String, dynamic>.from(row['data'] as Map);
                final createdAt = data['createdAt'];
                final dateValue = createdAt is Timestamp
                    ? createdAt.toDate().toIso8601String()
                    : DateTime.tryParse('$createdAt')?.toIso8601String();
                final date = dateValue == null
                    ? 'Saved'
                    : _dateLabel(dateValue);
                return Card(
                  margin: const EdgeInsets.only(bottom: 7),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: scheme.primaryContainer,
                      child: Icon(Icons.search_rounded, color: scheme.primary),
                    ),
                    title: Text(
                      '${data['score'] ?? 0} / 100 · ${data['pagesScanned'] ?? 0} pages checked',
                    ),
                    subtitle: Text(
                      '$date · ${data['highIssueCount'] ?? 0} high priority fixes',
                    ),
                    trailing: const Icon(Icons.history_rounded),
                  ),
                );
              }).toList(),
            );
          },
        ),
      ],
    );
  }

  Widget _privacyNote(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.verified_user_outlined, color: scheme.primary, size: 20),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                'Admin-only scan of public pages on echelbee.in. It makes recommendations for review; it does not edit the live site or message prospects.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _starterActions(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeading(
          context,
          'Fast-return workflow',
          'Start with people already looking for help',
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth >= 960
                ? (constraints.maxWidth - 24) / 3
                : constraints.maxWidth >= 600
                ? (constraints.maxWidth - 12) / 2
                : constraints.maxWidth;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _actionCard(
                  context,
                  width: width,
                  icon: Icons.phone_in_talk_outlined,
                  title: 'Make the next step obvious',
                  body: 'Give printer, MFD, plotter and IT visitors a direct call, WhatsApp, quote or service-request path.',
                ),
                _actionCard(
                  context,
                  width: width,
                  icon: Icons.location_city_outlined,
                  title: 'Own the Jaipur service searches',
                  body: 'Build distinct pages around the real services and areas your engineers can cover, supported by genuine job examples.',
                ),
                _actionCard(
                  context,
                  width: width,
                  icon: Icons.mark_email_read_outlined,
                  title: 'Follow up on real demand',
                  body: 'Review active leads and tender deadlines, assign an owner, and make the next follow-up visible.',
                  action: TextButton.icon(
                    onPressed: widget.onOpenLeads,
                    icon: const Icon(Icons.arrow_forward_rounded, size: 17),
                    label: const Text('Review leads'),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _reportSummary(BuildContext context, Map<String, dynamic> report) {
    final issues = _maps(report['issues']);
    final high = issues.where((e) => e['priority'] == 'high').length;
    final medium = issues.where((e) => e['priority'] == 'medium').length;
    final low = issues.where((e) => e['priority'] == 'low').length;
    final score = report['score'] is num ? (report['score'] as num).round() : 0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth >= 900
            ? (constraints.maxWidth - 36) / 4
            : constraints.maxWidth >= 560
            ? (constraints.maxWidth - 12) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _statCard(
              context,
              width: width,
              label: 'Website check',
              value: '$score / 100',
              icon: Icons.speed_rounded,
            ),
            _statCard(
              context,
              width: width,
              label: 'Pages checked',
              value: '${report['pagesScanned'] ?? 0}',
              icon: Icons.web_rounded,
            ),
            _statCard(
              context,
              width: width,
              label: 'High priority',
              value: '$high',
              icon: Icons.priority_high_rounded,
            ),
            _statCard(
              context,
              width: width,
              label: 'Other fixes',
              value: '${medium + low}',
              icon: Icons.tune_rounded,
            ),
          ],
        );
      },
    );
  }

  Widget _issueCard(BuildContext context, Map<String, dynamic> issue) {
    final scheme = Theme.of(context).colorScheme;
    final priority = '${issue['priority'] ?? 'low'}';
    final color = priority == 'high'
        ? scheme.error
        : priority == 'medium'
        ? scheme.tertiary
        : scheme.primary;
    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  priority == 'high'
                      ? Icons.error_outline
                      : Icons.lightbulb_outline,
                  color: color,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${issue['title'] ?? 'Website improvement'}',
                    style: Theme.of(context).textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                _priorityBadge(context, priority, color),
              ],
            ),
            if ('${issue['detail'] ?? ''}'.isNotEmpty) ...[
              const SizedBox(height: 7),
              Text(
                '${issue['detail']}',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ],
            if ('${issue['fix'] ?? ''}'.isNotEmpty) ...[
              const SizedBox(height: 7),
              Text(
                'Suggested fix: ${issue['fix']}',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
            if ('${issue['url'] ?? ''}'.startsWith('https://')) ...[
              const SizedBox(height: 5),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _open('${issue['url']}'),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text('Open affected page'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _pageCard(BuildContext context, Map<String, dynamic> page) {
    final issues = _maps(page['issues']);
    final title = '${page['title'] ?? ''}'.trim();
    final url = '${page['url'] ?? ''}';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ExpansionTile(
        leading: const Icon(Icons.description_outlined),
        title: Text(
          title.isEmpty ? url : title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${page['status'] ?? ''} · ${page['wordCount'] ?? 0} words · ${issues.length} checks to review',
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        children: [
          if ('${page['description'] ?? ''}'.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Text('Description: ${page['description']}'),
            ),
          if ('${page['h1'] ?? ''}'.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Text('Main heading: ${page['h1']}'),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Internal links: ${page['internalLinkCount'] ?? 0} · Images missing alt text: ${page['imagesMissingAlt'] ?? 0}',
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => _open(url),
              icon: const Icon(Icons.open_in_new_rounded, size: 16),
              label: const Text('Open page'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statCard(
    BuildContext context, {
    required double width,
    required String label,
    required String value,
    required IconData icon,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: scheme.primaryContainer,
                child: Icon(icon, color: scheme.primary, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      value,
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      label,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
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

  Widget _actionCard(
    BuildContext context, {
    required double width,
    required IconData icon,
    required String title,
    required String body,
    Widget? action,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: scheme.primary),
              const SizedBox(height: 10),
              Text(
                title,
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(
                body,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
              if (action != null) ...[const SizedBox(height: 8), action],
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionHeading(BuildContext context, String title, String subtitle) =>
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
                Text(
                  subtitle,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      );

  Widget _priorityBadge(BuildContext context, String label, Color color) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(30),
        ),
        child: Text(
          label.toUpperCase(),
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: color, fontWeight: FontWeight.w800),
        ),
      );

  Widget _errorCard(BuildContext context, String message) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.errorContainer,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(Icons.error_outline, color: scheme.onErrorContainer),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
            TextButton(onPressed: _runAudit, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }

  String _dateLabel(Object? value) {
    final parsed = DateTime.tryParse('${value ?? ''}')?.toLocal();
    if (parsed == null) return 'just now';
    final month = parsed.month.toString().padLeft(2, '0');
    final day = parsed.day.toString().padLeft(2, '0');
    final hour = parsed.hour.toString().padLeft(2, '0');
    final minute = parsed.minute.toString().padLeft(2, '0');
    return '$day/$month/${parsed.year} $hour:$minute';
  }

  Future<void> _open(String value) async {
    final uri = Uri.tryParse(value);
    if (uri != null && uri.scheme == 'https') {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}
