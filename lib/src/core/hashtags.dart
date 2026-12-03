/// One run of text: plain, or a hashtag (with [tag] holding the tag
/// without its '#').
class TextRun {
  const TextRun(this.text, [this.tag]);
  final String text;
  final String? tag;
  bool get isTag => tag != null;
}

/// YouTube's hashtag shape: '#' followed by letters, digits or underscores
/// in any script (#मराठी, #日本), not preceded by a word character or '&'
/// (an HTML entity like `&#39;` or a URL fragment is not a tag), and not all
/// digits (#1 is a ranking, not a tag).
final _hashtag = RegExp(r'(?<![\p{L}\p{N}_&/])#([\p{L}\p{M}\p{N}_]+)', unicode: true);

/// Splits [text] into plain runs and hashtag runs, in order.
List<TextRun> splitHashtags(String text) {
  final runs = <TextRun>[];
  var at = 0;
  for (final m in _hashtag.allMatches(text)) {
    final tag = m.group(1)!;
    if (RegExp(r'^\d+$').hasMatch(tag)) continue;
    if (m.start > at) runs.add(TextRun(text.substring(at, m.start)));
    runs.add(TextRun(m.group(0)!, tag));
    at = m.end;
  }
  if (at < text.length) runs.add(TextRun(text.substring(at)));
  return runs;
}

/// The distinct hashtags in [text], in order of appearance.
List<String> hashtagsIn(String text) {
  final seen = <String>{};
  return [
    for (final r in splitHashtags(text))
      if (r.isTag && seen.add(r.tag!.toLowerCase())) r.tag!,
  ];
}
