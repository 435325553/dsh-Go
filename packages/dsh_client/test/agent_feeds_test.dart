// AgentChannel reading sessions as feeds, against a Host made of the same node.
// dart test test/agent_feeds_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_client/src/hive/node.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

const key = 'claude/s1';

class _Socket extends StreamView<dynamic> implements WebSocket {
  _Socket(_Host host) : this._(host, StreamController<dynamic>());
  _Socket._(this.host, this.incoming) : super(incoming.stream);

  final _Host host;
  final StreamController<dynamic> incoming;
  HiveLink? link;

  void send(Object? message) {
    if (incoming.isClosed) return;
    final text = jsonEncode(message);
    host.bytes += text.length;
    incoming.add(text);
  }

  @override
  void add(dynamic data) {
    final message = jsonDecode(data as String);
    if (message is List<Object?>) {
      if (host.ignoreOpen && message.first == 'open') return;
      return link!.receive(message);
    }
    final request = message as Map<String, Object?>, op = request['op'];
    host.ops.add(op);
    void answer(Object? result) => send({'id': request['id'], 'ok': true, 'result': result});
    switch (op) {
      case 'link' when host.links:
        answer({'v': 1, 'node': host.node.id});
        link = host.node.link(request['node']! as String, send);
      case 'attach':
        final requested = request['key']! as String;
        final reply = {
          'key': requested,
          'sessionId': requested.split('/').last,
          'backendId': 'claude',
          ...?host.attachFields,
          if (request['feed'] == true) 'feed': '${host.node.id}/s/$requested' else 'events': host.events,
        };
        if (host.attachGate case final gate?) {
          unawaited(gate.future.then((_) => answer(reply)));
        } else {
          answer(reply);
        }
      case 'permission':
        answer(host.already == null ? {} : {'already': host.already});
      case 'detach':
        answer({});
      default:
        send({
          'id': request['id'],
          'ok': false,
          'error': {'code': 'unknown-op', 'message': 'unknown op $op'},
        });
    }
  }

  void drop() {
    link?.down();
    unawaited(incoming.close());
  }

  @override
  Future<void> close([int? code, String? reason]) async => drop();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Host {
  _Host({this.links = true});

  final bool links;
  final node = HiveNode('host');
  final ops = <Object?>[];
  final events = <Object?>[];
  var bytes = 0;
  var ignoreOpen = false;
  String? already;
  Completer<void>? attachGate;
  Map<String, Object?>? attachFields;
  late _Socket socket;

  AgentChannel channel() {
    final channel = AgentChannel(() async => socket = _Socket(this));
    addTearDown(channel.dispose);
    return channel;
  }

  void say(Object? text, [Map<String, Object?>? notes]) {
    final event = {'type': 'notice', 'text': text};
    events.add(event);
    node.feed('s/$key').append(event, notes);
  }

  void tell(Map<String, Object?> event) => node.feed('s/$key').append(event);
}

Iterable<Object?> texts(List<Map<String, Object?>> events) => events.map((event) => event['text']);
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  test('attaching brings the log, then what follows, each once', () async {
    final host = _Host()
          ..say('one')
          ..say('two'),
        channel = host.channel(),
        pushed = <Object?>[];
    channel.pushes.listen((push) => pushed.addAll(texts((push as AgentEventsPush).events)));
    final attachment = await channel.attach(key);
    host.say('three'); // before anybody could have taken the attachment in
    expect(texts(attachment.events), ['one', 'two']);
    await settle();
    host.say('four');
    await settle();
    expect(pushed, ['three', 'four']);
  });

  test('after a dropped socket only what was missed is sent', () async {
    final host = _Host();
    for (var i = 0; i < 400; i++) {
      host.say('event $i, long enough to be worth not sending twice');
    }
    final channel = host.channel(), downs = <AgentChannelPush>[];
    channel.pushes.listen((push) => push is AgentChannelDown ? downs.add(push) : null);
    await channel.attach(key);
    await settle();
    final whole = host.bytes;
    host.socket.drop();
    await settle();
    expect(downs, hasLength(1));
    host.say('missed');
    host.bytes = 0;
    final again = await channel.attach(key);
    expect(texts(again.events).last, 'missed');
    expect(again.events, hasLength(401));
    expect(host.bytes, lessThan(whole ~/ 50));
  });

  test('the running turn and the end of the session come along the feed', () async {
    final host = _Host()..say('one');
    host.tell({
      'type': 'host.state',
      'instanceId': 'i1',
      'activeTurn': {'turn': 1, 'turnToken': 4},
    });
    final channel = host.channel(), pushed = <AgentChannelPush>[];
    channel.pushes.listen(pushed.add);
    final attachment = await channel.attach(key);
    expect(attachment.session.turn, (instanceId: 'i1', turnToken: 4));
    expect(attachment.events, hasLength(1));
    await settle();
    host.tell({'type': 'host.state', 'instanceId': 'i1', 'activeTurn': null});
    host.tell({'type': 'host.closed', 'reason': 'ended'});
    await settle();
    expect((pushed.whereType<AgentEventsPush>().last).turn, isNull);
    expect((pushed.last as AgentClosedPush).reason, 'ended');
  });

