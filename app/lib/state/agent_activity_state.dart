import 'package:dsh_client/dsh_client.dart';

import '../notify/chat_alerts.dart';
import 'agent_backend_state.dart';
import 'hosts_state.dart';

typedef AgentActivity = ({
  String id,
  String? instance,
  String title,
  DateTime? start,
  int? turn,
  String? reason,
  bool running,
  bool stopping,
  ({AlertKind kind, String id})? waiting,
});

AgentActivity? agentActivityOf(AgentChatView view, {required bool preferQuestion}) {
  final session = view.session;
  if (!view.connected || session == null) return null;
  final turn = view.turns.lastOrNull;
  final question = view.questions.where((q) => !q.isSignIn).firstOrNull;
  final approval = preferQuestion && question != null ? null : view.approvals.firstOrNull;
  return (
    id: 'ext:${session.backendId}:${session.sessionId}',
    instance: session.instanceId,
    title: view.title ?? session.backendId,
    start: turn?.start,
    turn: turn?.turn,
    reason: turn?.endReason?.kind,
    running: view.running,
    stopping: view.stopping,
    waiting: approval != null
        ? (kind: AlertKind.approval, id: approval.eventId)
        : question == null
        ? null
        : (kind: AlertKind.question, id: question.eventId),
  );
}

/// No tool arguments, form contents, sign-in codes or inline actions cross
/// into the system notification. Answering always requires opening the chat.
ChatAlert agentAlert(AgentActivity activity, AlertKind kind) => ChatAlert(
  host: HostRef.local,
  sessionId: activity.id,
  title: alertTitle(activity.title),
  text: kind.publicText,
  kind: kind,
  key: kind.attention ? 'agent:${activity.waiting!.id}' : turnKey,
);

/// Only a live transition of the same attached conversation can end a turn.
/// Cold restore, disconnect and switching conversations are silent.
AlertKind? agentTurnEnd(AgentActivity? before, AgentActivity? after) {
  if (before == null ||
      after == null ||
      before.id != after.id ||
      before.instance != after.instance ||
      !before.running ||
      after.running ||
      before.turn != after.turn) {
    return null;
  }
  return switch (after.reason) {
    null => null,
    'completed' || 'max-tokens' => AlertKind.done,
    'aborted' || 'interrupted' || 'cancelled' => before.stopping ? null : AlertKind.stopped,
    _ => AlertKind.failed,
  };
}

/// Matches the same `ext:<backend>:<session>` namespace as the agent chat.
/// The opaque session ID itself can contain colons.
({String backend, String id})? localAgentTarget(HostRef host, String id) {
  if (!host.isLocal || !id.startsWith('ext:')) return null;
  final match = RegExp(r'^ext:(codex|claude|acp:[^:]+):(.+)$').firstMatch(id);
  return match == null ? null : (backend: match[1]!, id: match[2]!);
}
