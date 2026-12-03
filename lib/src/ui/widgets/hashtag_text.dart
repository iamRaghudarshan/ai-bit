import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../core/hashtags.dart';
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
    final spans = <InlineSpan>[
      for (final run in splitHashtags(widget.text))
        if (run.isTag)
          TextSpan(
            text: run.text,
            style: TextStyle(color: color).merge(widget.tagStyle),
            recognizer: (TapGestureRecognizer()..onTap = () => _open(run.tag!))
              .._register(_recognizers),
          )
        else
          TextSpan(text: run.text),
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
