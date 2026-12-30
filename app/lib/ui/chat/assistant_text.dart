/// The text shown by default also bounds automatic translation and speech.
/// Only a deliberate action on the expanded reply can include hidden context.
class AssistantText {
  AssistantText._(this.original, this.reasoning, this.body);

  factory AssistantText(String text, {String reasoning = '', bool streaming = false}) {
    final (original, thought) = _messageParts(text.trimRight(), reasoning.trim(), streaming);
    final end = _contextStart(original);
    return AssistantText._(original, thought, end == null ? original : original.substring(0, end).trimRight());
  }

  final String original;
  final String reasoning;
  final String body;
  bool get hasContext => original.length != body.length;

  // Exact, stand-alone tool closers only. Leave examples inside prose alone.
  static const strayClosers = '</｜｜DSML｜｜ invoke>\n</｜｜DSML｜｜ calls>';
  String get automaticBody => body == strayClosers ? '' : body;

  /// Some providers prepend their reasoning to the text channel as a block.
  /// Only split a leading block. Inline examples and unfinished stored text
  /// remain intact, as does the original transcript used for exports.
  static (String, String) _messageParts(String text, String native, bool streaming) {
    const open = '<thinking>';
    const close = '</thinking>';
    if (!text.startsWith(open)) return (text, native);
    final end = text.indexOf(close, open.length);
    if (end < 0 && !streaming) return (text, native);
    final after = end < 0 ? '' : text.substring(end + close.length);
    if (after.isNotEmpty && !after.startsWith('\n') && !after.startsWith('\r\n')) return (text, native);
    final tagged = text.substring(open.length, end < 0 ? text.length : end).trim();
    final reasoning = native.isEmpty || tagged == native
        ? tagged
        : tagged.isEmpty
        ? native
        : '$native\n\n$tagged';
    // Only drop the block separator. Indentation can mark a code block.
    return (after.replaceFirst(RegExp(r'^(?:\r?\n)+'), ''), reasoning);
  }

  // Some replies echo a complete DSH time annotation after a role boundary,
  // or a runtime snapshot including the working directory. This is still
  // model-authored text: offer the original, never rewrite the transcript.
  static final _timedRole = RegExp(
    r'(^|\n|[。！？.!?…\p{So}]\s+)user\s*\(Time sampled while preparing turn \d+, step \d+: '
    r'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d(?:\[[^\]\r\n]+\])?\)(?=\s|$)',
    unicode: true,
  );

  static const _snapshotHeader = 'Current runtime context. This snapshot supersedes earlier runtime-context snapshots.';
  static final _snapshotRole = RegExp(r'^user\r?\n' + RegExp.escape(_snapshotHeader), multiLine: true);

  static int? _contextStart(String text) {
    const cwd = '\nCurrent working directory: "';
    if ((text.startsWith(_snapshotHeader) || text.startsWith('<system-reminder>\n$_snapshotHeader')) &&
        text.contains(cwd)) {
      return 0;
    }
    if (text.contains('~~~') || text.contains('`')) return null;
    if (text.contains(_snapshotHeader)) {
      final role = _snapshotRole.firstMatch(text);
      if (role != null && text.contains(cwd, role.end)) return role.start;
    }
    if (!text.contains('Time sampled while preparing turn ')) return null;
    final match = _timedRole.firstMatch(text);
    if (match == null) return null;
    final start = match.start + match[1]!.length;
    final line = text.substring(text.lastIndexOf('\n', start) + 1, start);
    return line.trimLeft().startsWith('>') ? null : start;
  }
}
