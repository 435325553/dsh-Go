part of 'sheet_files.dart';

/// Reading order in a Word text preview. Only the main document is read:
/// links contribute their label, never their target or any related resource.
sealed class WordBlock {
  const WordBlock();
}

class WordParagraph extends WordBlock {
  const WordParagraph(this.text, {this.heading = 0, this.listed = false});
  final String text;
  final int heading;
  final bool listed;
}

class WordTable extends WordBlock {
  const WordTable(this.grid);
  final SheetGrid grid;
}

final _headingStyle = RegExp(r'^(?:heading|标题)\s*([1-9])$', caseSensitive: false);

List<WordBlock> parseDocx(Uint8List bytes, {int maxXmlBytes = 16 * 1024 * 1024}) {
  final Uint8List? xml;
  try {
    xml = _Zip(bytes).read('word/document.xml', maxBytes: maxXmlBytes);
  } on archive.ArchiveException {
    throw const SheetFormatException('unreadable Word document');
  } on FormatException {
    throw const SheetFormatException('invalid Word document');
  }
  if (xml == null) throw const SheetFormatException('no Word document');

  final blocks = <WordBlock>[];
  final paragraph = StringBuffer();
  final cell = <String>[];
  var rows = <List<String>>[];
  var row = <String>[];
  var depth = 0;
  var heading = 0;
  var listed = false;
  var inText = false;
  var skip = 0;
  for (final token in _Xml(decodeTableText(xml)).tokens()) {
    if (token is _Text) {
      if (inText && skip == 0) paragraph.write(token.text);
      continue;
    }
    final tag = token as _Tag;
    if (skip > 0) {
      if (!tag.selfClosing) skip += tag.closing ? -1 : 1;
      continue;
    }
    if (tag.closing) {
      switch (tag.name) {
        case 't':
          inText = false;
        case 'p':
          final text = paragraph.toString().trim();
          if (text.isEmpty) continue;
          if (depth > 0) {
            cell.add(text);
          } else {
            blocks.add(WordParagraph(text, heading: heading, listed: listed));
          }
        case 'tc' when depth == 1:
          row.add(cell.join('\n'));
          cell.clear();
        case 'tr' when depth == 1:
          if (row.isNotEmpty) rows.add(row);
          row = [];
        case 'tbl':
          depth--;
          if (depth == 0 && rows.isNotEmpty) {
            blocks.add(WordTable(SheetGrid(name: '', rows: rows)));
            rows = [];
          }
      }
      continue;
    }
    switch (tag.name) {
      case 'del' || 'moveFrom' || 'drawing' || 'pict' || 'object':
        if (!tag.selfClosing) skip = 1;
      case 'tbl':
        if (!tag.selfClosing) depth++;
      case 'p':
        paragraph.clear();
        heading = 0;
        listed = false;
      case 'pStyle':
        final style = tag.attrs['val'] ?? '';
        final level = _headingStyle.firstMatch(style)?[1];
        if (level != null) heading = int.parse(level);
        if (style == 'Title') heading = 1;
        if (style.startsWith('ListBullet') || style.startsWith('ListNumber')) listed = true;
      case 'outlineLvl':
        final level = int.tryParse(tag.attrs['val'] ?? '');
        if (level != null && level < 9) heading = level + 1;
      case 'numId':
        listed = tag.attrs['val'] != '0';
      case 't':
        inText = !tag.selfClosing;
      case 'tab':
        paragraph.write('\t');
      case 'br' || 'cr':
        paragraph.writeln();
    }
  }
  if (blocks.isEmpty) throw const SheetFormatException('no text');
  return blocks;
}
