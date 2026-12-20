import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'admin_call_transcription.dart';
import 'fsm_backend.dart';

const _adminMailboxes = <String>[
  'pramod@echelbee.com',
  'support@echelbee.com',
  'admin@echelbee.in',
  'support@echelbee.in',
];

const _mailCategories = <String, String>{
  'service': 'Service call',
  'installation': 'Installation',
  'sales': 'Sales / quotation',
  'requirement': 'New requirement',
  'accounts': 'Accounts / payroll',
  'other': 'Other',
};

class AdminCommunicationsPage extends StatefulWidget {
  const AdminCommunicationsPage({super.key, required this.administratorUid});

  final String administratorUid;

  @override
  State<AdminCommunicationsPage> createState() =>
      _AdminCommunicationsPageState();
}

class _AdminCommunicationsPageState extends State<AdminCommunicationsPage> {
  int _section = 0;
  bool _saving = false;

  Future<void> _addEmail(Set<String> excludedSenders) async {
    final record = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _EmailEntryDialog(excludedSenders: excludedSenders),
    );
    if (record == null || !mounted) return;
    await _saveRecord('adminEmailRecords', record);
  }

  Future<void> _addCall(Set<String> excludedNumbers) async {
    final record = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CallEntryDialog(excludedNumbers: excludedNumbers),
    );
    if (record == null || !mounted) return;
    await _saveRecord('adminPhoneCalls', record);
  }

  Future<void> _saveRecord(
    String collection,
    Map<String, dynamic> record,
  ) async {
    setState(() => _saving = true);
    try {
      await FirebaseFirestore.instance.collection(collection).add({
        ...record,
        'recordedByUid': widget.administratorUid,
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (mounted) {
        final other = record['recordClass'] == 'other';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              other
                  ? 'Saved under Other. Analysis was skipped for the excluded address or number.'
                  : 'Record saved.',
            ),
          ),
        );
      }
    } on FirebaseException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error.code == 'permission-denied'
                  ? 'Admin communications database access is not published yet.'
                  : 'Could not save this record. Please try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _syncMailboxes() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final result = await callFsmBackend('syncAdminMailboxes', const {});
      if (!mounted) return;
      final fetched = result['newRecords'] ?? 0;
      final connected = result['mailboxes'] ?? 0;
      final failures = result['errors'] is List
          ? (result['errors'] as List).length
          : 0;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            failures == 0
                ? 'Synced $connected of 4 mailboxes · $fetched new messages.'
                : 'Synced $connected of 4 mailboxes · $failures need connection setup.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Mailbox sync is not ready. Check the secure mailbox setup.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _changeExclusion({
    required String settingId,
    required String value,
    required bool exclude,
  }) async {
    final reference = FirebaseFirestore.instance
        .collection('adminCommunicationSettings')
        .doc(settingId);
    setState(() => _saving = true);
    try {
      await reference.set({
        'excludedValues': exclude
            ? FieldValue.arrayUnion([value])
            : FieldValue.arrayRemove([value]),
        'updatedByUid': widget.administratorUid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (exclude) await _moveExistingMatchesToOther(settingId, value);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              exclude
                  ? 'Added to exclusions. Matching records were moved to Other.'
                  : 'Removed from exclusions. Existing Other records remain unanalysed.',
            ),
          ),
        );
      }
    } on FirebaseException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error.code == 'permission-denied'
                  ? 'Admin communications database access is not published yet.'
                  : 'Could not update the exclusion list.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _moveExistingMatchesToOther(
    String settingId,
    String value,
  ) async {
    final collection = settingId == 'email'
        ? 'adminEmailRecords'
        : 'adminPhoneCalls';
    final field = settingId == 'email' ? 'counterpartAddress' : 'phoneNumber';
    final matches = await FirebaseFirestore.instance
        .collection(collection)
        .where(field, isEqualTo: value)
        .get();
    for (var start = 0; start < matches.docs.length; start += 450) {
      final batch = FirebaseFirestore.instance.batch();
      var updates = 0;
      for (final record in matches.docs.skip(start).take(450)) {
        if (record.data()['recordClass'] != 'analyzed') continue;
        batch.update(record.reference, {
          'recordClass': 'other',
          'category': 'other',
          'summary': '',
          'analysisStatus': 'excluded',
          'updatedByUid': widget.administratorUid,
          'updatedAt': FieldValue.serverTimestamp(),
        });
        updates++;
      }
      if (updates > 0) await batch.commit();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Communications hub')),
    body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('adminCommunicationSettings')
          .doc('email')
          .snapshots(),
      builder: (context, emailSettings) =>
          StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance
                .collection('adminCommunicationSettings')
                .doc('calls')
                .snapshots(),
            builder: (context, callSettings) {
              if (emailSettings.hasError || callSettings.hasError) {
                return const Center(
                  child: Text('Communication settings could not be loaded.'),
                );
              }
              if (!emailSettings.hasData || !callSettings.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final excludedSenders = _stringSet(
                emailSettings.data?.data()?['excludedValues'],
              );
              final excludedNumbers = _stringSet(
                callSettings.data?.data()?['excludedValues'],
              );
              return Column(
                children: [
                  _HubHeader(
                    selected: _section,
                    onSelect: (value) => setState(() => _section = value),
                  ),
                  Expanded(
                    child: switch (_section) {
                      0 => _EmailDashboard(
                        excludedSenders: excludedSenders,
                        onAdd: _saving
                            ? null
                            : () => _addEmail(excludedSenders),
                        onSync: _saving ? null : _syncMailboxes,
                      ),
                      1 => _CallDashboard(
                        excludedNumbers: excludedNumbers,
                        administratorUid: widget.administratorUid,
                        onAdd: _saving ? null : () => _addCall(excludedNumbers),
                      ),
                      _ => _ExclusionSettings(
                        excludedSenders: excludedSenders,
                        excludedNumbers: excludedNumbers,
                        onAddEmail: (value) => _changeExclusion(
                          settingId: 'email',
                          value: value.toLowerCase(),
                          exclude: true,
                        ),
                        onRemoveEmail: (value) => _changeExclusion(
                          settingId: 'email',
                          value: value,
                          exclude: false,
                        ),
                        onAddNumber: (value) => _changeExclusion(
                          settingId: 'calls',
                          value: _normalPhone(value),
                          exclude: true,
                        ),
                        onRemoveNumber: (value) => _changeExclusion(
                          settingId: 'calls',
                          value: value,
                          exclude: false,
                        ),
                      ),
                    },
                  ),
                ],
              );
            },
          ),
    ),
  );
}

