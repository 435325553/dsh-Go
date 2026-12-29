part of 'agent_backends_api.dart';

/// Sessions read as feeds over this channel's link to the Host ([HiveNode]).
/// What was read stays here, so coming back after a dropped socket brings only
/// what was missed, and a slow line is sent what still matters.
class _AgentFeeds {
  _AgentFeeds(this._push, HiveNode? node) : node = node ?? HiveNode(newHiveId());

  static const _keep = 4; // sessions left behind, in case they are opened again

  final void Function(AgentChannelPush push) _push;
  final HiveNode node;
  HiveLink? _link;
  int _linkEpoch = 0;

  /// The Host's node, as it named itself when this link began.
  String? host;
  bool get isLinked => _link != null;
  final _early = <List<Object?>>[]; // frames ahead of the answer that names the Host
  final _sessions = <String, _SessionFeed>{};
  final _recent = <String, _SessionFeed>{};

  void linked(String host, void Function(List<Object?> frame) write) {
    this.host = host;
    final epoch = ++_linkEpoch;
    final link = node.link(host, write);
    if (_linkEpoch != epoch) {
      link.down();
      return;
    }
    _link = link;
    final early = _early.toList(growable: false);
    _early.clear();
    for (final frame in early) {
      if (_linkEpoch != epoch) break;
      link.receive(frame);
    }
  }

  void receive(List<Object?> frame) => _link == null ? _early.add(frame) : _link!.receive(frame);

  void down() {
    _linkEpoch++;
    _early.clear();
    _link?.down();
    _link = null;
    for (final session in _sessions.values) {
      session.pause();
    }
  }

  /// [view] is the Host's answer to `attach` or `open`: all but the events.
  Future<AgentAttachment> follow(JsonMap view, Duration timeout) {
    final key = asString(view['key']) ?? '', feed = asString(view['feed']) ?? '';
    final instanceId = asString(view['instanceId']);
    var session = _sessions.remove(key) ?? _recent.remove(key);
    // Resuming can publish another process under the same key and feed name.
    if (session == null || session.feed != feed || session.instanceId != instanceId || session.ended) {
      session?.leave();
      session = _SessionFeed(node, key, feed, instanceId, _push, _released);
    }
    _sessions[key] = session;
    return session.follow(view, timeout);
  }

  // Only detached histories count towards the cache. An ended instance
  // cannot be resumed and its log can be released immediately.
  void _released(_SessionFeed session) {
    if (_sessions[session.key] != session) return;
    _sessions.remove(session.key);
    if (session.ended) return;
    _recent[session.key] = session;
    if (_recent.length > _keep) _recent.remove(_recent.keys.first);
  }

  void leave(String key) => _sessions[key]?.leave();

  void dispose() {
    final active = _sessions.values.toList();
    _sessions.clear();
    _recent.clear();
    for (final session in active) {
      session.leave();
    }
    _link?.down();
  }
}

class _SessionFeed {
  _SessionFeed(this._node, this.key, this.feed, this.instanceId, this._push, this._released);

  static const _notLive = DshRemoteException(
    'agent-backends/not-live',
    'this session is no longer running on the Host',
  );

  final HiveNode _node;
  final String key;
  final String feed;
  final String? instanceId;
  final void Function(_SessionFeed session) _released;
  final void Function(AgentChannelPush push) _push;
  final _copy = Feed(epoch: '', maxEntries: 20001); // Host MAX_LOG + 1 host.state slot
  FeedSubscription? _sub;
  Completer<void>? _ready;

  /// Where the Host's feed stood when it first answered on this link.
  int? _aim;

  /// How far whoever attached has been told; null while nobody listens.
  int? _told;
  bool _resetPending = false;
  JsonMap? _state;
  int _statePos = 0;
  bool _awaitingState = false;

  bool ended = false;
  bool _delivering = false;

  /// Completes once everything up to the Host's answer is here.
  Future<AgentAttachment> follow(JsonMap view, Duration timeout) async {
    final ready = _ready ??= Completer<void>()..future.ignore();
    _sub ??= _node.subscribe(
      feed,
      _take,
      from: FeedPosition(epoch: _copy.epoch.isEmpty ? null : _copy.epoch, after: _copy.head),
      onGone: _gone,
    );
    _settle();
    await ready.future.timeout(
      timeout,
      onTimeout: () {
        // A new attach must send a new subscription, even on the same link.
        const error = DshTransportException('agent session timed out');
        if (identical(_ready, ready) && !ready.isCompleted) {
          ready.completeError(error);
          leave();
        }
        throw error;
      },
    );
    if (ended) throw _notLive;
    if (!identical(_ready, ready)) throw const DshClosedException('agent attachment detached');
    return _attachment(view);
  }

