import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../diagnostics/redact.dart';
import '../../l10n/l10n.dart';
import '../../state/app_info.dart';
import '../common/app_dialog.dart';
import '../common/brief_notice.dart';
import '../common/list_page_row.dart';
import '../theme/app_icons.dart';

/// A local, editable template. No diagnostic logs, account or host details
/// are attached, and no GitHub credentials are needed.
class IssueDraftRow extends StatelessWidget {
  const IssueDraftRow({super.key, required this.platform});

  final String platform;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListPageRow(
      icon: AppIcons.feedback,
      title: l10n.diagnosticsIssueDraft,
      subtitle: l10n.diagnosticsIssueDraftHint,
      onTap: () async {
        var draft = '${l10n.diagnosticsIssueDraftTemplate}\n${AppInfo.name} ${AppInfo.version} · $platform';
        final copied = await showAppDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            scrollable: true,
            title: Text(l10n.diagnosticsIssueDraft),
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(AppInfo.officialRepo),
                const SizedBox(height: 12),
                TextFormField(initialValue: draft, minLines: 4, maxLines: 12, onChanged: (value) => draft = value),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(dialog).pop(), child: Text(l10n.commonCancel)),
              FilledButton(
                onPressed: () async {
                  final submitted = draft;
                  final text = redactDiagnostics(submitted, truncateLongLines: false);
                  try {
                    await Clipboard.setData(ClipboardData(text: text));
                  } on PlatformException {
                    if (dialog.mounted) showBriefNotice(dialog, l10n.commonFailedTryAgain);
                    return;
                  }
                  if (dialog.mounted && draft == submitted && ModalRoute.of(dialog)?.isCurrent == true) {
                    Navigator.of(dialog).pop(true);
                  }
                },
                child: Text(l10n.commonCopy),
              ),
            ],
          ),
        );
        if (copied == true && context.mounted) showBriefNotice(context, l10n.commonCopied);
      },
    );
  }
}
