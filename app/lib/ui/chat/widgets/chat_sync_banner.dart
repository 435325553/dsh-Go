import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../state/attachments.dart';
import '../../../state/chat_state.dart';
import 'notice_row.dart';

/// Listen here so receiving a chunk doesn't rebuild the whole chat.
class ChatSyncBanner extends ConsumerStatefulWidget {
  const ChatSyncBanner({super.key, required this.sessionId, this.onReconnect});

  final String sessionId;
  final VoidCallback? onReconnect;

  @override
  ConsumerState<ChatSyncBanner> createState() => _ChatSyncBannerState();
}

class _ChatSyncBannerState extends ConsumerState<ChatSyncBanner> {
  Timer? _timer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _measureWait();
  }

  @override
  void didUpdateWidget(ChatSyncBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sessionId != oldWidget.sessionId || oldWidget.onReconnect != null && widget.onReconnect == null) {
      _measureWait();
    }
  }

  void _measureWait() {
    _timer?.cancel();
    _slow = false;
    _timer = Timer(const Duration(seconds: 10), () => setState(() => _slow = true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final chat = chatProvider(widget.sessionId);
    ref.listen(chat.select((s) => (s.syncProgress, s.resyncing)), (previous, next) {
      if (previous?.$1 != next.$1 || next.$2) _measureWait();
    });
    final sync = ref.watch(
      chat.select((s) => (progress: s.syncProgress, lost: s.streamLost, error: s.syncError, retrying: s.resyncing)),
    );
    final progress = sync.progress;
    if (progress?.transfer != null) return _receiving(context, progress!);
    if (widget.onReconnect case final reconnect?) {
      return ErrorBanner(
        info: true,
        message: l10n.chatDisconnected,
        action: (label: l10n.remoteReconnect, onPressed: reconnect),
      );
    }
    final retry = progress?.retry ?? 0;
    // The header already announces normal sync. Offer recovery on a stall
    // without interrupting a late first snapshot.
    if (!sync.lost && retry == 0 && !_slow) return const SizedBox.shrink();
    return ErrorBanner(
      maxLines: null,
      info: !sync.lost,
      message: sync.lost
          ? sync.error ?? l10n.stateChatSyncInterrupted
          : retry > 0
          ? l10n.stateChatSyncRetrying(retry)
          : l10n.stateChatSyncRequired,
      action: sync.retrying
          ? null
          : (label: l10n.stateChatSyncRetry, onPressed: () => unawaited(ref.read(chat.notifier).resync())),
    );
  }

  Widget _receiving(BuildContext context, SessionSyncEvent progress) {
    final l10n = context.l10n;
    final p = progress.transfer!;
    final chat = chatProvider(widget.sessionId);
    final done = p.receivedChunks == p.totalChunks;
    final text = [
      if (progress.retry > 0) l10n.stateChatSyncRetrying(progress.retry),
      done ? l10n.stateChatSyncPreparing : l10n.stateChatSyncReceiving(p.receivedChunks, p.totalChunks),
      '${formatBytes(p.receivedBytes)} / ${formatBytes(p.totalBytes)}',
      if (_slow && !done) l10n.stateChatSyncSlow,
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ErrorBanner(
          info: true,
          message: text.join(' · '),
          maxLines: null,
          action: (label: l10n.commonCancel, onPressed: () => ref.read(chat.notifier).cancelSync(progress.epoch)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: LinearProgressIndicator(value: p.receivedBytes / p.totalBytes, minHeight: 3),
        ),
        if (_slow)
          TextButton(
            onPressed: () => unawaited(ref.read(chat.notifier).resync(stalled: progress)),
            child: Text(l10n.stateChatSyncRetry),
          ),
      ],
    );
  }
}
