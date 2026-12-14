import 'pdf_download.dart';

import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:url_launcher/url_launcher.dart';

import 'trash_center.dart';

const echelbeeDriveWorkspaceUrl =
    'https://drive.google.com/drive/folders/13Nf67hvejvLbafYpAg31hPsg9gFxl0Y-';

Future<void> openEchelbeeDriveWorkspace() async {
  final opened = await launchUrl(
    Uri.parse(echelbeeDriveWorkspaceUrl),
    mode: LaunchMode.externalApplication,
  );
  if (!opened) throw StateError('The Google Drive folder could not be opened.');
}

class AdminProductCatalogPage extends StatefulWidget {
  const AdminProductCatalogPage({super.key, required this.administratorUid});

  final String administratorUid;

  @override
  State<AdminProductCatalogPage> createState() =>
      _AdminProductCatalogPageState();
}

class _AdminProductCatalogPageState extends State<AdminProductCatalogPage> {
  final _search = TextEditingController();
  String _division = 'All';
  bool _busy = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _editProduct({
    QueryDocumentSnapshot<Map<String, dynamic>>? document,
  }) async {
    final values = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _ProductEditor(initial: document?.data() ?? const {}),
    );
    if (values == null) return;
    setState(() {
      _busy = true;
    });
    try {
      final db = FirebaseFirestore.instance;
      final ref = document == null
          ? db.collection('salesProducts').doc()
          : db.collection('salesProducts').doc(document.id);
      final oldPrice = (document?.data()['unitPrice'] as num?)?.toDouble();
      final newPrice = (values['unitPrice'] as num).toDouble();
      final priceChanged = oldPrice != null && oldPrice != newPrice;
      final oldTax = _optionalNumber(document?.data()['taxRatePercent']);
      final newTax = _optionalNumber(values['taxRatePercent']);
      final taxChanged = document != null && oldTax != newTax;
      final productValues = Map<String, dynamic>.from(values)
        ..remove('priceChangeReason');
      final batch = db.batch();
      final eventRef = db.collection('salesProductEvents').doc();
      batch.set(ref, {
        ...productValues,
        'lastEventId': eventRef.id,
        if (document == null) 'isDeleted': false,
        'updatedByUid': widget.administratorUid,
        'updatedAt': FieldValue.serverTimestamp(),
        if (document == null) ...{
          'createdByUid': widget.administratorUid,
          'createdAt': FieldValue.serverTimestamp(),
        },
      }, SetOptions(merge: true));
      batch.set(eventRef, {
        'productId': ref.id,
        'eventType': document == null
            ? 'created'
            : priceChanged
            ? 'price_changed'
            : taxChanged
            ? 'tax_changed'
            : 'updated',
        'actorUid': widget.administratorUid,
        'details': document == null
            ? 'Catalog item created.'
            : (priceChanged || taxChanged)
            ? '${values['priceChangeReason'] ?? 'Price updated.'}'
            : 'Catalog details updated.',
        if (oldPrice != null) 'oldUnitPrice': oldPrice,
        'newUnitPrice': newPrice,
        if (document != null) 'oldTaxRatePercent': oldTax,
        'newTaxRatePercent': newTax,
        'createdAt': FieldValue.serverTimestamp(),
      });
      await batch.commit();
      _message(
        document == null ? 'Catalog item saved.' : 'Catalog item updated.',
      );
    } on FirebaseException catch (error) {
      _message(
        'Could not save the catalog item: ${error.message ?? error.code}',
      );
    } catch (error) {
      _message('Could not save the catalog item: $error');
    } finally {
      if (mounted)
        setState(() {
          _busy = false;
        });
    }
  }

  Future<void> _toggleActive(
    QueryDocumentSnapshot<Map<String, dynamic>> document,
    bool active,
  ) async {
    try {
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      final eventRef = db.collection('salesProductEvents').doc();
      batch.update(document.reference, {
        'isActive': active,
        'lastEventId': eventRef.id,
        'updatedByUid': widget.administratorUid,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      batch.set(eventRef, {
        'productId': document.id,
        'eventType': active ? 'reactivated' : 'retired',
        'actorUid': widget.administratorUid,
        'details': active
            ? 'Catalog item reactivated.'
            : 'Catalog item retired.',
        'oldUnitPrice': _number(document.data()['unitPrice']),
        'newUnitPrice': _number(document.data()['unitPrice']),
        'oldTaxRatePercent': _optionalNumber(document.data()['taxRatePercent']),
        'newTaxRatePercent': _optionalNumber(document.data()['taxRatePercent']),
        'createdAt': FieldValue.serverTimestamp(),
      });
      await batch.commit();
    } catch (error) {
      _message('Could not update catalog availability: $error');
    }
  }

  Future<void> _showHistory(
    QueryDocumentSnapshot<Map<String, dynamic>> document,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(
          'Price and change history · ${document.data()['name'] ?? 'Item'}',
        ),
        content: SizedBox(
          width: 500,
          height: 420,
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance
                .collection('salesProductEvents')
                .where('productId', isEqualTo: document.id)
                .orderBy('createdAt', descending: true)
                .limit(50)
                .snapshots(),
            builder: (context, snapshot) {
              if (snapshot.hasError)
                return const Text('History could not be loaded.');
              if (!snapshot.hasData)
                return const Center(child: CircularProgressIndicator());
              if (snapshot.data!.docs.isEmpty)
                return const Text('No change history is available.');
              return ListView(
                children: [
                  for (final event in snapshot.data!.docs)
                    ListTile(
                      leading: const Icon(Icons.history),
                      title: Text('${event.data()['eventType'] ?? 'change'}'),
                      subtitle: Text(
                        '${event.data()['details'] ?? ''}\n${_displayDate(event.data()['createdAt'])}',
                      ),
                      trailing: _productHistoryValue(event.data()).isEmpty
                          ? null
                          : Text(
                              _productHistoryValue(event.data()),
                              textAlign: TextAlign.right,
                            ),
                    ),
                ],
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _openDrive() async {
    try {
      await openEchelbeeDriveWorkspace();
    } catch (error) {
      _message('$error');
    }
  }

  void _message(String value) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(value)));
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Search products and services',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: _busy ? null : _openDrive,
                  tooltip: 'Open Echelbee-FSM Drive folder',
                  icon: const Icon(Icons.folder_open_outlined),
                ),
                IconButton.filledTonal(
                  onPressed: _busy ? null : () => _editProduct(),
                  tooltip: 'Add catalog item',
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: 8,
                children: [
                  for (final option in ['All', 'MFD', 'IT'])
                    ChoiceChip(
                      label: Text(option),
                      selected: _division == option,
                      onSelected: (_) => setState(() {
                        _division = option;
                      }),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      Expanded(
        child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('salesProducts')
              .where('isDeleted', isEqualTo: false)
              .orderBy('updatedAt', descending: true)
              .snapshots(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const _CommerceUnavailable(
                message: 'The catalog is unavailable until the prepared Phase 3 Firestore rules are published.',
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final search = _search.text.trim().toLowerCase();
            final products = snapshot.data!.docs.where((document) {
              final data = document.data();
              final division = '${data['division'] ?? ''}';
              final searchable = [
                data['name'],
                data['sku'],
                data['description'],
                division,
              ].join(' ').toLowerCase();
              return (_division == 'All' || division == _division) &&
                  searchable.contains(search);
            }).toList();
            if (products.isEmpty) {
              return _CommerceEmpty(
                icon: Icons.inventory_2_outlined,
                title: 'No catalog items yet',
                message: 'Add Admin-approved MFD or IT products and services. Prices and tax rates are entered by you; the system does not invent them.',
                actionLabel: 'Add first item',
                onAction: _busy ? null : () => _editProduct(),
              );
            }
            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              itemCount: products.length,
              itemBuilder: (context, index) {
                final document = products[index];
                final data = document.data();
                final price = _number(data['unitPrice']);
                final tax = _optionalNumber(data['taxRatePercent']);
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                    child: Row(
                      children: [
                        CircleAvatar(
                          child: Icon(
                            data['division'] == 'MFD'
                                ? Icons.print_outlined
                                : Icons.devices_outlined,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${data['name'] ?? 'Catalog item'}',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              Text(
                                '${data['division'] ?? 'MFD'} · ${data['unit'] ?? 'unit'} · INR ${_money(price)}',
                              ),
                              Text(
                                tax == null
                                    ? 'Tax rate not configured'
                                    : 'Tax rate · ${_money(tax)}%',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              if ('${data['sku'] ?? ''}'.trim().isNotEmpty)
                                Text('SKU · ${data['sku']}'),
                              if ('${data['description'] ?? ''}'
                                  .trim()
                                  .isNotEmpty)
                                Text('${data['description']}'),
                            ],
                          ),
                        ),
                        Column(
                          children: [
                            Switch.adaptive(
                              value: data['isActive'] != false,
                              onChanged: _busy
                                  ? null
                                  : (value) => _toggleActive(document, value),
                            ),
                            Text(
                              data['isActive'] == false ? 'Retired' : 'Active',
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ],
                        ),
                        PopupMenuButton<String>(
                          onSelected: (choice) {
                            if (choice == 'edit')
                              _editProduct(document: document);
                            if (choice == 'history') _showHistory(document);
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'edit',
                              child: Text('Edit item'),
                            ),
                            PopupMenuItem(
                              value: 'history',
                              child: Text('View change history'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    ],
  );
}

class _ProductEditor extends StatefulWidget {
  const _ProductEditor({required this.initial});
  final Map<String, dynamic> initial;

  @override
  State<_ProductEditor> createState() => _ProductEditorState();
}

class _ProductEditorState extends State<_ProductEditor> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _sku;
  late final TextEditingController _description;
  late final TextEditingController _unit;
  late final TextEditingController _price;
  late final TextEditingController _tax;
  late final TextEditingController _reason;
  late String _division;
  late bool _active;

  @override
  void initState() {
    super.initState();
    final data = widget.initial;
    _name = TextEditingController(text: '${data['name'] ?? ''}');
    _sku = TextEditingController(text: '${data['sku'] ?? ''}');
    _description = TextEditingController(text: '${data['description'] ?? ''}');
    _unit = TextEditingController(text: '${data['unit'] ?? 'unit'}');
    _price = TextEditingController(text: '${data['unitPrice'] ?? ''}');
    _tax = TextEditingController(text: '${data['taxRatePercent'] ?? ''}');
    _reason = TextEditingController();
    _division = '${data['division'] ?? 'MFD'}';
    _active = data['isActive'] != false;
  }

  @override
  void dispose() {
    for (final controller in [
      _name,
      _sku,
      _description,
      _unit,
      _price,
      _tax,
      _reason,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _validateNumber(String? text, {bool optional = false, double? max}) {
    final value = (text ?? '').trim();
    if (optional && value.isEmpty) return null;
    final parsed = double.tryParse(value.replaceAll(',', ''));
    if (parsed == null || parsed < 0 || (max != null && parsed > max)) {
      return max == null
          ? 'Enter a valid non-negative number.'
          : 'Enter a number from 0 to $max.';
    }
    return null;
  }

  void _save() {
    if (!(_form.currentState?.validate() ?? false)) return;
    final oldPrice = _optionalNumber(widget.initial['unitPrice']);
    final newPrice = _number(_price.text);
    final changed = oldPrice != null && oldPrice != newPrice;
    final oldTax = _optionalNumber(widget.initial['taxRatePercent']);
    final newTax = _optionalNumber(_tax.text);
    final taxChanged = widget.initial.isNotEmpty && oldTax != newTax;
    if ((changed || taxChanged) && _reason.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add a reason for this price or tax change.'),
        ),
      );
      return;
    }
    Navigator.pop(context, {
      'name': _name.text.trim(),
      'sku': _sku.text.trim(),
      'description': _description.text.trim(),
      'unit': _unit.text.trim(),
      'division': _division,
      'currency': 'INR',
      'unitPrice': newPrice,
      'taxRatePercent': _tax.text.trim().isEmpty ? null : _number(_tax.text),
      'isActive': _active,
      'priceChangeReason': _reason.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.initial.isEmpty ? 'Add catalog item' : 'Edit catalog item',
    ),
    content: SizedBox(
      width: 500,
      child: Form(
        key: _form,
        child: ListView(
          shrinkWrap: true,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _division,
              decoration: const InputDecoration(labelText: 'Division'),
              items: const [
                DropdownMenuItem(value: 'MFD', child: Text('MFD')),
                DropdownMenuItem(value: 'IT', child: Text('IT')),
              ],
              onChanged: (value) => setState(() {
                _division = value ?? 'MFD';
              }),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(
                labelText: 'Product / service name',
              ),
              validator: (value) => (value ?? '').trim().isEmpty
                  ? 'Enter a product or service name.'
                  : null,
            ),
            TextFormField(
              controller: _sku,
              decoration: const InputDecoration(
                labelText: 'Model / SKU (optional)',
              ),
            ),
            TextFormField(
              controller: _description,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Description / specification',
              ),
            ),
            TextFormField(
              controller: _unit,
              decoration: const InputDecoration(
                labelText: 'Unit (e.g. each, month, service)',
              ),
              validator: (value) =>
                  (value ?? '').trim().isEmpty ? 'Enter a unit.' : null,
            ),
            TextFormField(
              controller: _price,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Approved unit price (INR)',
              ),
              validator: (value) => _validateNumber(value),
            ),
            TextFormField(
              controller: _tax,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Tax rate percent (leave blank if not confirmed)',
              ),
              validator: (value) =>
                  _validateNumber(value, optional: true, max: 100),
            ),
            if (widget.initial.isNotEmpty)
              TextFormField(
                controller: _reason,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText:
                      'Reason for change (required if price or tax changes)',
                ),
              ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: _active,
              onChanged: (value) => setState(() {
                _active = value;
              }),
              title: const Text('Available for new draft quotations'),
            ),
            const Text(
              'Prices and tax values are Admin-entered. Changes are recorded in the catalog history.',
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save item')),
    ],
  );
}

class AdminSalesQuotesPage extends StatefulWidget {
  const AdminSalesQuotesPage({super.key, required this.administratorUid});
  final String administratorUid;

  @override
  State<AdminSalesQuotesPage> createState() => _AdminSalesQuotesPageState();
}

class _AdminSalesQuotesPageState extends State<AdminSalesQuotesPage> {
  bool _busy = false;

  Future<void> _editQuote({
    QueryDocumentSnapshot<Map<String, dynamic>>? document,
  }) async {
    final values = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _QuoteEditor(initial: document?.data() ?? const {}),
    );
    if (values == null) return;
    setState(() {
      _busy = true;
    });
    try {
      final db = FirebaseFirestore.instance;
      final ref = document == null
          ? db.collection('salesQuotations').doc()
          : db.collection('salesQuotations').doc(document.id);
      final eventRef = db.collection('salesQuotationEvents').doc();
      await db.runTransaction((transaction) async {
        final latest = await transaction.get(ref);
        final current = latest.data();
        if (latest.exists && current?['status'] != 'Draft') {
          throw StateError('Only draft quotations can be edited.');
        }
        final nextVersion =
            ((current?['versionNumber'] as num?)?.toInt() ?? 0) + 1;
        final quoteNumber =
            '${current?['quoteNumber'] ?? values['quoteNumber'] ?? _draftNumber(ref.id)}';
        final versionRef = db
            .collection('salesQuotationVersions')
            .doc('${ref.id}_v$nextVersion');
        final record = <String, dynamic>{
          ...values,
          'quoteNumber': quoteNumber,
          'status': 'Draft',
          'versionNumber': nextVersion,
          'versionDocumentId': versionRef.id,
          'lastEventId': eventRef.id,
          'isDeleted': false,
          'updatedByUid': widget.administratorUid,
          'updatedAt': FieldValue.serverTimestamp(),
          if (!latest.exists) ...{
            'createdByUid': widget.administratorUid,
            'createdAt': FieldValue.serverTimestamp(),
          },
        };
        transaction.set(ref, record, SetOptions(merge: true));
        transaction.set(versionRef, {
          'quoteId': ref.id,
          'quoteNumber': quoteNumber,
          'versionNumber': nextVersion,
          'snapshot': {
            ...values,
            'quoteNumber': quoteNumber,
            'status': 'Draft',
            'versionNumber': nextVersion,
          },
          'createdByUid': widget.administratorUid,
          'createdAt': FieldValue.serverTimestamp(),
        });
        transaction.set(eventRef, {
          'quoteId': ref.id,
          'eventType': latest.exists ? 'draft_updated' : 'draft_created',
          'versionNumber': nextVersion,
          'fromStatus': '${current?['status'] ?? ''}',
          'toStatus': 'Draft',
          'actorUid': widget.administratorUid,
          'details': 'Draft version $nextVersion saved.',
          'createdAt': FieldValue.serverTimestamp(),
        });
      });
      _message(
        document == null
            ? 'Draft quotation saved.'
            : 'New draft version saved.',
      );
    } on FirebaseException catch (error) {
      _message(
        'Could not save the draft quotation: ${error.message ?? error.code}',
      );
    } catch (error) {
      _message('Could not save the draft quotation: $error');
    } finally {
      if (mounted)
        setState(() {
          _busy = false;
        });
    }
  }

  Future<void> _downloadDraft(Map<String, dynamic> quote) async {
    try {
      final bytes = await buildSalesQuoteDraftPdf(quote);
      final name = '${quote['quoteNumber'] ?? 'sales_quote'}'.replaceAll(
        RegExp(r'[^A-Za-z0-9_-]'),
        '_',
      );
      if (!mounted) return;
      await saveAndOfferPdf(
        context,
        name: name,
        bytes: Uint8List.fromList(bytes),
      );
      _message(
        'Draft PDF downloaded. Upload it to the Drive workspace after review.',
      );
    } catch (error) {
      _message('Could not create the draft PDF: $error');
    }
  }

  Future<void> _moveToTrash(
    QueryDocumentSnapshot<Map<String, dynamic>> document,
  ) async {
    final data = document.data();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Move this draft to Trash?'),
        content: const Text('It can be restored for 60 days.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Move to Trash'),
          ),
        ],
      ),
    );
    if (accepted != true) return;
    try {
      await TrashArchiveService.moveToTrash(
        sourceCollection: 'salesQuotations',
        sourceId: document.id,
        itemType: 'Draft quotation',
        displayName: '${data['quoteNumber'] ?? 'Draft quotation'}',
        displayDetails:
            '${data['organizationName'] ?? ''} · ${data['division'] ?? ''}',
        administratorUid: widget.administratorUid,
      );
      _message('Draft moved to Trash.');
    } catch (error) {
      _message('Could not move the draft to Trash: $error');
    }
  }

  Future<void> _openDrive() async {
    try {
      await openEchelbeeDriveWorkspace();
    } catch (error) {
      _message('$error');
    }
  }

  Future<void> _showQuoteHistory(
    QueryDocumentSnapshot<Map<String, dynamic>> document,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Draft versions · ${document.data()['quoteNumber'] ?? ''}'),
        content: SizedBox(
          width: 500,
          height: 420,
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance
                .collection('salesQuotationVersions')
                .where('quoteId', isEqualTo: document.id)
                .orderBy('versionNumber', descending: true)
                .snapshots(),
            builder: (context, snapshot) {
              if (snapshot.hasError)
                return const Text('Draft history could not be loaded.');
              if (!snapshot.hasData)
                return const Center(child: CircularProgressIndicator());
              if (snapshot.data!.docs.isEmpty)
                return const Text('No saved versions are available.');
              return ListView(
                children: [
                  for (final version in snapshot.data!.docs)
                    ListTile(
                      leading: const Icon(Icons.history),
                      title: Text(
                        'Version ${version.data()['versionNumber'] ?? '?'} · Draft',
                      ),
                      subtitle: Text(_displayDate(version.data()['createdAt'])),
                    ),
                ],
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void _message(String value) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(value)));
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Drafts can be edited and saved as immutable snapshots. Issued quotations are not enabled until the approved format and terms are configured.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            IconButton(
              onPressed: _busy ? null : _openDrive,
              tooltip: 'Open Echelbee-FSM Drive folder',
              icon: const Icon(Icons.folder_open_outlined),
            ),
            FilledButton.tonalIcon(
              onPressed: _busy ? null : () => _editQuote(),
              icon: const Icon(Icons.add),
              label: const Text('New draft'),
            ),
          ],
        ),
      ),
      Expanded(
        child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('salesQuotations')
              .where('isDeleted', isEqualTo: false)
              .orderBy('updatedAt', descending: true)
              .snapshots(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const _CommerceUnavailable(
                message: 'Draft quotations are unavailable until the prepared Phase 3 Firestore rules are published.',
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final docs = snapshot.data!.docs;
            final active = docs
                .where((doc) => doc.data()['isDeleted'] != true)
                .toList();
            if (active.isEmpty) {
              return _CommerceEmpty(
                icon: Icons.request_quote_outlined,
                title: 'No draft quotations yet',
                message: 'Add product prices and a lead, then create an internal draft. No draft can be issued as the final customer quotation yet.',
                actionLabel: 'Create draft',
                onAction: _busy ? null : () => _editQuote(),
              );
            }
            final totalDraftValue = active.fold<double>(
              0,
              (total, doc) => total + _number(doc.data()['grandTotal']),
            );
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              children: [
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.receipt_long_outlined),
                    title: Text('${active.length} draft quotation(s)'),
                    subtitle: Text(
                      'Configured draft values · INR ${_money(totalDraftValue)}',
                    ),
                  ),
                ),
                for (final document in active)
                  _QuoteCard(
                    document: document,
                    onOpen: () => _openQuote(document),
                    onEdit: () => _editQuote(document: document),
                    onDownload: () => _downloadDraft(document.data()),
                    onTrash: () => _moveToTrash(document),
                  ),
              ],
            );
          },
        ),
      ),
    ],
  );

  Future<void> _openQuote(
    QueryDocumentSnapshot<Map<String, dynamic>> document,
  ) async {
    final action = await showDialog<String>(
      context: context,
      builder: (context) {
        final data = document.data();
        final items = (data['items'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList();
        return AlertDialog(
          title: Text('${data['quoteNumber'] ?? 'Draft quotation'}'),
          content: SizedBox(
            width: 560,
            child: ListView(
              shrinkWrap: true,
              children: [
                Text(
                  '${data['organizationName'] ?? 'Lead pending'} · ${data['division'] ?? ''}',
                ),
                Text('Draft version ${data['versionNumber'] ?? 1}'),
                const Divider(),
                for (final item in items)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${item['name'] ?? 'Item'}'),
                    subtitle: Text(
                      '${_money(_number(item['quantity']))} ${item['unit'] ?? ''} × INR ${_money(_number(item['unitPrice']))}',
                    ),
                    trailing: Text(
                      'INR ${_money(_number(item['lineSubtotal']))}',
                    ),
                  ),
                const Divider(),
                _quoteSummary(data),
                if ('${data['paymentTerms'] ?? ''}'.isNotEmpty)
                  Text('Payment terms: ${data['paymentTerms']}'),
                if ('${data['deliveryTerms'] ?? ''}'.isNotEmpty)
                  Text('Delivery: ${data['deliveryTerms']}'),
                if ('${data['warrantyTerms'] ?? ''}'.isNotEmpty)
                  Text('Warranty: ${data['warrantyTerms']}'),
                const SizedBox(height: 12),
                const Text(
                  'Internal draft only. Confirm the official quotation template, numbering, tax wording, payment terms, and approval authority before sending to a customer.',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
            TextButton.icon(
              onPressed: () => Navigator.pop(context, 'history'),
              icon: const Icon(Icons.history),
              label: const Text('Version history'),
            ),
            TextButton.icon(
              onPressed: () => Navigator.pop(context, 'drive'),
              icon: const Icon(Icons.folder_open_outlined),
              label: const Text('Drive'),
            ),
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(context, 'pdf'),
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('Download draft PDF'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, 'edit'),
              child: const Text('Edit draft'),
            ),
          ],
        );
      },
    );
    if (!mounted) return;
    switch (action) {
      case 'edit':
        await _editQuote(document: document);
        break;
      case 'pdf':
        await _downloadDraft(document.data());
        break;
      case 'drive':
        await _openDrive();
        break;
      case 'history':
        await _showQuoteHistory(document);
        break;
    }
  }
}

class _QuoteEditor extends StatefulWidget {
  const _QuoteEditor({required this.initial});
  final Map<String, dynamic> initial;

  @override
  State<_QuoteEditor> createState() => _QuoteEditorState();
}

class _QuoteEditorState extends State<_QuoteEditor> {
  final _form = GlobalKey<FormState>();
  final _discount = TextEditingController(text: '0');
  final _paymentTerms = TextEditingController();
  final _deliveryTerms = TextEditingController();
  final _warrantyTerms = TextEditingController();
  final _driveLink = TextEditingController(text: echelbeeDriveWorkspaceUrl);
  final _notes = TextEditingController();
  final List<_QuoteLineDraft> _lines = [];
  late final Future<
    ({
      List<QueryDocumentSnapshot<Map<String, dynamic>>> leads,
      List<QueryDocumentSnapshot<Map<String, dynamic>>> products,
    })
  >
  _references;
  String? _leadId;
  String _division = 'MFD';
  DateTime? _validUntil;

  @override
  void initState() {
    super.initState();
    final data = widget.initial;
    _discount.text = '${data['discountAmount'] ?? 0}';
    _paymentTerms.text = '${data['paymentTerms'] ?? ''}';
    _deliveryTerms.text = '${data['deliveryTerms'] ?? ''}';
    _warrantyTerms.text = '${data['warrantyTerms'] ?? ''}';
    _driveLink.text = '${data['driveFolderUrl'] ?? echelbeeDriveWorkspaceUrl}';
    _notes.text = '${data['notes'] ?? ''}';
    _leadId = '${data['leadId'] ?? ''}'.isEmpty ? null : '${data['leadId']}';
    _division = '${data['division'] ?? 'MFD'}';
    _validUntil = _date(data['validUntilAt']);
    for (final raw in (data['items'] as List<dynamic>? ?? const [])) {
      if (raw is Map)
        _lines.add(_QuoteLineDraft.fromMap(Map<String, dynamic>.from(raw)));
    }
    if (_lines.isEmpty) _lines.add(_QuoteLineDraft());
    _references = _loadReferences();
  }

  Future<
    ({
      List<QueryDocumentSnapshot<Map<String, dynamic>>> leads,
      List<QueryDocumentSnapshot<Map<String, dynamic>>> products,
    })
  >
  _loadReferences() async {
    final db = FirebaseFirestore.instance;
    final results = await Future.wait([
      db
          .collection('salesLeads')
          .where('isDeleted', isEqualTo: false)
          .orderBy('updatedAt', descending: true)
          .get(),
      db
          .collection('salesProducts')
          .where('isDeleted', isEqualTo: false)
          .orderBy('updatedAt', descending: true)
          .get(),
    ]);
    return (leads: results[0].docs, products: results[1].docs);
  }

  @override
  void dispose() {
    for (final controller in [
      _discount,
      _paymentTerms,
      _deliveryTerms,
      _warrantyTerms,
      _driveLink,
      _notes,
    ]) {
      controller.dispose();
    }
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  Future<void> _chooseValidity() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _validUntil ?? now.add(const Duration(days: 30)),
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 5),
    );
    if (date != null)
      setState(() {
        _validUntil = date;
      });
  }

  void _addLine() => setState(() => _lines.add(_QuoteLineDraft()));

  void _removeLine(int index) {
    if (_lines.length <= 1) return;
    final removed = _lines.removeAt(index);
    removed.dispose();
    setState(() {});
  }

  String? _validateNumeric(
    String? value, {
    bool positive = false,
    double? max,
  }) {
    final parsed = double.tryParse((value ?? '').trim().replaceAll(',', ''));
    if (parsed == null ||
        parsed < (positive ? 0.000001 : 0) ||
        (max != null && parsed > max)) {
      return max == null
          ? 'Enter a valid non-negative number.'
          : 'Enter a number from 0 to $max.';
    }
    return null;
  }

  List<Map<String, dynamic>> _buildItems(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> products,
  ) {
    final productMap = {
      for (final product in products) product.id: product.data(),
    };
    final rawItems = <Map<String, dynamic>>[];
    for (final line in _lines) {
      final product = productMap[line.productId];
      final quantity = _number(line.quantity.text);
      final unitPrice = _number(line.unitPrice.text);
      final taxRate = _optionalNumber(line.taxRate.text);
      final subtotal = _roundMoney(quantity * unitPrice);
      rawItems.add({
        'productId': line.productId,
        'name': '${product?['name'] ?? line.savedName ?? 'Catalog item'}',
        'sku': '${product?['sku'] ?? line.savedSku ?? ''}',
        'description':
            '${product?['description'] ?? line.savedDescription ?? ''}',
        'unit': '${product?['unit'] ?? line.savedUnit ?? 'unit'}',
        'quantity': quantity,
        'unitPrice': unitPrice,
        'taxRatePercent': taxRate,
        'lineSubtotal': subtotal,
      });
    }
    return rawItems;
  }

  void _save(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> leads,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> products,
  ) {
    if (!(_form.currentState?.validate() ?? false)) return;
    final lead = leads.where((item) => item.id == _leadId).firstOrNull;
    if (lead == null) {
      _message('Choose a sales lead for this draft.');
      return;
    }
    final items = _buildItems(products);
    final subtotal = _roundMoney(
      items.fold<double>(0, (sum, item) => sum + _number(item['lineSubtotal'])),
    );
    final discount = _number(_discount.text);
    if (discount > subtotal) {
      _message('Discount cannot exceed the line subtotal.');
      return;
    }
    final taxPending = items.any((item) => item['taxRatePercent'] == null);
    final discountRatio = subtotal == 0 ? 0 : discount / subtotal;
    var taxTotal = 0.0;
    for (final item in items) {
      final rate = _optionalNumber(item['taxRatePercent']);
      if (rate == null) continue;
      final taxable = _number(item['lineSubtotal']) * (1 - discountRatio);
      taxTotal += taxable * rate / 100;
    }
    taxTotal = _roundMoney(taxTotal);
    final grandTotal = taxPending
        ? null
        : _roundMoney(subtotal - discount + taxTotal);
    final leadData = lead.data();
    Navigator.pop(context, {
      'quoteNumber': '${widget.initial['quoteNumber'] ?? ''}'.isEmpty
          ? null
          : widget.initial['quoteNumber'],
      'leadId': lead.id,
      'organizationName': '${leadData['organizationName'] ?? ''}',
      'customerId': leadData['convertedCustomerId'],
      'division': _division,
      'status': 'Draft',
      'items': items,
      'currency': 'INR',
      'subtotal': subtotal,
      'discountAmount': discount,
      'taxAmount': taxTotal,
      'taxPending': taxPending,
      'grandTotal': grandTotal,
      'validUntilAt': _validUntil == null
          ? null
          : Timestamp.fromDate(_validUntil!),
      'validUntilDate': _validUntil == null ? '' : _dateKey(_validUntil!),
      'paymentTerms': _paymentTerms.text.trim(),
      'deliveryTerms': _deliveryTerms.text.trim(),
      'warrantyTerms': _warrantyTerms.text.trim(),
      'driveFolderUrl': _driveLink.text.trim(),
      'notes': _notes.text.trim(),
      'templateStatus': 'generic_internal_draft_pending_approved_template',
    });
  }

  void _message(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _references,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return AlertDialog(
          title: const Text('New draft quotation'),
          content: Text(
            'Leads and catalog items could not be loaded: ${snapshot.error}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        );
      }
      if (!snapshot.hasData) {
        return const AlertDialog(
          title: Text('New draft quotation'),
          content: SizedBox(
            height: 80,
            child: Center(child: CircularProgressIndicator()),
          ),
        );
      }
      final leads = snapshot.data!.leads;
      final eligibleLeads = leads.where((lead) {
        final stage = '${lead.data()['stage'] ?? ''}';
        return !{'Lost', 'Do Not Contact'}.contains(stage) ||
            lead.id == _leadId;
      }).toList();
      final products = snapshot.data!.products;
      final existingProductIds = _lines
          .map((line) => line.productId)
          .whereType<String>()
          .toSet();
      final availableProducts = products
          .where(
            (doc) =>
                doc.data()['isActive'] != false ||
                existingProductIds.contains(doc.id),
          )
          .toList();
      return AlertDialog(
        title: Text(
          widget.initial.isEmpty
              ? 'New draft quotation'
              : 'Edit draft quotation',
        ),
        content: SizedBox(
          width: 700,
          child: Form(
            key: _form,
            child: ListView(
              shrinkWrap: true,
              children: [
                if (eligibleLeads.isEmpty || availableProducts.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text(
                      'Add at least one lead and one active catalog item before creating a quotation draft.',
                    ),
                  ),
                DropdownButtonFormField<String>(
                  initialValue: eligibleLeads.any((lead) => lead.id == _leadId)
                      ? _leadId
                      : null,
                  decoration: const InputDecoration(
                    labelText: 'Lead / customer',
                  ),
                  items: eligibleLeads.map((lead) {
                    final data = lead.data();
                    return DropdownMenuItem(
                      value: lead.id,
                      child: Text(
                        '${data['organizationName'] ?? 'Lead'} · ${data['division'] ?? ''}',
                      ),
                    );
                  }).toList(),
                  onChanged: (value) {
                    setState(() {
                      _leadId = value;
                      final lead = eligibleLeads
                          .where((item) => item.id == value)
                          .firstOrNull;
                      final division = '${lead?.data()['division'] ?? ''}';
                      if (division == 'MFD' || division == 'IT')
                        _division = division;
                    });
                  },
                  validator: (value) => value == null ? 'Choose a lead.' : null,
                ),
                DropdownButtonFormField<String>(
                  initialValue: _division,
                  decoration: const InputDecoration(
                    labelText: 'Business division',
                  ),
                  items: const [
                    DropdownMenuItem(value: 'MFD', child: Text('MFD')),
                    DropdownMenuItem(value: 'IT', child: Text('IT')),
                  ],
                  onChanged: (value) => setState(() {
                    _division = value ?? 'MFD';
                  }),
                ),
                const SizedBox(height: 8),
                for (var index = 0; index < _lines.length; index++)
                  _QuoteLineCard(
                    key: ObjectKey(_lines[index]),
                    line: _lines[index],
                    products: availableProducts,
                    onChanged: () => setState(() {}),
                    onRemove: _lines.length == 1
                        ? null
                        : () => _removeLine(index),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: _addLine,
                    icon: const Icon(Icons.add),
                    label: const Text('Add another line'),
                  ),
                ),
                TextFormField(
                  controller: _discount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Discount amount (INR, defaults to zero)',
                  ),
                  validator: _validateNumeric,
                ),
                OutlinedButton.icon(
                  onPressed: _chooseValidity,
                  icon: const Icon(Icons.calendar_month_outlined),
                  label: Text(
                    _validUntil == null
                        ? 'Choose validity date (optional)'
                        : 'Valid until · ${_dateKey(_validUntil!)}',
                  ),
                ),
                TextFormField(
                  controller: _paymentTerms,
                  decoration: const InputDecoration(
                    labelText:
                        'Payment terms (optional; enter approved terms only)',
                  ),
                ),
                TextFormField(
                  controller: _deliveryTerms,
                  decoration: const InputDecoration(
                    labelText: 'Delivery / installation terms (optional)',
                  ),
                ),
                TextFormField(
                  controller: _warrantyTerms,
                  decoration: const InputDecoration(
                    labelText: 'Warranty terms (optional)',
                  ),
                ),
                TextFormField(
                  controller: _driveLink,
                  decoration: const InputDecoration(
                    labelText: 'Drive folder / document link',
                  ),
                  validator: _validateDriveLink,
                ),
                TextFormField(
                  controller: _notes,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Internal notes',
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'This is an internal draft PDF. It cannot be marked approved or issued until the company quotation format, numbering, tax wording, and authority rules are supplied.',
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => _save(eligibleLeads, availableProducts),
            child: const Text('Save draft'),
          ),
        ],
      );
    },
  );

  String? _validateDriveLink(String? value) {
    final input = (value ?? '').trim();
    if (input.isEmpty) return null;
    final uri = Uri.tryParse(input);
    if (uri == null ||
        uri.scheme != 'https' ||
        !{
          'drive.google.com',
          'docs.google.com',
        }.contains(uri.host.toLowerCase())) {
      return 'Use a secure Google Drive or Google Docs link.';
    }
    return null;
  }
}

class _QuoteLineDraft {
  _QuoteLineDraft({
    this.productId,
    String quantity = '1',
    String unitPrice = '',
    String taxRate = '',
    this.savedName,
    this.savedSku,
    this.savedDescription,
    this.savedUnit,
  }) : quantity = TextEditingController(text: quantity),
       unitPrice = TextEditingController(text: unitPrice),
       taxRate = TextEditingController(text: taxRate);

  factory _QuoteLineDraft.fromMap(Map<String, dynamic> data) => _QuoteLineDraft(
    productId: '${data['productId'] ?? ''}'.isEmpty
        ? null
        : '${data['productId']}',
    quantity: '${data['quantity'] ?? 1}',
    unitPrice: '${data['unitPrice'] ?? ''}',
    taxRate: '${data['taxRatePercent'] ?? ''}',
    savedName: '${data['name'] ?? ''}',
    savedSku: '${data['sku'] ?? ''}',
    savedDescription: '${data['description'] ?? ''}',
    savedUnit: '${data['unit'] ?? ''}',
  );

  String? productId;
  final TextEditingController quantity;
  final TextEditingController unitPrice;
  final TextEditingController taxRate;
  final String? savedName;
  final String? savedSku;
  final String? savedDescription;
  final String? savedUnit;

  void dispose() {
    quantity.dispose();
    unitPrice.dispose();
    taxRate.dispose();
  }
}

class _QuoteLineCard extends StatelessWidget {
  const _QuoteLineCard({
    super.key,
    required this.line,
    required this.products,
    required this.onChanged,
    required this.onRemove,
  });

  final _QuoteLineDraft line;
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> products;
  final VoidCallback onChanged;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.symmetric(vertical: 5),
    child: Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: products.any((doc) => doc.id == line.productId)
                      ? line.productId
                      : null,
                  decoration: const InputDecoration(
                    labelText: 'Product / service',
                  ),
                  items: products.map((doc) {
                    final data = doc.data();
                    return DropdownMenuItem(
                      value: doc.id,
                      child: Text(
                        '${data['name'] ?? 'Item'} · ${data['division'] ?? ''}',
                      ),
                    );
                  }).toList(),
                  onChanged: (value) {
                    line.productId = value;
                    final product = products
                        .where((doc) => doc.id == value)
                        .firstOrNull
                        ?.data();
                    if (product != null) {
                      line.unitPrice.text = '${product['unitPrice'] ?? ''}';
                      line.taxRate.text = '${product['taxRatePercent'] ?? ''}';
                    }
                    onChanged();
                  },
                  validator: (value) =>
                      value == null ? 'Choose a catalog item.' : null,
                ),
              ),
              IconButton(
                onPressed: onRemove,
                tooltip: 'Remove line',
                icon: const Icon(Icons.remove_circle_outline),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: line.quantity,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(labelText: 'Quantity'),
                  validator: (value) => _validateDecimal(value, positive: true),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: TextFormField(
                  controller: line.unitPrice,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Unit price (INR)',
                  ),
                  validator: (value) => _validateDecimal(value),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: TextFormField(
                  controller: line.taxRate,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Tax % (optional)',
                  ),
                  validator: (value) =>
                      _validateDecimal(value, optional: true, max: 100),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _QuoteCard extends StatelessWidget {
  const _QuoteCard({
    required this.document,
    required this.onOpen,
    required this.onEdit,
    required this.onDownload,
    required this.onTrash,
  });
  final QueryDocumentSnapshot<Map<String, dynamic>> document;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onDownload;
  final VoidCallback onTrash;

  @override
  Widget build(BuildContext context) {
    final data = document.data();
    final total = data['grandTotal'] == null
        ? 'Tax not configured'
        : 'INR ${_money(_number(data['grandTotal']))}';
    return Card(
      child: ListTile(
        onTap: onOpen,
        leading: const CircleAvatar(child: Icon(Icons.request_quote_outlined)),
        title: Text(
          '${data['quoteNumber'] ?? 'Draft quotation'} · ${data['organizationName'] ?? 'Lead'}',
        ),
        subtitle: Text(
          '${data['division'] ?? ''} · ${data['status'] ?? 'Draft'} · v${data['versionNumber'] ?? 1} · $total',
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (value) {
            if (value == 'edit') onEdit();
            if (value == 'pdf') onDownload();
            if (value == 'trash') onTrash();
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'edit', child: Text('Edit draft')),
            PopupMenuItem(value: 'pdf', child: Text('Download draft PDF')),
            PopupMenuItem(value: 'trash', child: Text('Move to Trash')),
          ],
        ),
      ),
    );
  }
}