class _HubHeader extends StatelessWidget {
  const _HubHeader({required this.selected, required this.onSelect});
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      color: colors.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Mailbox and phone activity',
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 4),
          Text(
            'Email and call records are stored separately. Live source sync is not connected yet.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              _SectionChip(
                label: 'Email dashboard',
                icon: Icons.mail_outline,
                selected: selected == 0,
                onTap: () => onSelect(0),
              ),
              _SectionChip(
                label: 'Phone calls',
                icon: Icons.call_outlined,
                selected: selected == 1,
                onTap: () => onSelect(1),
              ),
              _SectionChip(
                label: 'Exclusion lists',
                icon: Icons.filter_alt_outlined,
                selected: selected == 2,
                onTap: () => onSelect(2),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionChip extends StatelessWidget {
  const _SectionChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ChoiceChip(
    avatar: Icon(icon, size: 18),
    label: Text(label),
    selected: selected,
    onSelected: (_) => onTap(),
  );
}

class _EmailDashboard extends StatefulWidget {
  const _EmailDashboard({
    required this.excludedSenders,
    required this.onAdd,
    required this.onSync,
  });
  final Set<String> excludedSenders;
  final VoidCallback? onAdd;
  final VoidCallback? onSync;

  @override
  State<_EmailDashboard> createState() => _EmailDashboardState();
}

class _EmailDashboardState extends State<_EmailDashboard> {
  String _mailbox = 'all';
  String _view = 'analyzed';
  String _search = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onSync?.call());
  }

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection('adminEmailRecords')
        .limit(1000)
        .snapshots(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const _LoadError(text: 'Email records could not be loaded.');
      }
      if (!snapshot.hasData)
        return const Center(child: CircularProgressIndicator());
      final all = [...snapshot.data!.docs]
        ..sort(
          (a, b) =>
              _dateValue(b.data()['receivedAt'])
                  .compareTo(_dateValue(a.data()['receivedAt'])),
        );
      bool isOther(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
        final sender = '${doc.data()['counterpartAddress'] ?? ''}'
            .toLowerCase();
        return doc.data()['recordClass'] == 'other' ||
            widget.excludedSenders.contains(sender);
      }

      final scoped = all.where((doc) {
        return _mailbox == 'all' || doc.data()['mailboxAddress'] == _mailbox;
      }).toList();
      final analyzedCount = scoped.where((doc) => !isOther(doc)).length;
      final otherCount = scoped.where(isOther).length;
      final counts = <String, int>{};
      for (final doc in scoped.where((doc) => !isOther(doc))) {
        final category = '${doc.data()['category'] ?? 'other'}';
        counts[category] = (counts[category] ?? 0) + 1;
      }
      final search = _search.trim().toLowerCase();
      final visible = scoped.where((doc) {
        if ((_view == 'other') != isOther(doc)) return false;
        if (search.isEmpty) return true;
        final data = doc.data();
        final searchable = [
          data['counterpartAddress'],
          data['subject'],
          data['bodyPreview'],
          if (!isOther(doc)) data['summary'],
          if (!isOther(doc)) _categoryName(data['category']),
        ];
        return searchable.any(
          (value) => '$value'.toLowerCase().contains(search),
        );
      }).toList();

      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final notice = _DataSourceNotice(
                icon: Icons.mail_lock_outlined,
                title: 'Secure mailbox dashboard',
                message: 'Sync the four approved inboxes. Message contents from excluded senders are kept in Other without analysis.',
              );
              final button = FilledButton.icon(
                onPressed: widget.onSync,
                icon: const Icon(Icons.sync),
                label: const Text('Sync inboxes'),
              );
              if (constraints.maxWidth < 700) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    notice,
                    Align(alignment: Alignment.centerRight, child: button),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: notice),
                  const SizedBox(width: 10),
                  button,
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _FilterChip(
                label: 'All mailboxes',
                selected: _mailbox == 'all',
                onTap: () => setState(() => _mailbox = 'all'),
              ),
              ..._adminMailboxes.map(
                (address) => _FilterChip(
                  label: address,
                  selected: _mailbox == address,
                  onTap: () => setState(() => _mailbox = address),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _MetricRow(
            values: [
              (
                '${scoped.length}',
                'Mail records',
                Icons.mark_email_read_outlined,
              ),
              ('$analyzedCount', 'Analyzed view', Icons.insights_outlined),
              ('$otherCount', 'Other · excluded', Icons.inbox_outlined),
              ('${counts.length}', 'Categories used', Icons.category_outlined),
            ],
          ),
          if (counts.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Categories in this mailbox',
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 2,
              children: counts.entries
                  .map(
                    (entry) => Chip(
                      avatar: const Icon(Icons.label_outline, size: 16),
                      label: Text(
                        '${_categoryName(entry.key)} · ${entry.value}',
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _FilterChip(
                label: 'Analyzed',
                selected: _view == 'analyzed',
                onTap: () => setState(() => _view = 'analyzed'),
              ),
              _FilterChip(
                label: 'Other mail',
                selected: _view == 'other',
                onTap: () => setState(() => _view = 'other'),
              ),
              SizedBox(
                width: 330,
                child: TextField(
                  onChanged: (value) => setState(() => _search = value),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search mail',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: widget.onAdd,
                icon: const Icon(Icons.add),
                label: const Text('Add email record'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (visible.isEmpty)
            _EmptyList(
              icon: _view == 'other' ? Icons.inbox_outlined : Icons.insights,
              title: _view == 'other' ? 'No mail in Other' : 'No analyzed mail',
              detail: _view == 'other'
                  ? 'Mail from excluded addresses will appear here as simple messages.'
                  : 'Add an email record or connect a mailbox to populate this view.',
              onAdd: _view == 'analyzed' ? widget.onAdd : null,
            )
          else
            ...visible.map(
              (doc) =>
                  _EmailRecordCard(data: doc.data(), isOther: isOther(doc)),
            ),
        ],
      );
    },
  );
}

class _CallDashboard extends StatefulWidget {
  const _CallDashboard({
    required this.excludedNumbers,
    required this.administratorUid,
    required this.onAdd,
  });
  final Set<String> excludedNumbers;
  final String administratorUid;
  final VoidCallback? onAdd;

  @override
  State<_CallDashboard> createState() => _CallDashboardState();
}

class _CallDashboardState extends State<_CallDashboard> {
  String _view = 'analyzed';
  String _direction = 'all';
  String _search = '';

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection('adminPhoneCalls')
        .limit(1000)
        .snapshots(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const _LoadError(
          text: 'Phone call records could not be loaded.',
        );
      }
      if (!snapshot.hasData)
        return const Center(child: CircularProgressIndicator());
      final all = [...snapshot.data!.docs]
        ..sort(
          (a, b) =>
              _dateValue(b.data()['callAt'])
                  .compareTo(_dateValue(a.data()['callAt'])),
        );
      bool isOther(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
        final number = _normalPhone('${doc.data()['phoneNumber'] ?? ''}');
        return doc.data()['recordClass'] == 'other' ||
            widget.excludedNumbers.contains(number);
      }

      final scoped = all.where((doc) {
        return _direction == 'all' || doc.data()['direction'] == _direction;
      }).toList();
      final analyzed = scoped.where((doc) => !isOther(doc)).length;
      final other = scoped.where(isOther).length;
      final search = _search.trim().toLowerCase();
      final visible = scoped.where((doc) {
        if ((_view == 'other') != isOther(doc)) return false;
        if (search.isEmpty) return true;
        final data = doc.data();
        return [
          data['phoneNumber'],
          data['contactName'],
          if (!isOther(doc)) data['summary'],
          if (!isOther(doc)) _categoryName(data['category']),
        ].any((value) => '$value'.toLowerCase().contains(search));
      }).toList();

      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        children: [
          AdminCallTranscriptionPanel(
            administratorUid: widget.administratorUid,
            excludedNumbers: widget.excludedNumbers,
          ),
          const SizedBox(height: 12),
          _MetricRow(
            values: [
              ('${scoped.length}', 'Call records', Icons.call_outlined),
              ('$analyzed', 'Included in analysis', Icons.insights_outlined),
              ('$other', 'Excluded numbers', Icons.phone_disabled_outlined),
              (
                '${scoped.where((doc) => doc.data()['direction'] == 'incoming').length}',
                'Incoming',
                Icons.call_received_outlined,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _FilterChip(
                label: 'All directions',
                selected: _direction == 'all',
                onTap: () => setState(() => _direction = 'all'),
              ),
              _FilterChip(
                label: 'Incoming',
                selected: _direction == 'incoming',
                onTap: () => setState(() => _direction = 'incoming'),
              ),
              _FilterChip(
                label: 'Outgoing',
                selected: _direction == 'outgoing',
                onTap: () => setState(() => _direction = 'outgoing'),
              ),
              _FilterChip(
                label: 'Analyzed',
                selected: _view == 'analyzed',
                onTap: () => setState(() => _view = 'analyzed'),
              ),
              _FilterChip(
                label: 'Other · excluded',
                selected: _view == 'other',
                onTap: () => setState(() => _view = 'other'),
              ),
              SizedBox(
                width: 290,
                child: TextField(
                  onChanged: (value) => setState(() => _search = value),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search calls',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: widget.onAdd,
                icon: const Icon(Icons.add),
                label: const Text('Add call record'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (visible.isEmpty)
            _EmptyList(
              icon: Icons.call_outlined,
              title: _view == 'other' ? 'No excluded calls' : 'No call records',
              detail: _view == 'other'
                  ? 'Calls from excluded numbers will be listed here without analysis.'
                  : 'Add an incoming or outgoing call summary to begin.',
              onAdd: _view == 'analyzed' ? widget.onAdd : null,
            )
          else
            ...visible.map(
              (doc) => _CallRecordCard(data: doc.data(), isOther: isOther(doc)),
            ),
        ],
      );
    },
  );
}

class _ExclusionSettings extends StatelessWidget {
  const _ExclusionSettings({
    required this.excludedSenders,
    required this.excludedNumbers,
    required this.onAddEmail,
    required this.onRemoveEmail,
    required this.onAddNumber,
    required this.onRemoveNumber,
  });

  final Set<String> excludedSenders;
  final Set<String> excludedNumbers;
  final ValueChanged<String> onAddEmail;
  final ValueChanged<String> onRemoveEmail;
  final ValueChanged<String> onAddNumber;
  final ValueChanged<String> onRemoveNumber;

  Future<String?> _prompt(
    BuildContext context,
    String label,
    TextInputType type,
  ) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Exclude $label'),
        content: TextField(
          controller: controller,
          keyboardType: type,
          autofocus: true,
          decoration: InputDecoration(labelText: label),
          onSubmitted: (value) => Navigator.pop(context, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Add exclusion'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
    children: [
      const _DataSourceNotice(
        icon: Icons.filter_alt_outlined,
        title: 'Excluded records go to “Other”',
        message: 'Excluded email addresses and phone numbers stay visible as simple records. Their discussion text is not shown in the analyzed view.',
      ),
      const SizedBox(height: 12),
      _ExclusionCard(
        title: 'Email addresses',
        subtitle: 'Mail from these addresses appears under Other mail.',
        icon: Icons.alternate_email,
        values: excludedSenders,
        onAdd: () async {
          final value = await _prompt(
            context,
            'Email address',
            TextInputType.emailAddress,
          );
          if (value != null && value.contains('@')) {
            onAddEmail(value.trim().toLowerCase());
          }
        },
        onRemove: onRemoveEmail,
      ),
      const SizedBox(height: 12),
      _ExclusionCard(
        title: 'Phone numbers',
        subtitle: 'Calls to or from these numbers appear under Other calls.',
        icon: Icons.phone_disabled_outlined,
        values: excludedNumbers,
        onAdd: () async {
          final value = await _prompt(
            context,
            'Phone number',
            TextInputType.phone,
          );
          if (value != null && _normalPhone(value).length >= 7) {
            onAddNumber(value.trim());
          }
        },
        onRemove: onRemoveNumber,
      ),
    ],
  );
}

class _ExclusionCard extends StatelessWidget {
  const _ExclusionCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.values,
    required this.onAdd,
    required this.onRemove,
  });
  final String title;
  final String subtitle;
  final IconData icon;
  final Set<String> values;
  final VoidCallback onAdd;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    Text(subtitle),
                  ],
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: onAdd,
                icon: const Icon(Icons.add),
                label: const Text('Add'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (values.isEmpty)
            const Text('No exclusions added.')
          else
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: values
                  .map(
                    (value) => InputChip(
                      label: Text(value),
                      onDeleted: () => onRemove(value),
                    ),
                  )
                  .toList(),
            ),
        ],
      ),
    ),
  );
}

class _EmailEntryDialog extends StatefulWidget {
  const _EmailEntryDialog({required this.excludedSenders});
  final Set<String> excludedSenders;

  @override
  State<_EmailEntryDialog> createState() => _EmailEntryDialogState();
}

class _EmailEntryDialogState extends State<_EmailEntryDialog> {
  final _formKey = GlobalKey<FormState>();
  final _counterpart = TextEditingController();
  final _subject = TextEditingController();
  final _preview = TextEditingController();
  final _summary = TextEditingController();
  String _mailbox = _adminMailboxes.first;
  String _direction = 'incoming';
  String _category = 'service';
  DateTime _receivedAt = DateTime.now();

  bool get _excluded =>
      widget.excludedSenders.contains(_counterpart.text.trim().toLowerCase());

  @override
  void dispose() {
    _counterpart.dispose();
    _subject.dispose();
    _preview.dispose();
    _summary.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _receivedAt,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (date != null && mounted) {
      setState(
        () => _receivedAt = DateTime(
          date.year,
          date.month,
          date.day,
          _receivedAt.hour,
          _receivedAt.minute,
        ),
      );
    }
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final excluded = _excluded;
    Navigator.pop(context, <String, dynamic>{
      'mailboxAddress': _mailbox,
      'counterpartAddress': _counterpart.text.trim().toLowerCase(),
      'direction': _direction,
      'subject': _subject.text.trim(),
      'bodyPreview': _preview.text.trim(),
      'recordClass': excluded ? 'other' : 'analyzed',
      'category': excluded ? 'other' : _category,
      'summary': excluded ? '' : _summary.text.trim(),
      'analysisStatus': excluded ? 'excluded' : 'manual',
      'receivedAt': Timestamp.fromDate(_receivedAt),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add email record'),
    content: SizedBox(
      width: 480,
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                value: _mailbox,
                decoration: const InputDecoration(labelText: 'Mailbox'),
                items: _adminMailboxes
                    .map(
                      (value) =>
                          DropdownMenuItem(value: value, child: Text(value)),
                    )
                    .toList(),
                onChanged: (value) =>
                    setState(() => _mailbox = value ?? _mailbox),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: _direction,
                decoration: const InputDecoration(labelText: 'Direction'),
                items: const [
                  DropdownMenuItem(value: 'incoming', child: Text('Received')),
                  DropdownMenuItem(value: 'outgoing', child: Text('Sent')),
                ],
                onChanged: (value) =>
                    setState(() => _direction = value ?? 'incoming'),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _counterpart,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Sender / recipient email',
                ),
                onChanged: (_) => setState(() {}),
                validator: (value) => value == null || !value.contains('@')
                    ? 'Enter a valid email address.'
                    : null,
              ),
              if (_excluded)
                const _InlineNotice(
                  text: 'This address is excluded. The message will be saved under Other without analysis.',
                ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _subject,
                decoration: const InputDecoration(labelText: 'Subject'),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter the email subject.'
                    : null,
              ),
              const SizedBox(height: 8),
              if (!_excluded) ...[
                DropdownButtonFormField<String>(
                  value: _category,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: _mailCategories.entries
                      .map(
                        (entry) => DropdownMenuItem(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                      )
                      .toList(),
                  onChanged: (value) =>
                      setState(() => _category = value ?? 'other'),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _summary,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Discussion summary / key points',
                    alignLabelWithHint: true,
                  ),
                  validator: (value) =>
                      !_excluded && (value == null || value.trim().isEmpty)
                      ? 'Add a brief summary.'
                      : null,
                ),
                const SizedBox(height: 8),
              ],
              TextFormField(
                controller: _preview,
                minLines: 2,
                maxLines: 5,
                decoration: InputDecoration(
                  labelText: _excluded
                      ? 'Simple mail preview'
                      : 'Mail excerpt (optional)',
                  alignLabelWithHint: true,
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _pickDate,
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text('Received ${_formatDate(_receivedAt)}'),
                ),
              ),
              const Text(
                'This is a manual entry. Live mailbox synchronization is not connected.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save email')),
    ],
  );
}

