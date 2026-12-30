part of '../artifact_preview.dart';

class _WordPreview extends ConsumerStatefulWidget {
  const _WordPreview({super.key, required this.sessionId, required this.artifact, required this.onOpen});

  final String sessionId;
  final Artifact artifact;
  final VoidCallback? onOpen;

  @override
  ConsumerState<_WordPreview> createState() => _WordPreviewState();
}

class _WordPreviewState extends ConsumerState<_WordPreview> {
  late Future<List<WordBlock>> _document = _load();

  Future<List<WordBlock>> _load() async {
    final files = ref.read(artifactFilesProvider);
    final source = await _absolute(ref, widget.sessionId, widget.artifact);
    final file = await files.materialize(widget.sessionId, source, maxBytes: _officePreviewBytes);
    if (await file.length() > _officePreviewBytes) throw const ArtifactError('workspace-file/too-large');
    return compute(parseDocx, await file.readAsBytes());
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<WordBlock>>(
    future: _document,
    builder: (context, result) {
      if (result.error case final error?) {
        return _noticeFor(
          error,
          artifact: widget.artifact,
          onRetry: () => setState(() => _document = _load()),
          onOpen: widget.onOpen,
        );
      }
      final blocks = result.data;
      if (blocks == null) return const _Spinner();
      final text = Theme.of(context).textTheme;
      return SelectionArea(
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          itemCount: blocks.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Text(
                  context.l10n.fileWordTextNote,
                  style: text.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
                ),
              );
            }
            final block = blocks[index - 1];
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: switch (block) {
                WordParagraph(:final heading, :final listed, text: final value) => Text(
                  listed ? '• $value' : value,
                  style: switch (heading) {
                    0 => text.bodyLarge?.copyWith(height: 1.6),
                    1 => text.headlineSmall,
                    2 => text.titleLarge,
                    _ => text.titleMedium,
                  },
                ),
                WordTable(:final grid) => SizedBox(
                  height: SheetTable.rowHeight * grid.rows.length.clamp(2, 8) + 48,
                  child: SheetTable(grid: grid),
                ),
              },
            );
          },
        ),
      );
    },
  );
}