Future<Uint8List> buildSalesQuoteDraftPdf(Map<String, dynamic> quote) async {
  final items = (quote['items'] as List<dynamic>? ?? const [])
      .whereType<Map>()
      .map((item) => Map<String, dynamic>.from(item))
      .toList();
  final document = pw.Document();
  final rows = <List<String>>[
    ['Item / service', 'Qty', 'Unit price (INR)', 'Tax %', 'Line total (INR)'],
    for (final item in items)
      [
        '${item['name'] ?? 'Item'}${'${item['sku'] ?? ''}'.isEmpty ? '' : '\n${item['sku']}'}',
        _money(_number(item['quantity'])),
        _money(_number(item['unitPrice'])),
        item['taxRatePercent'] == null
            ? 'Pending'
            : _money(_number(item['taxRatePercent'])),
        _money(_number(item['lineSubtotal'])),
      ],
  ];
  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(36, 32, 36, 34),
      header: (context) => context.pageNumber == 1
          ? pw.SizedBox.shrink()
          : pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 10),
              child: pw.Text(
                'ECH EL BEE - INTERNAL QUOTATION DRAFT',
                style: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
      footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          'Draft · ${context.pageNumber} / ${context.pagesCount}',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
        ),
      ),
      build: (_) => [
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'ECH EL BEE',
                  style: pw.TextStyle(
                    fontSize: 20,
                    fontWeight: pw.FontWeight.bold,
                    color: const PdfColor.fromInt(0xFF00695C),
                  ),
                ),
                pw.Text(
                  'MFD and IT sales',
                  style: const pw.TextStyle(
                    fontSize: 9,
                    color: PdfColors.grey700,
                  ),
                ),
              ],
            ),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 7,
              ),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.red, width: 1.5),
              ),
              child: pw.Text(
                'DRAFT - NOT FOR ISSUE',
                style: pw.TextStyle(
                  color: PdfColors.red,
                  fontSize: 10,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 18),
        pw.Text(
          'WORKING QUOTATION',
          style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 8),
        pw.TableHelper.fromTextArray(
          data: [
            ['Draft reference', '${quote['quoteNumber'] ?? 'Pending'}'],
            ['Version', '${quote['versionNumber'] ?? 1}'],
            ['Division', '${quote['division'] ?? 'MFD'}'],
            [
              'Prepared for',
              '${quote['organizationName'] ?? 'Lead not selected'}',
            ],
            [
              'Valid until',
              '${quote['validUntilDate'] ?? ''}'.isEmpty
                  ? 'Not set'
                  : '${quote['validUntilDate']}',
            ],
          ],
          headerCount: 0,
          cellStyle: const pw.TextStyle(fontSize: 9),
          cellPadding: const pw.EdgeInsets.all(6),
          border: pw.TableBorder.all(color: PdfColors.grey300),
        ),
        pw.SizedBox(height: 16),
        pw.TableHelper.fromTextArray(
          data: rows,
          headerStyle: pw.TextStyle(
            fontSize: 8,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.white,
          ),
          headerDecoration: const pw.BoxDecoration(
            color: PdfColor.fromInt(0xFF00695C),
          ),
          cellStyle: const pw.TextStyle(fontSize: 8),
          cellPadding: const pw.EdgeInsets.all(5),
          border: pw.TableBorder.all(color: PdfColors.grey300),
        ),
        pw.SizedBox(height: 12),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text('Subtotal: INR ${_money(_number(quote['subtotal']))}'),
              pw.Text(
                'Discount: INR ${_money(_number(quote['discountAmount']))}',
              ),
              pw.Text(
                'Tax: ${quote['taxPending'] == true ? 'Pending configuration' : 'INR ${_money(_number(quote['taxAmount']))}'}',
              ),
              pw.SizedBox(height: 4),
              pw.Text(
                quote['grandTotal'] == null
                    ? 'Total pending confirmed tax rate(s)'
                    : 'Draft total: INR ${_money(_number(quote['grandTotal']))}',
                style: pw.TextStyle(
                  fontSize: 12,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
        if ('${quote['paymentTerms'] ?? ''}'.isNotEmpty ||
            '${quote['deliveryTerms'] ?? ''}'.isNotEmpty ||
            '${quote['warrantyTerms'] ?? ''}'.isNotEmpty) ...[
          pw.SizedBox(height: 16),
          pw.Text(
            'Draft terms',
            style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
          ),
          if ('${quote['paymentTerms'] ?? ''}'.isNotEmpty)
            pw.Text('Payment: ${quote['paymentTerms']}'),
          if ('${quote['deliveryTerms'] ?? ''}'.isNotEmpty)
            pw.Text('Delivery / installation: ${quote['deliveryTerms']}'),
          if ('${quote['warrantyTerms'] ?? ''}'.isNotEmpty)
            pw.Text('Warranty: ${quote['warrantyTerms']}'),
        ],
        if ('${quote['notes'] ?? ''}'.isNotEmpty) ...[
          pw.SizedBox(height: 12),
          pw.Text(
            'Internal notes: ${quote['notes']}',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
          ),
        ],
        pw.SizedBox(height: 22),
        pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.all(10),
          decoration: pw.BoxDecoration(
            color: PdfColors.grey100,
            border: pw.Border.all(color: PdfColors.grey400),
          ),
          child: pw.Text(
            'Internal working draft only. This is not an offer or issued quotation. Replace it with the approved company quotation format and confirm prices, tax treatment, validity, delivery, warranty, payment terms, and approval before customer use.',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey800),
          ),
        ),
      ],
    ),
  );
  return Uint8List.fromList(await document.save());
}