class _CallEntryDialog extends StatefulWidget {
  const _CallEntryDialog({required this.excludedNumbers});
  final Set<String> excludedNumbers;

  @override
  State<_CallEntryDialog> createState() => _CallEntryDialogState();
}

class _CallEntryDialogState extends State<_CallEntryDialog> {
  final _formKey = GlobalKey<FormState>();
  final _number = TextEditingController();
  final _contact = TextEditingController();
  final _summary = TextEditingController();
  String _direction = 'incoming';
  String _category = 'service';
  final _duration = TextEditingController();
  DateTime _callAt = DateTime.now();

  bool get _excluded =>
      widget.excludedNumbers.contains(_normalPhone(_number.text));

  @override
  void dispose() {
    _number.dispose();
    _contact.dispose();
    _summary.dispose();
    _duration.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _callAt,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (date != null && mounted) {
      setState(
        () => _callAt = DateTime(
          date.year,
          date.month,
          date.day,
          _callAt.hour,
          _callAt.minute,
        ),
      );
    }
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final excluded = _excluded;
    Navigator.pop(context, <String, dynamic>{
      'phoneNumber': _normalPhone(_number.text),
      'contactName': _contact.text.trim(),
      'direction': _direction,
      'durationSeconds': int.tryParse(_duration.text.trim()) ?? 0,
      'callAt': Timestamp.fromDate(_callAt),
      'recordClass': excluded ? 'other' : 'analyzed',
      'category': excluded ? 'other' : _category,
      'summary': excluded ? '' : _summary.text.trim(),
      'analysisStatus': excluded ? 'excluded' : 'manual',
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add phone call record'),
    content: SizedBox(
      width: 460,
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                value: _direction,
                decoration: const InputDecoration(labelText: 'Direction'),
                items: const [
                  DropdownMenuItem(value: 'incoming', child: Text('Incoming')),
                  DropdownMenuItem(value: 'outgoing', child: Text('Outgoing')),
                ],
                onChanged: (value) =>
                    setState(() => _direction = value ?? 'incoming'),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _number,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Phone number'),
                onChanged: (_) => setState(() {}),
                validator: (value) =>
                    value == null || _normalPhone(value).length < 7
                    ? 'Enter a valid phone number.'
                    : null,
              ),
              if (_excluded)
                const _InlineNotice(
                  text: 'This number is excluded. The call will be saved under Other without analysis.',
                ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _contact,
                decoration: const InputDecoration(
                  labelText: 'Contact name (optional)',
                ),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _duration,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Duration in seconds (optional)',
                ),
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (text.isNotEmpty && int.tryParse(text) == null) {
                    return 'Enter duration in seconds.';
                  }
                  return null;
                },
              ),
              if (!_excluded) ...[
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: _category,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: _mailCategories.entries
                      .map(
                        (entry) => DropdownMenuItem(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                      )
                      .toList(),
                  onChanged: (value) =>
                      setState(() => _category = value ?? 'other'),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _summary,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Discussion summary / key points',
                    alignLabelWithHint: true,
                  ),
                  validator: (value) =>
                      !_excluded && (value == null || value.trim().isEmpty)
                      ? 'Add a brief summary.'
                      : null,
                ),
              ],
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _pickDate,
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text('Call date ${_formatDate(_callAt)}'),
                ),
              ),
              const Text(
                'This stores call details and written notes only. It does not capture or transcribe audio.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save call')),
    ],
  );
}

