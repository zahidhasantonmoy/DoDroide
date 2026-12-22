import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/key_pool_store.dart';
import '../storage/storage_repository.dart';

/// Reusable bottom sheet for importing `freellmapi-keys.json` via file upload or copy-paste.
class FreeLlmApiImportSheet extends ConsumerStatefulWidget {
  const FreeLlmApiImportSheet({super.key});

  static Future<ImportSummary?> show(BuildContext context) {
    return showModalBottomSheet<ImportSummary>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const FreeLlmApiImportSheet(),
    );
  }

  @override
  ConsumerState<FreeLlmApiImportSheet> createState() =>
      _FreeLlmApiImportSheetState();
}

class _FreeLlmApiImportSheetState extends ConsumerState<FreeLlmApiImportSheet> {
  final _ctrl = TextEditingController();
  bool _replace = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      final text = await ref.read(safChannelProvider).pickJsonFileText();
      if (text != null && text.trim().isNotEmpty && mounted) {
        _ctrl.text = text;
        await _importText(text);
        return;
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importText(String raw) async {
    if (raw.trim().isEmpty) {
      setState(() => _error = 'Paste freellmapi-keys.json or pick a file.');
      return;
    }
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      final summary = await ref
          .read(keyPoolControllerProvider.notifier)
          .importJson(raw, replace: _replace);
      if (summary.addedCount == 0 && summary.skippedDuplicates == 0) {
        setState(() {
          _error = 'No valid API keys found in the provided JSON.';
          _busy = false;
        });
        return;
      }
      if (mounted) Navigator.of(context).pop(summary);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Invalid JSON: $e';
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Import FreeLLMAPI Keys',
              style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
            ),
            const SizedBox(height: 6),
            Text(
              'Upload freellmapi-keys.json or paste its contents below. All keys are stored encrypted inside Android Hardware Keystore.',
              style: CadenceTypography.bodySm.copyWith(
                color: c.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            CadenceButton(
              label: 'Upload JSON file',
              icon: Icons.upload_file,
              variant: CadenceButtonVariant.secondary,
              onPressed: _busy ? null : _pickFile,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _ctrl,
              maxLines: 6,
              style: CadenceTypography.monoSm.copyWith(color: c.onSurface),
              decoration: const InputDecoration(
                labelText: 'Or paste freellmapi-keys.json',
                hintText:
                    '{"version": 1, "source": "freellmapi", "keys": [...]}',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ChoiceChip(
                  label: const Text('Merge with existing'),
                  selected: !_replace,
                  onSelected: (_) => setState(() => _replace = false),
                ),
                ChoiceChip(
                  label: const Text('Replace all'),
                  selected: _replace,
                  onSelected: (_) => setState(() => _replace = true),
                ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: CadenceTypography.bodySm.copyWith(color: c.error),
              ),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                CadenceButton(
                  label: 'Cancel',
                  variant: CadenceButtonVariant.secondary,
                  onPressed: () => Navigator.of(context).pop(),
                ),
                const Spacer(),
                CadenceButton(
                  label: _busy ? 'Importing…' : 'Import keys',
                  icon: Icons.key_outlined,
                  onPressed: _busy ? null : () => _importText(_ctrl.text),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
