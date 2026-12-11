import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

const trashRetention = Duration(days: 60);

class TrashArchiveService {
  TrashArchiveService._();

  static final FirebaseFirestore _db = FirebaseFirestore.instance;
  static const Set<String> _allowedCollections = {
    'serviceCalls',
    'users',
    'holidays',
    'machines',
    'customers',
    'salesLeads',
    'salesTenders',
    'salesQuotations',
  };

  /// Releases usernames on older employee archives created before profile
  /// snapshots and archive-only usernames were added.
  static Future<void> releaseArchivedUsername(String username) async {
    final normalized = username.trim().toLowerCase();
    if (normalized.isEmpty || normalized == 'echelbee') return;
    final profiles = await _db.collection('users').get();
    final archived = profiles.docs.where((profile) {
      final data = profile.data();
      return data['isDeleted'] == true &&
          '${data['username'] ?? ''}'.trim().toLowerCase() == normalized;
    });

    for (final candidate in archived) {
      final trashId = '${candidate.data()['trashId'] ?? ''}';
      if (trashId.isEmpty) continue;
      final userRef = candidate.reference;
      final trashRef = _db.collection('trash').doc(trashId);
      await _db.runTransaction((transaction) async {
        final user = await transaction.get(userRef);
        final trash = await transaction.get(trashRef);
        final userData = user.data();
        final trashData = trash.data();
        if (!user.exists ||
            !trash.exists ||
            userData?['isDeleted'] != true ||
            userData?['trashId'] != trashId ||
            trashData?['state'] != 'trashed' ||
            '${userData?['username'] ?? ''}'.trim().toLowerCase() !=
                normalized) {
          return;
        }

        final previous = trashData?['archivedData'];
        final archivedProfile = previous is Map<String, dynamic>
            ? Map<String, dynamic>.from(previous)
            : Map<String, dynamic>.from(userData!);
        for (final key in [
          'isDeleted',
          'trashId',
          'deletedAt',
          'deletedByUid',
          'purgeAt',
        ]) {
          archivedProfile.remove(key);
        }
        archivedProfile['username'] = normalized;
        archivedProfile['accountStatus'] =
            trashData?['previousAccountStatus'] ?? 'active';

        transaction.update(userRef, {'username': 'arch_$trashId'});
        transaction.update(trashRef, {'archivedData': archivedProfile});
        transaction.delete(_db.collection('loginDirectory').doc(normalized));
      });
    }
  }

  static Future<void> moveToTrash({
    required String sourceCollection,
    required String sourceId,
    required String itemType,
    required String displayName,
    String displayDetails = '',
    required String administratorUid,
  }) async {
    if (!_allowedCollections.contains(sourceCollection)) {
      throw ArgumentError.value(sourceCollection, 'sourceCollection');
    }
    final sourceRef = _db.collection(sourceCollection).doc(sourceId);
    final trashRef = _db.collection('trash').doc();
    final now = Timestamp.now();
    final purgeAt = Timestamp.fromDate(now.toDate().add(trashRetention));

    await _db.runTransaction((transaction) async {
      final source = await transaction.get(sourceRef);
      final data = source.data();
      if (!source.exists || data == null) {
        throw StateError('This item no longer exists. Refresh and try again.');
      }
      if (data['isDeleted'] == true) {
        throw StateError('This item is already in Trash.');
      }
      if (sourceCollection == 'users' &&
          '${data['username'] ?? ''}'.trim().toLowerCase() == 'echelbee') {
        throw StateError('The Super Admin account cannot be moved to Trash.');
      }

      if (sourceCollection == 'users') {
        final username = '${data['username'] ?? ''}'.trim().toLowerCase();
        if (username.isNotEmpty) {
          transaction.delete(_db.collection('loginDirectory').doc(username));
        }
      }

      transaction.update(sourceRef, {
        'isDeleted': true,
        'trashId': trashRef.id,
        'deletedAt': now,
        'deletedByUid': administratorUid,
        'purgeAt': purgeAt,
        if (sourceCollection == 'users') 'username': 'arch_${trashRef.id}',
        if (sourceCollection == 'users') 'accountStatus': 'disabled',
      });
      transaction.set(trashRef, {
        'sourceCollection': sourceCollection,
        'sourceId': sourceId,
        'itemType': itemType,
        'displayName': displayName,
        'displayDetails': displayDetails,
        'state': 'trashed',
        'deletedByUid': administratorUid,
        'deletedAt': now,
        'purgeAt': purgeAt,
        if (sourceCollection == 'users')
          'previousAccountStatus': data['accountStatus'] ?? 'active',
        if (sourceCollection == 'users') 'archivedData': data,
      });
    });
  }