Widget _quoteSummary(Map<String, dynamic> data) => Column(
  crossAxisAlignment: CrossAxisAlignment.end,
  children: [
    Text('Subtotal · INR ${_money(_number(data['subtotal']))}'),
    Text('Discount · INR ${_money(_number(data['discountAmount']))}'),
    Text(
      'Tax · ${data['taxPending'] == true ? 'pending' : 'INR ${_money(_number(data['taxAmount']))}'}',
    ),
    Text(
      data['grandTotal'] == null
          ? 'Total pending tax setup'
          : 'Draft total · INR ${_money(_number(data['grandTotal']))}',
      style: const TextStyle(fontWeight: FontWeight.w700),
    ),
  ],
);

class _CommerceUnavailable extends StatelessWidget {
  const _CommerceUnavailable({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off_outlined, size: 38),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
        ],
      ),
    ),
  );
}

class _CommerceEmpty extends StatelessWidget {
  const _CommerceEmpty({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });
  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 12),
            Text(
              title,
              style: Theme.of(context).textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onAction,
              icon: const Icon(Icons.add),
              label: Text(actionLabel),
            ),
          ],
        ),
      ),
    ),
  );
}

String? _validateDecimal(
  String? value, {
  bool positive = false,
  bool optional = false,
  double? max,
}) {
  if (optional && (value ?? '').trim().isEmpty) return null;
  final parsed = double.tryParse((value ?? '').trim().replaceAll(',', ''));
  if (parsed == null ||
      parsed < (positive ? 0.000001 : 0) ||
      (max != null && parsed > max)) {
    return max == null
        ? 'Enter a valid number.'
        : 'Enter a number from 0 to $max.';
  }
  return null;
}

