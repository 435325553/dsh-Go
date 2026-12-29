import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../state/chat_error_text.dart';
import '../../../state/session_detail_state.dart';
import '../../../state/sessions_state.dart';
import '../../common/app_sheet.dart';
import '../../common/sheet_title_bar.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../widgets/question_card.dart';
import 'dock_pill.dart';

/// A timed question no longer owns the composer. Keep a route back to
/// its answers without turning an unrelated new message into an answer.
class QuestionDockSlot extends ConsumerWidget {
  const QuestionDockSlot({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cards = ref.watch(sessionPanelsProvider(sessionId).select((s) => s.continuedQuestions));
    if (cards.isEmpty) return const DockSlot(key: ValueKey('continued'), child: null);
    final title = context.l10n.chatQuestionContinued;
    final count = cards.fold(0, (sum, card) => sum + card.questions.length);
    final summary = count == 1 ? cards.single.questions.first.question : context.l10n.chatQuestionsTitle(count);
    return DockSlot(
      key: const ValueKey('continued'),
      child: GlassSurface(
        tier: GlassTier.chrome,
        borderRadius: DockMetrics.shape,
        grouped: true,
        onTap: () {
          final bucket = PageStorage.of(context);
          showAppSheet<void>(
            context,
            isScrollControlled: true,
            builder: (_) => PageStorage(
              bucket: bucket,
              child: _QuestionSheet(sessionId: sessionId, initial: cards),
            ),
          );
        },
        child: DockRow(
          leading: DockGlyph.icon(AppIcons.question, color: Theme.of(context).colorScheme.primary),
          content: Text.rich(
            TextSpan(
              text: title,
              style: DockText.title(context),
              children: [TextSpan(text: '  $summary', style: DockText.detail(context))],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: DockGlyph.icon(AppIcons.more, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ),
    );
  }
}

class _QuestionSheet extends ConsumerStatefulWidget {
  const _QuestionSheet({required this.sessionId, required this.initial});

  final String sessionId;
  final List<UserQuestionRequest> initial;

  @override
  ConsumerState<_QuestionSheet> createState() => _QuestionSheetState();
}

class _QuestionSheetState extends ConsumerState<_QuestionSheet> {
  String? _error;

  Future<void> _answer(UserQuestionRequest request, List<QuestionAnswer> answers) async {
    if (ref.read(currentSessionProvider) != widget.sessionId) return;
    try {
      final accepted = await ref
          .read(sessionPanelsProvider(widget.sessionId).notifier)
          .answerContinued(request, answers);
      if (mounted && !accepted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(context.l10n.chatQuestionNoLongerPending)));
      }
    } catch (e) {
      if (mounted) setState(() => _error = chatErrorText(e, action: context.l10n.stateChatAnswerFailed));
    }
  }

  @override
  Widget build(BuildContext context) {
    // Never retarget an open sheet to an identically named session on a
    // new host or a later question reusing the same tool call id.
    final selected = ref.watch(currentSessionProvider);
    final current = selected == widget.sessionId
        ? ref.watch(sessionPanelsProvider(widget.sessionId).select((s) => s.continuedQuestions))
        : const <UserQuestionRequest>[];
    final visible = widget.initial.where(current.contains);
    if (visible.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.isCurrentOf(context) == true) Navigator.of(context).pop();
      });
      return const SizedBox.shrink();
    }
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetTitleBar(context.l10n.chatQuestionContinued),
              for (final request in visible) QuestionCard(key: ObjectKey(request), request: request, onAnswer: _answer),
              if (_error case final error?) Text(error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ),
        ),
      ),
    );
  }
}
