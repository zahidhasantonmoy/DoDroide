import 'package:flutter/material.dart';
import '../../core/widgets/hardening_widgets.dart';
import '../../engine/editor/file_version_tracker.dart';

enum ConflictResolutionChoice { mergeAttempt, loadLatest, overwrite, cancel }

/// Shows the Stitch **Conflict Dialog** (Feature B) for Phone ↔ PC edits.
Future<ConflictResolutionChoice> showFileConflictDialog(
  BuildContext context, {
  required String filePath,
  required SaveConflictException conflict,
}) async {
  final ts =
      '${conflict.currentVersion.lastWriterTs.hour.toString().padLeft(2, '0')}:${conflict.currentVersion.lastWriterTs.minute.toString().padLeft(2, '0')}';
  final result = await showDialog<ConflictResolutionChoice>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(16),
      child: SingleChildScrollView(
        child: ConflictDialogCard(
          title: 'File changed on ${conflict.currentVersion.lastWriterDevice}',
          subtitle:
              '$filePath was edited on ${conflict.currentVersion.lastWriterDevice} at $ts — your copy is older.',
          leftLabel: 'Your copy (${conflict.expectedBaseHash})',
          leftExcerpt: _excerpt(conflict.incomingContent),
          rightLabel: 'Latest (${conflict.currentVersion.contentHash})',
          rightExcerpt: _excerpt(conflict.currentContent),
          overlapNote: 'Overlapping lines marked amber — checkpoint created before saving.',
          onMergeAttempt: () =>
              Navigator.of(ctx).pop(ConflictResolutionChoice.mergeAttempt),
          onLoadLatest: () =>
              Navigator.of(ctx).pop(ConflictResolutionChoice.loadLatest),
          onOverwrite: () =>
              Navigator.of(ctx).pop(ConflictResolutionChoice.overwrite),
          onCancel: () =>
              Navigator.of(ctx).pop(ConflictResolutionChoice.cancel),
        ),
      ),
    ),
  );
  return result ?? ConflictResolutionChoice.cancel;
}

String _excerpt(String text) {
  final lines = text.split('\n');
  return lines.take(8).join('\n');
}