class _EmailRecordCard extends StatelessWidget {
  const _EmailRecordCard({required this.data, required this.isOther});
  final Map<String, dynamic> data;
  final bool isOther;

  @override
  Widget build(BuildContext context) {
    final mailbox = '${data['mailboxAddress'] ?? ''}';
    final counterpart = '${data['counterpartAddress'] ?? 'Unknown address'}';
    final direction = data['direction'] == 'outgoing' ? 'Sent' : 'Received';
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        leading: CircleAvatar(
          child: Icon(
            isOther ? Icons.mail_outline : Icons.mark_email_read_outlined,
          ),
        ),
        title: Text(
          '${data['subject'] ?? 'No subject'}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        subtitle: Text(
          '$direction · $counterpart · $mailbox · ${_formatDate(_dateValue(data['receivedAt']))}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          const Divider(),
          if (!isOther) ...[
            _InfoLine(
              label: 'Category',
              value: _categoryName(data['category']),
            ),
            _InfoLine(
              label: 'Discussion summary',
              value: '${data['summary'] ?? ''}',
            ),
            if ('${data['bodyPreview'] ?? ''}'.trim().isNotEmpty)
              _InfoLine(
                label: 'Email excerpt',
                value: '${data['bodyPreview']}',
              ),
          ] else
            _InfoLine(
              label: 'Simple mail preview',
              value: '${data['bodyPreview'] ?? ''}'.trim().isEmpty
                  ? 'No preview saved.'
                  : '${data['bodyPreview']}',
            ),
        ],
      ),
    );
  }
}