  test('#4009 a turn starting after the view outranks its idle snapshot, including a feed reset', () async {
    final host = _Host()..attachFields = {'instanceId': 'i1', 'activeTurn': null, 'status': 'idle'};
    const idle = {'type': 'host.state', 'instanceId': 'i1', 'activeTurn': null, 'lastTurnToken': 2};
    host.tell(idle);
    host.tell({'type': 'turn.start', 'turn': 3});
    final channel = host.channel(), pushed = <AgentEventsPush>[];
    channel.pushes.listen((push) => pushed.add(push as AgentEventsPush));
    final live = await channel.attach(key);
    expect(live.idle, isFalse);
    await settle();
    host.node.feed('s/$key').restart('new', 50);
    host.tell(idle);
    host.tell({'type': 'turn.start', 'turn': 4});
    await settle();
    expect(pushed.last.events.last['turn'], 4);
    expect(pushed.last.endedTurn, isNull);
  });

  test('#4009 a newer feed ending outranks an active snapshot', () async {
    final host = _Host()..attachFields = {'instanceId': 'i1', 'activeTurn': {'turnToken': 2}, 'status': 'running'};
    host.tell({'type': 'turn.start', 'turn': 3});
    host.tell({'type': 'host.state', 'instanceId': 'i1', 'activeTurn': null, 'lastTurnToken': 3});
    final channel = host.channel();
    final idle = await channel.attach(key);
    expect(idle.idle, isTrue);
    expect(idle.session.turn, isNull);
  });

  test('#4009 feed idle belongs only to its turn, not subsequent deltas', () async {
    final host = _Host()..say('ready');
    final channel = host.channel(), pushed = <AgentEventsPush>[];
    channel.pushes.listen((push) => pushed.add(push as AgentEventsPush));
    await channel.attach(key);
    await settle();
    host.tell({'type': 'host.state', 'instanceId': 'i1', 'activeTurn': null, 'lastTurnToken': 4});
    await settle();
    expect(pushed.last.endedTurn, (instanceId: 'i1', turnToken: 4));
    host.say('between');
    await settle();
    expect(pushed.last.endedTurn, isNull);
    host.tell({'type': 'turn.start', 'turn': 5});
    await settle();
    expect(pushed.last.endedTurn, isNull);
    host.tell({'type': 'host.state', 'instanceId': 'i1', 'activeTurn': {'turn': 5, 'turnToken': 5}});
    await settle();
    expect(pushed.last.turn, (instanceId: 'i1', turnToken: 5));
    host.tell({'type': 'turn.start', 'turn': 6});
    await settle();
    expect(pushed.last.turn, isNull);
  });

