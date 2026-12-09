import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clivora/core/cloud/cloud_crm_repository.dart';
import 'package:clivora/core/services/connectivity_service.dart';
import 'package:clivora/core/services/sync_outbox_service.dart';
import 'package:clivora/data/database/database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test('schema v18 creates sync_outbox_entries', () async {
    expect(db.schemaVersion, 18);
    final id = await db.insertSyncOutbox(
      SyncOutboxEntriesCompanion.insert(
        operationId: 'op-1',
        kind: 'crm_project',
        payloadJson: const Value('{"localId":1}'),
      ),
    );
    expect(id, greaterThan(0));
    final rows = await db.listActiveOutbox();
    expect(rows, hasLength(1));
    expect(rows.first.status, 'pending');
    expect(rows.first.operationId, 'op-1');
  });

  test('unknown kinds can be marked permanently_failed and retained', () async {
    final id = await db.insertSyncOutbox(
      SyncOutboxEntriesCompanion.insert(
        operationId: 'bad-1',
        kind: 'totally_unknown_kind',
      ),
    );
    final row = (await db.listActiveOutbox()).firstWhere((r) => r.id == id);
    await db.updateSyncOutbox(
      row.copyWith(
        status: 'permanently_failed',
        lastError: const Value('Unknown or unsupported operation'),
      ),
    );
    final failed = await db.listActiveOutbox();
    expect(failed.where((r) => r.status == 'permanently_failed'), isNotEmpty);
    expect(failed.any((r) => r.kind == 'totally_unknown_kind'), isTrue);
  });

  test('prefs-shaped payload migrates via insert companions', () async {
    final legacy = [
      {
        'kind': 'crm_customer',
        'payload': {'localId': 42},
        'retries': 2,
        'createdAt': DateTime.now().toIso8601String(),
        'operationId': 'legacy-op',
      },
    ];
    // Simulate migration insert path used by SyncOutboxService.ensureMigrated
    for (final e in legacy) {
      await db.insertSyncOutbox(
        SyncOutboxEntriesCompanion.insert(
          operationId: e['operationId'] as String,
          kind: e['kind'] as String,
          payloadJson: Value(jsonEncode(e['payload'])),
          retries: Value(e['retries'] as int),
        ),
      );
    }
    final rows = await db.listActiveOutbox();
    expect(rows.single.kind, 'crm_customer');
    expect(jsonDecode(rows.single.payloadJson)['localId'], 42);
  });

  test('conflict rows are retained until deleted', () async {
    await db.insertSyncConflict(
      SyncConflictEntriesCompanion.insert(
        entityType: 'project',
        localId: 9,
        localStatus: const Value('in_progress'),
        cloudStatus: const Value('completed'),
      ),
    );
    expect(await db.listSyncConflicts(), hasLength(1));
    await db.deleteSyncConflict(entityType: 'project', localId: 9);
    expect(await db.listSyncConflicts(), isEmpty);
  });

  test('coalesceOutboxForEnqueue deduplicates pending/retrying upserts for same entity', () async {
    await db.insertSyncOutbox(
      SyncOutboxEntriesCompanion.insert(
        operationId: 'proj-edit-1',
        kind: 'crm_project',
        payloadJson: const Value('{"localId":7}'),
        status: const Value('pending'),
      ),
    );
    await db.insertSyncOutbox(
      SyncOutboxEntriesCompanion.insert(
        operationId: 'proj-edit-other',
        kind: 'crm_project',
        payloadJson: const Value('{"localId":8}'),
        status: const Value('pending'),
      ),
    );
    await db.insertSyncOutbox(
      SyncOutboxEntriesCompanion.insert(
        operationId: 'proj-in-flight',
        kind: 'crm_project',
        payloadJson: const Value('{"localId":7}'),
        status: const Value('processing'),
      ),
    );

    final nextItem = SyncOutboxItem(
      kind: 'crm_project',
      payload: {'localId': 7},
    );
    final removed = await SyncOutboxService.coalesceOutboxForEnqueue(db, nextItem);
    expect(removed, 1);

    final remaining = await db.listActiveOutbox();
    expect(remaining.map((e) => e.operationId), containsAll(['proj-edit-other', 'proj-in-flight']));
    expect(remaining.any((e) => e.operationId == 'proj-edit-1'), isFalse);
  });

  test('coalesceOutboxForEnqueue supersedes pending upserts when delete tombstone queued', () async {
    await db.insertSyncOutbox(
      SyncOutboxEntriesCompanion.insert(
        operationId: 'cust-upsert-1',
        kind: 'crm_customer',
        payloadJson: const Value('{"localId":12}'),
        status: const Value('pending'),
      ),
    );
    await db.insertSyncOutbox(
      SyncOutboxEntriesCompanion.insert(
        operationId: 'cust-upsert-retry',
        kind: 'crm_customer',
        payloadJson: const Value('{"localId":12}'),
        status: const Value('retrying'),
      ),
    );
    await db.insertSyncOutbox(
      SyncOutboxEntriesCompanion.insert(
        operationId: 'cust-other',
        kind: 'crm_customer',
        payloadJson: const Value('{"localId":13}'),
        status: const Value('pending'),
      ),
    );

    final tombstone = SyncOutboxItem(
      kind: 'crm_customer_delete',
      payload: {'localId': 12},
      isTombstone: true,
    );
    final removed = await SyncOutboxService.coalesceOutboxForEnqueue(db, tombstone);
    expect(removed, 2);

    final remaining = await db.listActiveOutbox();
    expect(remaining, hasLength(1));
    expect(remaining.single.operationId, 'cust-other');
  });

  test('ConnectivityTransitionTracker emits reconnect even when cold-started offline', () {
    final tracker = ConnectivityTransitionTracker();
    tracker.seedInitial(false);
    expect(tracker.record(false), isNull);
    expect(tracker.record(true), isTrue);
    expect(tracker.record(true), isNull);
    expect(tracker.record(false), isFalse);
    expect(tracker.record(true), isTrue);
  });

  test('listDueOutbox respects backoff by default and drains immediately when ignoreBackoff is true', () async {
    final futureRetry = DateTime.now().add(const Duration(seconds: 45));
    await db.insertSyncOutbox(
      SyncOutboxEntriesCompanion.insert(
        operationId: 'retry-wait-1',
        kind: 'crm_invoice',
        payloadJson: const Value('{"localId":99}'),
        status: const Value('retrying'),
        nextAttemptAt: Value(futureRetry),
      ),
    );

    final normalDue = await db.listDueOutbox();
    expect(normalDue, isEmpty);

    final reconnectDue = await db.listDueOutbox(ignoreBackoff: true);
    expect(reconnectDue, hasLength(1));
    expect(reconnectDue.single.operationId, 'retry-wait-1');

    final nextAt = await db.nextOutboxRetryAt();
    expect(nextAt, isNotNull);
    expect(nextAt!.isAfter(DateTime.now()), isTrue);
  });

  test('CloudCrmRepository pull/push timestamp guards prevent stale local overwrites', () {
    final older = DateTime.utc(2026, 12, 1, 10, 0);
    final newer = DateTime.utc(2026, 12, 1, 12, 0);

    // Web/cloud edit is newer: pull should apply cloud, push should NOT overwrite cloud.
    expect(
      CloudCrmRepository.shouldPullCloudRow(localUpdated: older, cloudUpdated: newer),
      isTrue,
    );
    expect(
      CloudCrmRepository.shouldPushLocalRow(localUpdated: older, cloudUpdated: newer),
      isFalse,
    );

    // Equal timestamps after pull: neither pull nor push is needed.
    expect(
      CloudCrmRepository.shouldPullCloudRow(localUpdated: newer, cloudUpdated: newer),
      isFalse,
    );
    expect(
      CloudCrmRepository.shouldPushLocalRow(localUpdated: newer, cloudUpdated: newer),
      isFalse,
    );

    // Offline mobile edit is newer, or cloud row does not exist yet: push should run.
    expect(
      CloudCrmRepository.shouldPushLocalRow(localUpdated: newer, cloudUpdated: older),
      isTrue,
    );
    expect(
      CloudCrmRepository.shouldPushLocalRow(localUpdated: older, cloudUpdated: null),
      isTrue,
    );
  });

  test('computeRetryWakeupDelay bounds retry wakeup timers between 1s and 5m', () {
    final now = DateTime.utc(2026, 12, 3, 12, 0, 0);
    expect(SyncOutboxService.computeRetryWakeupDelay(null, now: now), isNull);
    expect(
      SyncOutboxService.computeRetryWakeupDelay(
        now.subtract(const Duration(seconds: 5)),
        now: now,
      ),
      const Duration(seconds: 1),
    );
    expect(
      SyncOutboxService.computeRetryWakeupDelay(
        now.add(const Duration(seconds: 45)),
        now: now,
      ),
      const Duration(seconds: 45),
    );
    expect(
      SyncOutboxService.computeRetryWakeupDelay(
        now.add(const Duration(minutes: 20)),
        now: now,
      ),
      const Duration(minutes: 5),
    );
  });

  test('resetEntryForManualRetry restores retry budget and clears lastError for known kinds', () async {
    final failedId = await db.insertSyncOutbox(
      SyncOutboxEntriesCompanion.insert(
        operationId: 'perm-fail-1',
        kind: 'crm_sync_all',
        payloadJson: const Value('{}'),
        status: const Value('permanently_failed'),
        retries: const Value(10),
        lastError: const Value('SocketException: Network unreachable'),
        nextAttemptAt: Value(DateTime.now().add(const Duration(minutes: 5))),
      ),
    );
    final unknownId = await db.insertSyncOutbox(
      SyncOutboxEntriesCompanion.insert(
        operationId: 'unknown-fail-1',
        kind: 'unknown_legacy_kind',
        status: const Value('permanently_failed'),
        retries: const Value(10),
      ),
    );

    expect(await SyncOutboxService.resetEntryForManualRetry(db, failedId), isTrue);
    expect(await SyncOutboxService.resetEntryForManualRetry(db, unknownId), isFalse);

    final active = await db.listActiveOutbox();
    final resetRow = active.firstWhere((r) => r.id == failedId);
    expect(resetRow.status, 'pending');
    expect(resetRow.retries, 0);
    expect(resetRow.lastError, isNull);
    expect(resetRow.nextAttemptAt, isNull);

    final unknownRow = active.firstWhere((r) => r.id == unknownId);
    expect(unknownRow.status, 'permanently_failed');
  });

  test('computeOfflineRecheckDelay schedules 45s fallback when pending items exist without future retry timestamp', () {
    final now = DateTime.utc(2026, 12, 8, 12, 0, 0);
    expect(
      SyncOutboxService.computeOfflineRecheckDelay(pendingCount: 0, nextRetryAt: null, now: now),
      isNull,
    );
    expect(
      SyncOutboxService.computeOfflineRecheckDelay(pendingCount: 2, nextRetryAt: null, now: now),
      const Duration(seconds: 45),
    );
    expect(
      SyncOutboxService.computeOfflineRecheckDelay(
        pendingCount: 1,
        nextRetryAt: now.add(const Duration(seconds: 120)),
        now: now,
      ),
      const Duration(seconds: 120),
    );
  });

  test('computeInvoiceMinorFields guarantees integer arithmetic closure on fractional taxes', () {
    final m = CloudCrmRepository.computeInvoiceMinorFields(
      subtotal: 10.10,
      taxRate: 5.0,
      discount: 1.00,
      amountPaid: 5.00,
    );
    expect(m.subtotalMinor, 1010);
    expect(m.taxMinor, 51);
    expect(m.discountMinor, 100);
    expect(m.totalMinor, m.subtotalMinor - m.discountMinor + m.taxMinor);
    expect(m.totalMinor, 961);
    expect(m.amountPaidMinor, 500);

    final nonFinite = CloudCrmRepository.computeInvoiceMinorFields(
      subtotal: double.nan,
      taxRate: double.infinity,
      discount: double.negativeInfinity,
      amountPaid: double.nan,
    );
    expect(nonFinite.subtotalMinor, 0);
    expect(nonFinite.taxMinor, 0);
    expect(nonFinite.discountMinor, 0);
    expect(nonFinite.totalMinor, 0);
    expect(nonFinite.amountPaidMinor, 0);
  });

  test('coalesceOutboxForEnqueue deduplicates pending calendar_event mutations', () async {
    await db.insertSyncOutbox(
      SyncOutboxEntriesCompanion.insert(
        operationId: 'cal-1',
        kind: 'calendar_event',
        payloadJson: const Value('{"localId":5,"title":"Kickoff"}'),
        status: const Value('pending'),
      ),
    );

    final removed = await SyncOutboxService.coalesceOutboxForEnqueue(
      db,
      SyncOutboxItem(
        kind: 'calendar_event',
        payload: {'localId': 5, 'title': 'Kickoff Rescheduled'},
      ),
    );
    expect(removed, 1);
    expect(await db.listActiveOutbox(), isEmpty);
  });
}
