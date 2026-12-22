// Only included in the pinned Wardline integration job. Inject input into the
// listener and scan handler, never into the toast widget or capture results.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wardline/app/state/providers.dart';
import 'package:wardline/data/hospital_repository.dart';
import 'package:wardline/domain/models.dart';
import 'package:wardline/features/scan/data/nfc_reader.dart';
import 'package:wardline/features/scan/presentation/scan_screen.dart';

import 'sample.dart';

final remoteUpdate = Opener(
  'lib/app/shell_scaffold.dart:44',
  'Remote update',
  syntheticEvent: true,
  route: '/dashboard',
  call: (_, context) {
    final container = ProviderScope.containerOf(context, listen: false);
    final snapshot = container.read(hospitalProvider);
    final patient = snapshot.patients.first;
    final event = LocationEvent(
      id: 'synthetic-move',
      patientId: patient.id,
      at: snapshot.syncedAt,
      byName: 'Sam Lee',
      byRole: UserRole.nurse,
      from: patient.location,
      to: snapshot.departments
          .firstWhere((d) => d.code != patient.location)
          .code,
    );
    // This disposable worker owns the notifier. Deliver the same transition
    // as a repository update without creating a realtime connection.
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    container.read(hospitalProvider.notifier).state = HospitalSnapshot(
      departments: snapshot.departments,
      staff: snapshot.staff,
      patients: snapshot.patients,
      events: [event, ...snapshot.events],
      syncedAt: snapshot.syncedAt,
      lastRemoteEvent: event,
    );
  },
);

class _FailedLookup implements HospitalRepository {
  @override
  Future<Patient?> findByCode(String code) async =>
      throw StateError('Synthetic lookup failure');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TagReader implements NfcReader {
  final tag = Completer<NfcReadResult>();

  @override
  Future<NfcSupport> availability() async => NfcSupport.ready;

  @override
  Future<NfcReadResult> readOnce({required String iosAlertMessage}) =>
      tag.isCompleted ? Future.value(const NfcReadCancelled()) : tag.future;

  @override
  Future<void> stop() async {}
}

final _reader = _TagReader();

final scanFailure = Opener(
  'lib/features/scan/presentation/scan_screen.dart:265',
  'Scan failure',
  syntheticEvent: true,
  widget: 'ScanScreen',
  show: (_) => ProviderScope(
    overrides: [
      hospitalRepositoryProvider.overrideWithValue(_FailedLookup()),
      nfcReaderProvider.overrideWithValue(_reader),
    ],
    child: const ScanScreen(),
  ),
  isIt: (s) => s is State && s.widget is ScanScreen,
  call: (_, _) => _reader.tag.complete(const NfcReadText('HPT-7K3M9QXA')),
);
