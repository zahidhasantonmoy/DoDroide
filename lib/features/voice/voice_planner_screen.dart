import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/voice/voice_planner_service.dart';
import '../../platform/voice_channel.dart';
import '../goal/goal_controller.dart';

/// Stitch Screen: **DoDroide — Plan by Voice** (`Voice Planner`, §C).
class VoicePlannerScreen extends ConsumerStatefulWidget {
  const VoicePlannerScreen({super.key, this.onStartGoal});

  final ValueChanged<String>? onStartGoal;

  @override
  ConsumerState<VoicePlannerScreen> createState() => _VoicePlannerScreenState();
}

class _VoicePlannerScreenState extends ConsumerState<VoicePlannerScreen> {
  final VoiceChannel _voiceChannel = const VoiceChannel();
  bool _recording = false;
  bool _ttsEnabled = true;
  bool _showOfflineOffer = false;
  final List<VoiceTurn> _turns = [];
  DraftGoalState _draft = const DraftGoalState(
    goalText: 'Add a dark mode theme with a settings toggle, tests passing',
    constraints: ['Settings toggle', 'All screens'],
    definitionOfDone: 'All tests pass cleanly',
  );

  Future<void> _toggleMic() async {
    setState(() {
      _recording = !_recording;
      if (_recording) _showOfflineOffer = false;
    });
    if (!_recording) {
      final spoken = await _voiceChannel.listenOffline();
      if (!mounted) return;
      if (spoken.isNotEmpty) {
        setState(() {
          _turns.add(VoiceTurn(isUser: true, text: spoken, ts: DateTime.now()));
          _draft = _draft.copyWith(goalText: spoken, isPlanReady: true);
        });
        if (_ttsEnabled) {
          await _voiceChannel.speak('Plan ready. Tap Start goal with this plan.');
        }
      } else {
        setState(() => _showOfflineOffer = true);
      }
    }
  }

  Future<void> _startGoalFromDraft() async {
    final prompt = _draft.buildEnrichedGoalPrompt();
    if (prompt.isEmpty) return;
    if (widget.onStartGoal != null) {
      widget.onStartGoal!(prompt);
      return;
    }
    await ref.read(goalControllerProvider.notifier).startGoal(prompt);
    if (mounted) context.go('/chat');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Column(
      children: [
        // Top bar matching Stitch
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            border: Border(bottom: BorderSide(color: c.outlineVariant)),
          ),
          child: Row(
            children: [
              IconButton(
                onPressed: () {
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go('/chat');
                  }
                },
                icon: Icon(Icons.arrow_back, color: c.onSurface),
              ),
              Expanded(
                child: Text(
                  'Plan by voice',
                  style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const CadenceStatusChip(
                label: 'BN + EN',
                tone: CadenceChipTone.ask,
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Toggle voice response',
                onPressed: () => setState(() => _ttsEnabled = !_ttsEnabled),
                icon: Icon(
                  _ttsEnabled ? Icons.volume_up : Icons.volume_off,
                  color: _ttsEnabled ? c.onPrimaryContainer : c.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        if (_recording)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Align(
              alignment: Alignment.centerRight,
              child: CadenceStatusChip(
                label: 'Recording — audio goes to Gemini (free key)',
                showDot: true,
                tone: CadenceChipTone.error,
              ),
            ),
          ),
        if (_showOfflineOffer)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: CadenceStateCard(
              title: 'Free quota reached — try again later or use offline recognizer',
              description: 'Tap the mic again to use Android SpeechRecognizer offline.',
              badgeTone: CadenceChipTone.warning,
            ),
          ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              for (final turn in _turns)
                Align(
                  alignment: turn.isUser
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: turn.isUser
                          ? c.primaryContainer
                          : c.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                      border: Border.all(
                        color: turn.isUser ? c.primary : c.outlineVariant,
                      ),
                    ),
                    child: Text(
                      turn.text,
                      style: CadenceTypography.bodyMd.copyWith(
                        color: turn.isUser ? c.onPrimaryContainer : c.onSurface,
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              // Draft goal card matching Stitch
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: c.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                  border: Border.all(color: c.modeGoal),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Row(
                      children: [
                        CadenceStatusChip(
                          label: 'Draft goal',
                          icon: Icons.auto_mode,
                          tone: CadenceChipTone.goal,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _draft.goalText,
                      style: CadenceTypography.bodyMd.copyWith(
                        color: c.onSurface,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final item in _draft.constraints)
                          CadenceStatusChip(
                            label: item,
                            tone: CadenceChipTone.neutral,
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    CadenceButton(
                      label: 'Start goal with this plan',
                      icon: Icons.play_arrow,
                      onPressed: _startGoalFromDraft,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        // Bottom Voice Dock matching Stitch
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            border: Border(top: BorderSide(color: c.outlineVariant)),
          ),
          child: Column(
            children: [
              GestureDetector(
                onTap: _toggleMic,
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: _recording ? c.error : c.modeGoal,
                    shape: BoxShape.circle,
                    border: Border.all(color: c.onModeGoalContainer, width: 2),
                  ),
                  child: Icon(
                    _recording ? Icons.stop : Icons.mic,
                    size: 28,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'tap to talk · auto-stops on silence',
                style: CadenceTypography.labelSm.copyWith(color: c.onSurface),
              ),
              const SizedBox(height: 2),
              Text(
                'offline fallback: system recognizer',
                style: CadenceTypography.monoSm.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
