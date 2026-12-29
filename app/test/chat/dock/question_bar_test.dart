import 'package:dsh_app/state/session_detail_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/dock/question_bar.dart';
import 'package:dsh_app/ui/chat/widgets/question_card.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/harness.dart';

class _Panels extends SessionPanelsController {
  _Panels(super.sessionId);
  final sent = <List<QuestionAnswer>>[];
  bool offline = false;

  @override
  SessionPanels build() => const SessionPanels(
    continuedQuestions: [
      UserQuestionRequest(
        eventId: 'continued:q',
        sessionId: 's1',
        waitCallId: 'q',
        timed: true,
        questions: [UserQuestion(id: 'note', question: 'Any late notes?')],
      ),
    ],
  );

  @override
  Future<bool> answerContinued(UserQuestionRequest request, List<QuestionAnswer> answers) async {
    if (offline) throw StateError('offline');
    sent.add(answers);
    state = SessionPanels.empty;
    return true;
  }
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<_Panels> mount(WidgetTester tester) async {
    final harness = ChatHarness(session: 's1', extra: [sessionPanelsProvider.overrideWith2(_Panels.new)]);
    usePhoneView(tester);
    mockClipboard(tester);
    await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
    await pumpFrames(tester, 9);
    final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
    return container.read(sessionPanelsProvider('s1').notifier) as _Panels;
  }

  final dock = find.descendant(
    of: find.byType(QuestionDockSlot),
    matching: find.textContaining('Any late notes?', findRichText: true),
  );
  final field = find.descendant(of: find.byType(QuestionCard), matching: find.byType(TextField));

  testWidgets('late answers live above the composer and keep drafts even after a failed RPC', (tester) async {
    final panels = await mount(tester);
    final composer = find.descendant(of: find.byType(Composer), matching: find.byType(TextField));
    expect(tester.getBottomLeft(dock).dy, lessThan(tester.getTopLeft(composer).dy));
    await tester.enterText(composer, 'new prompt');
    await tester.tap(dock);
    await pumpFrames(tester, 6);
    expect(find.text('不回答'), findsNothing);
    await tester.enterText(field, 'send this one');
    await tester.pump();
    panels.offline = true;
    await tester.tap(find.text('提交'));
    await pumpFrames(tester, 4);
    expect(find.textContaining('回答提交失败'), findsOneWidget);
    expect(panels.sent, isEmpty);
    Navigator.of(tester.element(field)).pop();
    await pumpFrames(tester, 6);
    await tester.tap(dock);
    await pumpFrames(tester, 6);
    expect(tester.widget<TextField>(field).controller!.text, 'send this one');
    panels.offline = false;
    await tester.tap(find.text('提交'));
    await pumpFrames(tester, 8);
    expect(find.byType(QuestionCard), findsNothing);
    expect(dock, findsNothing);
    expect(panels.sent.single.single.id, 'note');
    expect(panels.sent.single.single.custom, 'send this one');
    expect(tester.widget<TextField>(composer).controller!.text, 'new prompt');
  });

  testWidgets('switching sessions retires an open answer form', (tester) async {
    final panels = await mount(tester);
    await tester.tap(dock);
    await pumpFrames(tester, 6);
    final container = ProviderScope.containerOf(tester.element(field));
    container.read(currentSessionProvider.notifier).select('s2');
    await pumpFrames(tester, 8);
    expect(find.byType(QuestionCard), findsNothing);
    expect(panels.sent, isEmpty);
  });
}
