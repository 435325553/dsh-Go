import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show KeepAliveLink;
import 'package:shared_preferences/shared_preferences.dart';

import '../remote/link_status.dart';
import '../remote/ssh/remote_bootstrap.dart';
import '../remote/ssh/ssh_link.dart';
import 'hosts_state.dart';
import 'notify_state.dart' show appForegroundProvider;

final retainSshProvider = AsyncNotifierProvider<RetainSshPreference, bool>(RetainSshPreference.new);

class RetainSshPreference extends AsyncNotifier<bool> {
  static const prefsKey = 'remote_retain_ssh';

  @override
  Future<bool> build() async => (await SharedPreferences.getInstance()).getBool(prefsKey) ?? false;

  Future<void> set(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    if (await prefs.setBool(prefsKey, enabled) && ref.mounted) state = AsyncData(enabled);
  }
}

/// Presence is deliberately independent of the live link. Rendering a row
/// must never dial a saved host or prevent Riverpod from disposing it.
class _SshSnapshot {
  HostLinkPhase? phase;
  final changes = StreamController<void>.broadcast();

  void update(HostLinkPhase next) {
    if (phase == next || changes.isClosed) return;
    phase = next;
    changes.add(null);
  }
}

final _snapshot = Provider.family<_SshSnapshot, String>((ref, id) {
  ref.watch(hostsProvider.select((s) => s.sshById(id)?.connectionKey));
  final snapshot = _SshSnapshot();
  ref.onDispose(snapshot.changes.close);
  return snapshot;
});

final sshPresenceProvider = Provider.autoDispose.family<HostLinkPhase?, String>((ref, id) {
  final snapshot = ref.watch(_snapshot(id));
  final sub = snapshot.changes.stream.listen((_) => ref.invalidateSelf());
  ref.onDispose(sub.cancel);
  return snapshot.phase;
});

/// Hive can observe a host even after it is no longer selected. An explicit
/// stop retires its client for all observers until the next selection.
final sshStoppedProvider = NotifierProvider.family<ManagedSshStop, bool, String>(ManagedSshStop.new);

class ManagedSshStop extends Notifier<bool> {
  ManagedSshStop(this.id);

  final String id;

  @override
  bool build() {
    ref.watch(_snapshot(id));
    return false;
  }

  Future<bool> stop(SshHostLink link, RemoteDshEndpoint target) async {
    final owner = ref;
    final stopping = link.stopManaged(target);
    owner.read(activeHostProvider.notifier).select(owner.read(defaultHostProvider));
    state = true;
    try {
      return await stopping;
    } finally {
      // A quick re-selection must not attach to the process being stopped.
      if (owner.mounted) {
        owner.listen(activeHostProvider, (_, active) {
          if (active == HostRef.ssh(id)) owner.invalidateSelf();
        }, fireImmediately: true);
      }
    }
  }
}

/// Add a lease only after a successful handshake. Releasing the lease never
/// closes a link still held by an active host or another consumer.
void observeSshSession(Ref ref, String id, HostLink link) {
  final snapshot = ref.read(_snapshot(id));
  KeepAliveLink? lease;
  Timer? release;
  var expired = false;
  Future<void>? draining;

  void updateLease() {
    final keep = link.status.isConnected && ref.read(retainSshProvider).value == true && !(expired && ref.isPaused);
    // Turning off reuse should not cut off a transfer on an already retained link.
    final pending = keep || lease == null ? null : link.currentClient?.pendingFileTransfers;
    if (pending != null && pending != draining) {
      draining = pending;
      unawaited(
        pending.then((_) {
          if (ref.mounted) updateLease();
        }),
      );
    }
    if (keep || pending != null) {
      lease ??= ref.keepAlive();
    } else {
      lease?.close();
      lease = null;
    }
  }

  // Keep the lease while a consumer can still start a transfer. Riverpod
  // disallows reading preferences or acquiring a lease inside onCancel.
  void syncAfterLifecycle() {
    if (!expired) return;
    scheduleMicrotask(() {
      if (ref.mounted) updateLease();
    });
  }

  ref.onCancel(syncAfterLifecycle);
  ref.onResume(syncAfterLifecycle);
  ref.listen(retainSshProvider, (_, _) => updateLease());
  ref.listen(appForegroundProvider, (_, foreground) {
    release?.cancel();
    expired = false;
    if (!foreground) {
      release = Timer(const Duration(minutes: 5), () {
        expired = true;
        updateLease();
      });
    }
    updateLease();
  }, fireImmediately: true);

  final sub = link.statuses.listen((status) {
    snapshot.update(status.phase);
    updateLease();
  });
  ref.onDispose(() {
    release?.cancel();
    unawaited(sub.cancel());
    if (link.status.phase != HostLinkPhase.failed && link.status.phase != HostLinkPhase.idle) {
      snapshot.update(HostLinkPhase.idle);
    }
  });
}