double _number(Object? value) => switch (value) {
  num number => number.toDouble(),
  String text => double.tryParse(text.trim().replaceAll(',', '')) ?? 0,
  _ => 0,
};

double? _optionalNumber(Object? value) {
  if (value == null || '$value'.trim().isEmpty) return null;
  return _number(value);
}

double _roundMoney(double value) => (value * 100).roundToDouble() / 100;

String _money(double value) => _roundMoney(value).toStringAsFixed(2);

String _productHistoryValue(Map<String, dynamic> event) {
  final values = <String>[];
  if (event['oldUnitPrice'] != null) {
    values.add(
      'INR ${_money(_number(event['oldUnitPrice']))} -> INR ${_money(_number(event['newUnitPrice']))}',
    );
  }
  if (event['oldTaxRatePercent'] != null ||
      event['newTaxRatePercent'] != null) {
    final before = event['oldTaxRatePercent'] == null
        ? 'not set'
        : '${_money(_number(event['oldTaxRatePercent']))}%';
    final after = event['newTaxRatePercent'] == null
        ? 'not set'
        : '${_money(_number(event['newTaxRatePercent']))}%';
    values.add('Tax $before -> $after');
  }
  return values.join('\n');
}

String _draftNumber(String id) {
  final now = DateTime.now();
  final date =
      '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
  final suffix = id.length > 6
      ? id.substring(0, 6).toUpperCase()
      : id.toUpperCase();
  return 'DRAFT-$date-$suffix';
}

DateTime? _date(Object? value) => switch (value) {
  Timestamp timestamp => timestamp.toDate(),
  DateTime date => date,
  String text => DateTime.tryParse(text),
  _ => null,
};

String _dateKey(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

String _displayDate(Object? value) {
  final date = _date(value);
  if (date == null) return 'Time unavailable';
  final local = date.toLocal();
  return '${_dateKey(local)} ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

extension _IterableFirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}