  /// The link went away: the subscription goes on where it was once there is
  /// another, but says nothing until somebody attaches again.
  void pause() {
    _told = _aim = null;
    _delivering = false;
    _resetPending = false;
    if (_ready?.isCompleted ?? false) _ready = null;
  }

  void leave() {
    if (_ready case final ready? when !ready.isCompleted) {
      ready.completeError(const DshClosedException('agent attachment detached'));
    }
    pause();
    _sub?.close();
    _sub = null;
    _released(this);
  }

  void _take(List<FeedEntry> entries, FeedChange change) {
    if (change.reset) {
      _copy.restart(change.epoch, change.floor ?? 0);
      _state = null;
      _statePos = 0;
      _awaitingState = false;
      if (_told == null) _resetPending = true;
    }
    _copy.accept(entries);
    _aim ??= change.head;
    for (final entry in entries) {
      final event = asMap(entry.body);
      if (event?['type'] == 'host.closed') {
        ended = true;
        if (_told == null && !_delivering) return _gone();
      } else if (event?['type'] == 'host.state') {
        _state = event;
        _statePos = entry.pos;
        _awaitingState = false;
      } else if (event?['type'] == 'turn.start' && event?['parentCallId'] == null) {
        // A new turn and its host.state can straddle two feed chunks.
        // Neither the previous idle report nor its cancel target applies.
        _state = null;
        _statePos = 0;
        _awaitingState = true;
      }
    }
    _settle();
    if (_told != null) _tell(reset: change.reset);
  }

  void _settle() {
    final aim = _aim, ready = _ready;
    if (aim != null && _copy.head >= aim && ready != null && !ready.isCompleted) ready.complete();
  }

  void _gone() {
    ended = true;
    if (_ready case final ready? when !ready.isCompleted) ready.completeError(_notLive);
    if (_told != null || _delivering) _push(AgentClosedPush(key, 'ended'));
    leave();
  }

  List<JsonMap> _eventsAfter(int pos) => [
    for (final entry in _copy.after(pos))
      if (asMap(entry.body) case final event? when !(asString(event['type']) ?? '').startsWith('host.')) event,
  ];

  AgentAttachment _attachment(JsonMap view) {
    // Seed state from the attach view when a trimmed feed predates `host.state`
    // so subsequent delta pushes keep the active turn target for cancel.
    _state ??= {
      if (view.containsKey('instanceId')) 'instanceId': view['instanceId'],
      if (view.containsKey('activeTurn')) 'activeTurn': view['activeTurn'],
      if (view.containsKey('cost')) 'cost': view['cost'],
    };
    final at = _copy.head;
    _resetPending = false;
    // Whoever attached takes the log in before it is told what came since.
    final ready = _ready;
    _delivering = true;
    Timer.run(() {
      if (!identical(_ready, ready)) return;
      _delivering = false;
      final reset = _resetPending;
      _resetPending = false;
      _told = at;
      _tell(reset: reset);
    });
    final snapshot = {...view, ...?_state, 'events': _eventsAfter(0)};
    // The feed may advance between the RPC view and attachment. An idle
    // snapshot cannot conclude a start whose own state is still in flight.
    if (_awaitingState && snapshot['activeTurn'] == null) snapshot.remove('activeTurn');
    final active = _turnOf(view), ended = _endedTurnOf(snapshot);
    if (active != null && ended != null && active.instanceId == ended.instanceId) {
      if (ended.turnToken >= active.turnToken) {
        snapshot['status'] = 'idle';
      } else {
        snapshot['activeTurn'] = view['activeTurn'];
      }
    }
    return AgentAttachment.fromJson(snapshot);
  }

  void _tell({bool reset = false}) {
    final from = reset ? 0 : _told!;
    if (!reset && from >= _copy.head) return;
    final closed = _copy
        .after(from)
        .map((entry) => asMap(entry.body))
        .where((event) => event?['type'] == 'host.closed')
        .firstOrNull;
    _told = _copy.head;
    final state = _state ?? const {};
    _push(
      AgentEventsPush(
        key,
        _eventsAfter(from),
        turn: _turnOf(state),
        endedTurn: _statePos > from ? _endedTurnOf(state) : null,
        cost: AgentSessionCost.fromJson(state['cost']),
        reset: reset,
      ),
    );
    if (closed != null) {
      _push(AgentClosedPush(key, asString(closed['reason']) ?? 'closed'));
      leave();
    }
  }
}
