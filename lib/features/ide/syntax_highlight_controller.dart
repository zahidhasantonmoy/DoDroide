import 'package:flutter/material.dart';
import '../../core/theme/cadence_colors.dart';

/// Lightweight zero-dependency syntax highlighting controller for the code editor.
class SyntaxHighlightController extends TextEditingController {
  SyntaxHighlightController({super.text, required this.colors});

  CadenceColors colors;

  static final RegExp _tokenRegex = RegExp(
    r'(//[^\n]*|#[^\n]*|/\*[\s\S]*?\*/)|' // comments
    r'("(?:\\.|[^"\\])*"|\x27(?:\\.|[^\x27\\])*\x27)|' // strings
    r'\b(import|export|from|class|struct|enum|fun|function|def|return|final|const|var|let|if|else|for|while|switch|case|break|continue|async|await|try|catch|finally|throw|true|false|null|void|int|double|bool|String|Widget|Future|override|package|public|private|static|new)\b|' // keywords
    r'\b(\d+(?:\.\d+)?)\b', // numbers
    multiLine: true,
  );

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final content = text;
    if (content.isEmpty || content.length > 100000) {
      // Skip regex styling on very large buffers to preserve 60/120 FPS typing.
      return TextSpan(style: style, text: content);
    }

    final spans = <TextSpan>[];
    var cursor = 0;

    for (final match in _tokenRegex.allMatches(content)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: content.substring(cursor, match.start)));
      }
      final token = match.group(0)!;
      Color? color;
      if (match.group(1) != null) {
        color = colors.onSurfaceVariant;
      } else if (match.group(2) != null) {
        color = colors.onSuccessContainer;
      } else if (match.group(3) != null) {
        color = colors.onModePlanContainer;
      } else if (match.group(4) != null) {
        color = colors.onWarningContainer;
      }
      spans.add(
        TextSpan(
          text: token,
          style: color != null ? TextStyle(color: color) : null,
        ),
      );
      cursor = match.end;
    }

    if (cursor < content.length) {
      spans.add(TextSpan(text: content.substring(cursor)));
    }
    return TextSpan(style: style, children: spans);
  }
}