class _CallRecordCard extends StatelessWidget {
  const _CallRecordCard({required this.data, required this.isOther});
  final Map<String, dynamic> data;
  final bool isOther;

  @override
  Widget build(BuildContext context) {
    final incoming = data['direction'] == 'incoming';
    final duration = data['durationSeconds'];
    final durationLabel = duration is num ? _duration(duration.toInt()) : '—';
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        leading: CircleAvatar(
          child: Icon(incoming ? Icons.call_received : Icons.call_made),
        ),
        title: Text(
          '${data['contactName'] ?? ''}'.trim().isEmpty
              ? '${data['phoneNumber'] ?? 'Unknown number'}'
              : '${data['contactName']} · ${data['phoneNumber'] ?? ''}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        subtitle: Text(
          '${incoming ? 'Incoming' : 'Outgoing'} · $durationLabel · ${_formatDate(_dateValue(data['callAt']))}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          const Divider(),
          if (!isOther) ...[
            _InfoLine(
              label: 'Category',
              value: _categoryName(data['category']),
            ),
            _InfoLine(
              label: data['transcript'] is String
                  ? 'Transcript preview'
                  : 'Discussion summary',
              value: '${data['summary'] ?? ''}',
            ),
            if ('${data['transcript'] ?? ''}'.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: SelectableText(
                  '${data['transcript']}',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            if (data['recordingName'] is String &&
                '${data['recordingName']}'.isNotEmpty)
              _InfoLine(
                label: 'Source recording',
                value: '${data['recordingName']}',
              ),
          ] else
            const _InfoLine(
              label: 'Analysis',
              value: 'Skipped because this number is excluded.',
            ),
        ],
      ),
    );
  }
}