  static Future<void> restore({
    required DocumentSnapshot<Map<String, dynamic>> trashItem,
    required String administratorUid,
    String? usernameOverride,
  }) async {
    final initialMetadata = trashItem.data() ?? const <String, dynamic>{};
    if (initialMetadata['sourceCollection'] == 'users') {
      final archived = initialMetadata['archivedData'];
      Map<String, dynamic> archivedProfile;
      if (archived is Map<String, dynamic>) {
        archivedProfile = Map<String, dynamic>.from(archived);
      } else {
        final source = await _db
            .collection('users')
            .doc('${initialMetadata['sourceId']}')
            .get();
        archivedProfile = source.data() ?? const <String, dynamic>{};
      }
      final restoreUsername =
          (usernameOverride ?? '${archivedProfile['username'] ?? ''}')
              .trim()
              .toLowerCase();
      if (!RegExp(r'^[a-z0-9._-]{3,32}$').hasMatch(restoreUsername)) {
        throw StateError('Enter a valid username before restoring.');
      }
      final profiles = await _db.collection('users').get();
      final hasActiveConflict = profiles.docs.any((profile) {
        final profileData = profile.data();
        return profile.id != '${initialMetadata['sourceId']}' &&
            '${profileData['username'] ?? ''}'.trim().toLowerCase() ==
                restoreUsername &&
            profileData['isDeleted'] != true;
      });
      if (hasActiveConflict) {
        throw StateError(
          usernameOverride == null
              ? 'username-conflict:$restoreUsername'
              : 'That username is still in use. Choose another.',
        );
      }
    }

    await _db.runTransaction((transaction) async {
      final latestTrash = await transaction.get(trashItem.reference);
      final metadata = latestTrash.data();
      if (!latestTrash.exists ||
          metadata == null ||
          metadata['state'] != 'trashed') {
        throw StateError('This item is no longer available in Trash.');
      }
      final purgeAt = _date(metadata['purgeAt']);
      if (purgeAt == null || !purgeAt.isAfter(DateTime.now())) {
        throw StateError('The 60-day retention period has ended.');
      }
      final collection = '${metadata['sourceCollection'] ?? ''}';
      if (!_allowedCollections.contains(collection)) {
        throw StateError('This item cannot be restored from Trash.');
      }
      final sourceRef = _db
          .collection(collection)
          .doc('${metadata['sourceId']}');
      final source = await transaction.get(sourceRef);
      if (!source.exists || source.data()?['trashId'] != trashItem.id) {
        throw StateError('The original item is no longer available.');
      }

      Map<String, dynamic>? restoredProfile;
      String? restoreAuthEmail;
      if (collection == 'users') {
        final archived = metadata['archivedData'];
        if (archived is Map<String, dynamic>) {
          restoredProfile = Map<String, dynamic>.from(archived);
        } else {
          restoredProfile = Map<String, dynamic>.from(source.data()!);
        }
        final archivedUsername = '${restoredProfile['username'] ?? ''}'
            .trim()
            .toLowerCase();
        final restoreUsername = (usernameOverride ?? archivedUsername)
            .trim()
            .toLowerCase();
        if (!RegExp(r'^[a-z0-9._-]{3,32}$').hasMatch(restoreUsername)) {
          throw StateError('Enter a valid username before restoring.');
        }
        restoreAuthEmail =
            restoredProfile['authLoginEmail'] as String? ??
            '$archivedUsername@users.echelbee.invalid';
        restoredProfile['username'] = restoreUsername;
      }

      final changes = <String, dynamic>{
        'isDeleted': FieldValue.delete(),
        'trashId': FieldValue.delete(),
        'deletedAt': FieldValue.delete(),
        'deletedByUid': FieldValue.delete(),
        'purgeAt': FieldValue.delete(),
        'updatedAt': FieldValue.serverTimestamp(),
      };
      if (collection == 'users') {
        if (restoredProfile != null) {
          restoredProfile
            ..remove('isDeleted')
            ..remove('trashId')
            ..remove('deletedAt')
            ..remove('deletedByUid')
            ..remove('purgeAt')
            ..['accountStatus'] = metadata['previousAccountStatus'] ?? 'active'
            ..['updatedAt'] = FieldValue.serverTimestamp();
        } else {
          changes['accountStatus'] =
              metadata['previousAccountStatus'] ?? 'active';
        }
      }
      if (restoredProfile != null) {
        transaction.set(sourceRef, restoredProfile);
        if (restoredProfile['accountStatus'] == 'active') {
          final username = '${restoredProfile['username']}'.toLowerCase();
          transaction.set(_db.collection('loginDirectory').doc(username), {
            'uid': sourceRef.id,
            'authEmail': restoreAuthEmail,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
      } else {
        transaction.update(sourceRef, changes);
      }
      transaction.update(trashItem.reference, {
        'state': 'restored',
        'restoredByUid': administratorUid,
        'restoredAt': FieldValue.serverTimestamp(),
      });
    });
  }

  /// Runs when an Admin session is active and whenever the Trash page opens.
  /// The Spark plan has no scheduled server-side purge, so an inactive app can
  /// delay the actual deletion until the next Admin session.
  static Future<int> purgeExpired({int limit = 100}) async {
    final expired = await _db
        .collection('trash')
        .where('purgeAt', isLessThanOrEqualTo: Timestamp.now())
        .limit(limit)
        .get();
    var removed = 0;
    for (final item in expired.docs) {
      final queued = item.data();
      if (queued['state'] == 'trashed' &&
          queued['sourceCollection'] == 'salesQuotations') {
        final sourceId = '${queued['sourceId'] ?? ''}';
        final quoteRef = _db.collection('salesQuotations').doc(sourceId);
        final quote = await quoteRef.get();
        final quoteData = quote.data();
        final quotePurgeAt = _date(quoteData?['purgeAt']);
        if (quote.exists &&
            quoteData?['isDeleted'] == true &&
            quoteData?['trashId'] == item.id &&
            quotePurgeAt != null &&
            !quotePurgeAt.isAfter(DateTime.now())) {
          for (final collection in [
            'salesQuotationVersions',
            'salesQuotationEvents',
          ]) {
            final children = await _db
                .collection(collection)
                .where('quoteId', isEqualTo: sourceId)
                .get();
            for (var start = 0; start < children.docs.length; start += 400) {
              final batch = _db.batch();
              for (final child in children.docs.skip(start).take(400)) {
                batch.delete(child.reference);
              }
              await batch.commit();
            }
          }
        }
      }

      final purged = await _db.runTransaction<bool>((transaction) async {
        final latestTrash = await transaction.get(item.reference);
        final metadata = latestTrash.data();
        if (!latestTrash.exists || metadata == null) return false;
        final expiresAt = _date(metadata['purgeAt']);
        if (expiresAt == null || expiresAt.isAfter(DateTime.now()))
          return false;

        if (metadata['state'] == 'trashed') {
          final collection = '${metadata['sourceCollection'] ?? ''}';
          if (_allowedCollections.contains(collection)) {
            final sourceId = '${metadata['sourceId'] ?? ''}';
            final sourceRef = _db
                .collection(collection)
                .doc('${metadata['sourceId']}');
            final source = await transaction.get(sourceRef);
            final data = source.data();
            if (source.exists &&
                data?['isDeleted'] == true &&
                data?['trashId'] == item.id) {
              if (collection == 'users' &&
                  '${data?['username'] ?? ''}'.trim().toLowerCase() ==
                      'echelbee') {
                return false;
              }
              transaction.delete(sourceRef);
            }
          }
        }
        transaction.delete(item.reference);
        return true;
      });
      if (purged) removed++;
    }
    return removed;
  }

  static DateTime? _date(Object? value) => switch (value) {
    Timestamp timestamp => timestamp.toDate(),
    DateTime date => date,
    _ => null,
  };
}

class AdminTrashPage extends StatefulWidget {
  const AdminTrashPage({super.key, required this.administratorUid});

  final String administratorUid;

  @override
  State<AdminTrashPage> createState() => _AdminTrashPageState();
}

class _AdminTrashPageState extends State<AdminTrashPage> {
  bool _purging = false;

  @override
  void initState() {
    super.initState();
    _purgeExpired();
  }

  Future<void> _purgeExpired() async {
    if (_purging) return;
    _purging = true;
    try {
      await TrashArchiveService.purgeExpired();
    } on FirebaseException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Trash cleanup could not finish: ${error.message ?? error.code}',
            ),
          ),
        );
      }
    } finally {
      _purging = false;
    }
  }

  Future<void> _restore(DocumentSnapshot<Map<String, dynamic>> item) async {
    try {
      await TrashArchiveService.restore(
        trashItem: item,
        administratorUid: widget.administratorUid,
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Item restored.')));
      }
    } on StateError catch (error) {
      final message = '${error.message}';
      if (message.startsWith('username-conflict:') && mounted) {
        final original = message.substring('username-conflict:'.length);
        final controller = TextEditingController(text: original);
        final replacement = await showDialog<String>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Username is already in use'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Another active account now uses this username. Choose a different username to restore the archived account.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  autofocus: true,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'New username'),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(
                  dialogContext,
                  controller.text.trim().toLowerCase(),
                ),
                child: const Text('Restore'),
              ),
            ],
          ),
        );
        controller.dispose();
        if (replacement == null || replacement.isEmpty) return;
        try {
          await TrashArchiveService.restore(
            trashItem: item,
            administratorUid: widget.administratorUid,
            usernameOverride: replacement,
          );
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Employee account restored.')),
            );
          }
        } on StateError catch (retryError) {
          if (mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text('${retryError.message}')));
          }
        }
        return;
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    } on FirebaseException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Could not restore this item: ${error.message ?? error.code}',
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Trash')),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              'Deleted records stay here for 60 days. Restore them before the deadline. Expired items are cleared while an Admin session is active or when Trash is opened.',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSecondaryContainer,
              ),
            ),
          ),
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance
                .collection('trash')
                .orderBy('deletedAt', descending: true)
                .limit(200)
                .snapshots(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Center(child: Text('Trash could not be loaded.'));
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final now = DateTime.now();
              final items = snapshot.data!.docs.where((item) {
                final data = item.data();
                final purgeAt = TrashArchiveService._date(data['purgeAt']);
                return data['state'] == 'trashed' &&
                    purgeAt != null &&
                    purgeAt.isAfter(now);
              }).toList();
              if (items.isEmpty) {
                return const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.delete_outline, size: 42),
                      SizedBox(height: 8),
                      Text('Trash is empty.'),
                    ],
                  ),
                );
              }
              return ListView.builder(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  final data = item.data();
                  final purgeAt = TrashArchiveService._date(data['purgeAt'])!;
                  final remaining = purgeAt.difference(now).inDays + 1;
                  return Card(
                    child: ListTile(
                      leading: const CircleAvatar(
                        child: Icon(Icons.delete_outline),
                      ),
                      title: Text(
                        data['displayName'] as String? ?? 'Deleted item',
                      ),
                      subtitle: Text(
                        '${_trashTypeLabel(data['itemType'] as String? ?? '')}'
                        '${(data['displayDetails'] as String? ?? '').trim().isEmpty ? '' : ' · ${data['displayDetails']}'}'
                        '\n${remaining.clamp(1, 60)} days left · Purges ${_trashDate(purgeAt)}',
                      ),
                      isThreeLine: true,
                      trailing: FilledButton.tonalIcon(
                        onPressed: () => _restore(item),
                        icon: const Icon(Icons.restore),
                        label: const Text('Restore'),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}

String _trashTypeLabel(String type) => switch (type) {
  'service_call' => 'Service call',
  'installation' => 'Installation',
  'employee' => 'Employee account',
  'holiday' => 'Holiday',
  'machine' => 'Machine',
  'customer' => 'Customer',
  _ => 'Record',
};

String _trashDate(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
