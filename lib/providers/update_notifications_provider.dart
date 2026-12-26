import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io' show Platform;
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:workmanager/workmanager.dart';

import 'package:chudder/background/update_notifications_worker.dart';
import 'package:chudder/models/last_seen_notifications_model.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';

final supportsNotificationsProvider = Provider.autoDispose<bool>((ref) {
  final leanBackMode = ref.watch(argumentsStateProvider.select((value) => value.leanBackMode));
  return (!kIsWeb && !leanBackMode) &&
      (Platform.isAndroid || Platform.isIOS || Platform.isWindows || Platform.isMacOS || Platform.isLinux);
});

final updateNotificationsProvider = Provider<UpdateNotifications>((ref) => UpdateNotifications(ref));

final notificationsProvider = StateProvider<LastSeenNotificationsModel>((ref) {
  return const LastSeenNotificationsModel();
});

class UpdateNotifications {
  UpdateNotifications(this.ref) {
    // Set on this device or taken from another.
    ref.listen(
      clientSettingsProvider.select((value) => value.updateNotificationsInterval),
      (_, _) => registerBackgroundTask(),
    );
    ref.onDispose(() {
      _cancelDesktopChecks();
      stopWorkerListener();
    });
  }

  final Ref ref;
  Timer? _desktopTimer;
  Timer? _firstDesktopCheck;

  void _cancelDesktopChecks() {
    _desktopTimer?.cancel();
    _desktopTimer = null;
    _firstDesktopCheck?.cancel();
    _firstDesktopCheck = null;
  }

  ReceivePort? _workerReceivePort;

  Future<void> registerBackgroundTask() async {
    await Future.delayed(const Duration(milliseconds: 500));
    final accounts = ref
        .read(sharedUtilityProvider)
        .getAccounts()
        .where((a) => a.updateNotificationsEnabled || a.seerrRequestsEnabled)
        .toList();
    // Also where they are not offered: a television that had them on before
    // has no row left to switch them off with.
    if (accounts.isEmpty || !ref.read(supportsNotificationsProvider)) {
      await unregisterBackgroundTask();
      return;
    }

    final interval = ref.read(clientSettingsProvider).updateNotificationsInterval;

    try {
      if (kIsWeb) return;
      if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
        _cancelDesktopChecks();
        _desktopTimer = Timer.periodic(interval, (_) {
          performHeadlessUpdateCheck();
        });
        // A couple of minutes in, not on the first frame. On desktop there is
        // no worker isolate, so this runs on the UI one: it reads preferences
        // and the accounts again, loads a locale, fetches and converts fifty
        // items per account, and used to do all of that under the dashboard
        // as it was loading.
        _firstDesktopCheck = Timer(const Duration(minutes: 2), performHeadlessUpdateCheck);
        return;
      }

      startWorkerListener();

      await scheduleCheck(interval);
    } catch (e) {
      log('Error registering background task: $e');
    }
  }

  /// The check on a phone. Every start of the app comes by here: a check
  /// already planned keeps its time and takes only a changed [interval].
  /// Replaced, it began anew and ran again five seconds into every start - a
  /// second engine beside the app while Home was loading.
  @visibleForTesting
  Future<void> scheduleCheck(Duration interval) => Workmanager().registerPeriodicTask(
        updateTaskName,
        updateTaskName,
        frequency: interval,
        existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
        constraints: Constraints(
          networkType: NetworkType.connected,
        ),
        initialDelay: const Duration(seconds: 5),
        inputData: <String, dynamic>{
          'frequency': interval.inMinutes,
          'timestamp': DateTime.now().toIso8601String(),
        },
      );

  Future<void> unregisterBackgroundTask() async {
    try {
      _cancelDesktopChecks();
      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        await Workmanager().cancelByUniqueName(updateTaskName);
      }
    } catch (e) {
      log('Error unregistering background task: $e');
    }
  }

  Future<void> conditionallyUnregisterBackgroundTask() async {
    try {
      await Future.delayed(const Duration(milliseconds: 500));
      final accounts = ref
          .read(sharedUtilityProvider)
          .getAccounts()
          .where((a) => a.updateNotificationsEnabled || a.seerrRequestsEnabled)
          .toList();
      if (accounts.isEmpty) {
        _cancelDesktopChecks();
        if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
          await Workmanager().cancelByUniqueName(updateTaskName);
        }
        return;
      }
    } catch (e) {
      log('Error unregistering background task: $e');
    }
  }

  //Used for debug purposes, to trigger the background task immediately and show a notification for any new items
  Future<void> executeBackgroundTask() async {
    try {
      if (!kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
        await performHeadlessUpdateCheck(debug: true);
        return;
      } else {
        await Workmanager().registerOneOffTask(
          updateTaskNameDebug,
          updateTaskNameDebug,
          existingWorkPolicy: ExistingWorkPolicy.replace,
          constraints: Constraints(
            networkType: NetworkType.connected,
          ),
        );
      }
    } catch (e) {
      log('Error executing background task: $e');
    }
  }

  Future<void> cancelAllTasks() async {
    _cancelDesktopChecks();
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      await Workmanager().cancelAll();
    }
  }

  void startWorkerListener() {
    if (_workerReceivePort != null) return;
    _workerReceivePort = ReceivePort();
    IsolateNameServer.removePortNameMapping(updateWorkerPortName);
    IsolateNameServer.registerPortWithName(_workerReceivePort!.sendPort, updateWorkerPortName);
    _workerReceivePort?.listen(_updateProvider);
  }

  void _updateProvider(dynamic value) {
    final lastSeenStore = LastSeenNotificationsModel.fromJson(jsonDecode(value));
    try {
      ref.read(notificationsProvider.notifier).state = lastSeenStore;
    } catch (e) {
      log('Error updating notifications from worker: $e');
    }
  }

  void stopWorkerListener() {
    if (_workerReceivePort == null) return;
    IsolateNameServer.removePortNameMapping(updateWorkerPortName);
    _workerReceivePort?.close();
    _workerReceivePort = null;
  }
}