class _DataSourceNotice extends StatelessWidget {
  const _DataSourceNotice({
    required this.icon,
    required this.title,
    required this.message,
  });
  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) => Card(
    color: Theme.of(context).colorScheme.secondaryContainer,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 3),
                Text(message),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _MetricRow extends StatelessWidget {
  const _MetricRow({required this.values});
  final List<(String, String, IconData)> values;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth >= 1050
          ? (constraints.maxWidth - 36) / 4
          : constraints.maxWidth >= 600
          ? (constraints.maxWidth - 12) / 2
          : constraints.maxWidth;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: values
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
                      item.$1,
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w900),
                    ),
                    subtitle: Text(item.$2),
                  ),
                ),
              ),
            )
            .toList(),
      );
    },
  );
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ChoiceChip(
    label: Text(label),
    selected: selected,
    onSelected: (_) => onTap(),
  );
}

class _EmptyList extends StatelessWidget {
  const _EmptyList({
    required this.icon,
    required this.title,
    required this.detail,
    required this.onAdd,
  });
  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 26),
      child: Column(
        children: [
          Icon(icon, size: 38, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 8),
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(detail, textAlign: TextAlign.center),
          if (onAdd != null) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add),
              label: const Text('Add a record'),
            ),
          ],
        ],
      ),
    ),
  );
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: Theme.of(context).colorScheme.primary,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 2),
        SelectableText(value.isEmpty ? '—' : value),
      ],
    ),
  );
}

class _InlineNotice extends StatelessWidget {
  const _InlineNotice({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(text),
    ),
  );
}

String _categoryName(Object? key) => _mailCategories['$key'] ?? 'Other';

Set<String> _stringSet(Object? value) {
  if (value is! Iterable) return <String>{};
  return value.whereType<String>().map((item) => item.trim()).toSet();
}

String _normalPhone(String value) => value.replaceAll(RegExp(r'[^0-9]'), '');

DateTime _dateValue(Object? value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  return DateTime.fromMillisecondsSinceEpoch(0);
}

String _formatDate(DateTime value) =>
    '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year}';

String _duration(int seconds) {
  final minutes = seconds ~/ 60;
  final remainder = seconds % 60;
  return minutes == 0
      ? '${remainder}s'
      : '$minutes:${remainder.toString().padLeft(2, '0')}';
}