  test('a session that is gone when it is read says so', () async {
    final host = _Host(), channel = host.channel();
    await expectLater(
      channel.attach(key),
      throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'agent-backends/not-live')),
    );
    // The same session may have been resumed on another device.
    host.say('resumed');
    expect(texts((await channel.attach(key)).events), ['resumed']);
  });

  test('a replacement with the same key and feed has its own history and turn', () async {
    final host = _Host()
      ..attachFields = {
        'instanceId': 'first',
        'activeTurn': {'turnToken': 5},
      }
      ..say('old');
    final channel = host.channel();
    await channel.attach(key);
    await settle();
    host.node.feeds.remove('s/$key');
    host.attachFields = {'instanceId': 'second', 'activeTurn': null};
    host.say('replacement');
    final fresh = await channel.attach(key);
    expect(texts(fresh.events), ['replacement']);
    expect(fresh.session.instanceId, 'second');
    expect(fresh.session.turn, isNull);
  });

  test('a replacement can attach while the previous instance is still waiting for history', () async {
    final host = _Host()
      ..attachFields = {'instanceId': 'first'}
      ..ignoreOpen = true;
    final channel = host.channel();
    final previous = expectLater(channel.attach(key), throwsA(isA<DshClosedException>()));
    await settle();
    expect(host.ops, ['link', 'attach']);
    host
      ..ignoreOpen = false
      ..attachFields = {'instanceId': 'second'}
      ..say('fresh history');
    final fresh = await channel.attach(key);
    await previous;
    expect(texts(fresh.events), ['fresh history']);
    expect(host.node.feeds['s/$key']!.readers, hasLength(1));
  });

  test('a session closing immediately after attach delivers the final event and close only once', () async {
    final host = _Host()..say('history');
    final channel = host.channel(), pushed = <AgentChannelPush>[];
    channel.pushes.listen(pushed.add);
    expect(texts((await channel.attach(key)).events), ['history']);
    host
      ..say('final')
      ..tell({'type': 'host.closed', 'reason': 'parked'});
    await settle();
    expect(texts(pushed.whereType<AgentEventsPush>().expand((p) => p.events).toList()), ['final']);
    expect(pushed.whereType<AgentClosedPush>().single.reason, 'parked');
    expect(host.node.feeds['s/$key']!.readers, isEmpty);
  });

  test('a terminal entry in the first history chunk cannot produce a live attachment', () async {
    final host = _Host()
      ..say('old')
      ..tell({'type': 'host.closed', 'reason': 'ended'});
    final channel = host.channel();
    await expectLater(
      channel.attach(key),
      throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'agent-backends/not-live')),
    );
    host.node.feeds.remove('s/$key');
    host.say('resumed');
    expect(texts((await channel.attach(key)).events), ['resumed']);
  });

  test('detaching before an attach reply cannot start a late subscription', () async {
    final gate = Completer<void>();
    final host = _Host()
      ..attachGate = gate
      ..say('old');
    final channel = host.channel();
    final pending = channel.attach(key);
    await settle();
    expect(host.ops, ['link', 'attach']);
    await channel.detach(key);
    gate.complete();
    await expectLater(pending, throwsA(isA<DshClosedException>()));
    expect(host.node.feeds['s/$key']!.readers, isEmpty);
  });

  test('leaving simultaneous sessions releases the least recently detached history', () async {
    final host = _Host(), channel = host.channel();
    final payload = 'x' * 8192;
    for (var i = 0; i < 5; ++i) {
      host.node.feed('s/claude/s$i').append({'type': 'notice', 'text': payload});
      await channel.attach('claude/s$i');
    }
    for (var i = 4; i >= 0; --i) {
      await channel.detach('claude/s$i');
    }
    host.bytes = 0;
    await channel.attach('claude/s4');
    expect(host.bytes, greaterThan(payload.length), reason: 'the oldest idle history was released');
    host.bytes = 0;
    await channel.attach('claude/s0');
    expect(host.bytes, lessThan(payload.length), reason: 'the latest history is still resumable');
  });

  test('retaining four idle histories never loses a fifth live subscription', () async {
    final host = _Host(), channel = host.channel();
    for (var i = 0; i < 5; ++i) {
      final current = 'claude/s$i';
      host.node.feed('s/$current').append({'type': 'notice', 'text': '$i'});
      await channel.attach(current);
    }
    await settle();
    await channel.detach('claude/s4');
    await settle();
    expect(host.node.feeds['s/claude/s4']!.readers, isEmpty);
    expect(host.node.feeds['s/claude/s0']!.readers, isNotEmpty);
  });

  test('a stalled history subscription times out and can be retried on the same link', () {
    fakeAsync((clock) {
      final host = _Host()
        ..ignoreOpen = true
        ..say('history');
      final channel = AgentChannel(() async => host.socket = _Socket(host));
      final errors = <Object>[];
      for (var i = 0; i < 2; i++) {
        unawaited(channel.attach(key).then<void>((_) => fail('unexpected feed'), onError: errors.add));
      }
      clock.elapse(const Duration(seconds: 91));
      expect(errors, hasLength(2));
      expect(
        errors,
        everyElement(isA<DshTransportException>().having((e) => e.message, 'message', contains('timed out'))),
      );
      host.ignoreOpen = false;
      AgentAttachment? attachment;
      channel.attach(key).then((a) => attachment = a);
      clock.elapse(Duration.zero);
      expect(texts(attachment!.events), ['history']);
      expect(host.ops, ['link', 'attach', 'attach', 'attach']);
      unawaited(channel.dispose());
      clock.flushMicrotasks();
    });
  });

  test('an older Host is read as before, and asked about links once', () async {
    final host = _Host(links: false)..say('one'), channel = host.channel();
    expect(texts((await channel.attach(key)).events), ['one']);
    await channel.attach(key);
    expect(host.ops, ['link', 'attach', 'attach']);
  });

  test('an approval another client answered first says how', () async {
    final host = _Host(), channel = host.channel();
    expect(await channel.respondPermission(key, 'r1', 'allow-once'), isNull);
    host.already = 'rejected';
    expect(await channel.respondPermission(key, 'r1', 'allow-once'), 'rejected');
  });

  test('attaching to a feed without host.state preserves attach turn target across subsequent pushes', () async {
    final host = _Host()
      ..attachFields = {
        'instanceId': 'i-trimmed',
        'activeTurn': {'turn': 2, 'turnToken': 9},
      }
      ..say('mid-turn');
    final channel = host.channel(), pushed = <AgentEventsPush>[];
    channel.pushes.listen((push) {
      if (push is AgentEventsPush) pushed.add(push);
    });
    final attachment = await channel.attach(key);
    expect(attachment.session.turn, (instanceId: 'i-trimmed', turnToken: 9));
    await settle();
    host.say('next delta');
    await settle();
    expect(pushed, hasLength(1));
    expect(pushed.single.turn, (instanceId: 'i-trimmed', turnToken: 9));
  });
}
