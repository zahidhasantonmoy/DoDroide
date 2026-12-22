import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../config/config_models.dart';
import '../config/config_repository.dart';

class PermissionsSettingsScreen extends ConsumerWidget {
  const PermissionsSettingsScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final bundleAsync = ref.watch(configControllerProvider);

    return bundleAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Padding(
        padding: const EdgeInsets.all(16),
        child: CadenceStateCard(
          title: 'Error',
          description: err.toString(),
          badgeTone: CadenceChipTone.error,
        ),
      ),
      data: (bundle) {
        final perms = Map<String, dynamic>.from(
          bundle.lastGoodMaps[ConfigFileKind.permissions] ??
              ConfigDefaults.permissionsConfig(),
        );
        final preset = (perms['preset'] as String?) ?? 'askRisky';
        final tools = Map<String, dynamic>.from(
          (perms['tools'] as Map?) ?? const {},
        );

        Future<void> savePerms(Map<String, dynamic> updated) async {
          await ref
              .read(configControllerProvider.notifier)
              .saveConfigFile(
                ConfigFileKind.permissions,
                const JsonEncoder.withIndent('  ').convert(updated),
              );
        }

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                if (!embedded) ...[
                  IconButton(
                    tooltip: 'Back',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: () {
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go('/settings');
                      }
                    },
                    icon: Icon(Icons.arrow_back, color: c.onSurface),
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    'Agent & permissions',
                    style: CadenceTypography.headlineMd.copyWith(
                      color: c.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Stored in app/permissions.json. Controls tool execution, shell commands, and browser actions.',
              style: CadenceTypography.bodySm.copyWith(
                color: c.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final p in ['askAll', 'askRisky', 'autoSafe'])
                  ChoiceChip(
                    label: Text(p),
                    selected: preset == p,
                    onSelected: (_) {
                      perms['preset'] = p;
                      savePerms(perms);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            for (final entry in tools.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: c.surfaceContainer,
                    borderRadius: BorderRadius.circular(
                      CadenceSpacing.radiusSm,
                    ),
                    border: Border.all(color: c.outlineVariant),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          entry.key,
                          style: CadenceTypography.monoMd.copyWith(
                            color: c.onSurface,
                          ),
                        ),
                      ),
                      DropdownButton<String>(
                        value: ['allow', 'ask', 'deny'].contains(entry.value)
                            ? entry.value as String
                            : 'ask',
                        underline: const SizedBox.shrink(),
                        dropdownColor: c.surfaceContainerHigh,
                        items: const [
                          DropdownMenuItem(
                            value: 'allow',
                            child: Text('allow'),
                          ),
                          DropdownMenuItem(value: 'ask', child: Text('ask')),
                          DropdownMenuItem(value: 'deny', child: Text('deny')),
                        ],
                        onChanged: (val) {
                          if (val == null) return;
                          tools[entry.key] = val;
                          perms['tools'] = tools;
                          savePerms(perms);
                        },
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
