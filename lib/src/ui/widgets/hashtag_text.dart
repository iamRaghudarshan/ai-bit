import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../core/hashtags.dart';
import '../../data/comments_client.dart' show splitCommentTimestamps;
import '../search_page.dart';

/// Text whose #hashtags are blue and open a search for the tag, as YouTube's
/// do in descriptions, comments and Shorts captions.
class HashtagText extends StatefulWidget {
  const HashtagText(
    this.text, {
    super.key,
    this.style,
    this.tagColor,
    this.tagStyle,
    this.maxLines,
    this.overflow,
    this.selectable = false,
    this.beforeOpen,
    this.onTimestamp,
  });

  final String text;
  final TextStyle? style;
  final Color? tagColor;

  /// Merged over the tag colour - Shorts captions draw tags bold white.
  final TextStyle? tagStyle;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool selectable;

  /// Runs before the search opens - a sheet closes itself here.
  final VoidCallback? beforeOpen;

  /// When set, timestamps like 2:35 or 1:02:03 are links that call this -
  /// the description's "jump to" times, as on YouTube.
  final void Function(Duration)? onTimestamp;

  @override
  State<HashtagText> createState() => _HashtagTextState();
}

class _HashtagTextState extends State<HashtagText> {
  final _recognizers = <TapGestureRecognizer>[];

  void _clear() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  void _open(String tag) {
    final nav = Navigator.of(context, rootNavigator: true);
    widget.beforeOpen?.call();
    SearchPage.open(nav.context, initialQuery: '#$tag');
  }

  @override
  Widget build(BuildContext context) {
    _clear();
    final color = widget.tagColor ??
        (Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFF3EA6FF)
            : const Color(0xFF065FD4));
    List<InlineSpan> tags(String text) => [
          for (final run in splitHashtags(text))
            if (run.isTag)
              TextSpan(
                text: run.text,
                style: TextStyle(color: color).merge(widget.tagStyle),
                recognizer:
                    (TapGestureRecognizer()..onTap = () => _open(run.tag!))
                      .._register(_recognizers),
              )
            else
              TextSpan(text: run.text),
        ];
    final onTimestamp = widget.onTimestamp;
    final spans = <InlineSpan>[
      if (onTimestamp == null)
        ...tags(widget.text)
      else
        for (final part in splitCommentTimestamps(widget.text))
          if (part.seekTo == null)
            ...tags(part.text)
          else
            TextSpan(
              text: part.text,
              style: TextStyle(color: color, fontWeight: FontWeight.w500),
              recognizer:
                  (TapGestureRecognizer()..onTap = () => onTimestamp(part.seekTo!))
                    .._register(_recognizers),
            ),
    ];
    final span = TextSpan(style: widget.style, children: spans);
    if (widget.selectable) return SelectableText.rich(span);
    return Text.rich(
      span,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
    );
  }
}

extension on TapGestureRecognizer {
  void _register(List<TapGestureRecognizer> into) => into.add(this);
}
