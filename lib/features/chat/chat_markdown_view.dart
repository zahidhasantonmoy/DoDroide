import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';

/// Zero-dependency lightweight Markdown renderer for Chat bubbles:
/// supports fenced code blocks with 1-tap Copy, inline `code`, and **bold**
/// in crisp high-contrast `onSurface` typography.
class ChatMarkdownView extends StatelessWidget {
  const ChatMarkdownView({super.key, required this.text, this.textColor});

  final String text;
  final Color? textColor;

  static final RegExp _fenceRe = RegExp(
    r'```([A-Za-z0-9_+-]*)\n?([\s\S]*?)```',
  );

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final fg = textColor ?? c.onSurface;
    final widgets = <Widget>[];
    var cursor = 0;

    for (final match in _fenceRe.allMatches(text)) {
      if (match.start > cursor) {
        final prose = text.substring(cursor, match.start).trim();
        if (prose.isNotEmpty) {
          widgets.add(_buildProse(context, prose, fg));
        }
      }
      final lang = (match.group(1) ?? '').trim();
      final code = (match.group(2) ?? '').trimRight();
      widgets.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: _CodeBlockCard(language: lang, code: code),
        ),
      );
      cursor = match.end;
    }

    if (cursor < text.length) {
      final tail = text.substring(cursor).trim();
      if (tail.isNotEmpty) {
        widgets.add(_buildProse(context, tail, fg));
      }
    }

    if (widgets.isEmpty) {
      return SelectableText(
        text,
        style: CadenceTypography.bodyMd.copyWith(color: fg, height: 1.45),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: widgets,
    );
  }

  Widget _buildProse(BuildContext context, String prose, Color fg) {
    final c = context.cadence;
    final baseStyle = CadenceTypography.bodyMd.copyWith(
      color: fg,
      height: 1.45,
    );
    final codeStyle = CadenceTypography.monoSm.copyWith(
      color: c.onModePlanContainer,
      backgroundColor: c.surfaceContainerLowest,
    );
    final boldStyle = baseStyle.copyWith(fontWeight: FontWeight.w700);

    final spans = <InlineSpan>[];
    final tokenRe = RegExp(r'(`[^`]+`|\*\*[^*]+\*\*)');
    var idx = 0;
    for (final m in tokenRe.allMatches(prose)) {
      if (m.start > idx) {
        spans.add(TextSpan(text: prose.substring(idx, m.start)));
      }
      final raw = m.group(0)!;
      if (raw.startsWith('`')) {
        spans.add(
          TextSpan(
            text: ' ${raw.substring(1, raw.length - 1)} ',
            style: codeStyle,
          ),
        );
      } else {
        spans.add(
          TextSpan(text: raw.substring(2, raw.length - 2), style: boldStyle),
        );
      }
      idx = m.end;
    }
    if (idx < prose.length) {
      spans.add(TextSpan(text: prose.substring(idx)));
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: SelectableText.rich(TextSpan(style: baseStyle, children: spans)),
    );
  }
}

class _CodeBlockCard extends StatefulWidget {
  const _CodeBlockCard({required this.language, required this.code});

  final String language;
  final String code;

  @override
  State<_CodeBlockCard> createState() => _CodeBlockCardState();
}

class _CodeBlockCardState extends State<_CodeBlockCard> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    setState(() => _copied = true);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: c.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: c.surfaceContainer,
              border: Border(bottom: BorderSide(color: c.outlineVariant)),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(CadenceSpacing.radiusDefault - 1),
              ),
            ),
            child: Row(
              children: [
                Text(
                  widget.language.isEmpty ? 'code' : widget.language,
                  style: CadenceTypography.monoSm.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: _copy,
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusXs),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _copied ? Icons.check : Icons.content_copy,
                          size: 13,
                          color: _copied
                              ? c.onSuccessContainer
                              : c.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _copied ? 'Copied' : 'Copy',
                          style: CadenceTypography.labelSm.copyWith(
                            color: _copied
                                ? c.onSuccessContainer
                                : c.onSurfaceVariant,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(10),
            child: SelectableText(
              widget.code,
              style: CadenceTypography.monoSm.copyWith(
                color: c.onSurface,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
