import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/cadence_theme.dart';
import 'mcp_tab.dart';
import 'rules_tab.dart';

/// Rules, Skills and MCP — everything that extends the agent's capability
/// surface, in one place.
class ExtensionsScreen extends ConsumerStatefulWidget {
  const ExtensionsScreen({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  ConsumerState<ExtensionsScreen> createState() => _ExtensionsScreenState();
}

class _ExtensionsScreenState extends ConsumerState<ExtensionsScreen>
    with SingleTickerProviderStateMixin {
  static const List<({String label, IconData icon})> _tabs = [
    (label: 'Rules', icon: Icons.rule_folder_outlined),
    (label: 'MCP', icon: Icons.hub_outlined),
  ];

  late final TabController _controller = TabController(
    length: _tabs.length,
    vsync: this,
    initialIndex: widget.initialTab.clamp(0, _tabs.length - 1),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;

    return Column(
      children: [
        Material(
          color: c.surface,
          child: TabBar(
            controller: _controller,
            labelColor: c.primary,
            unselectedLabelColor: c.onSurfaceVariant,
            indicatorColor: c.primary,
            tabs: [
              for (final tab in _tabs)
                Tab(
                  height: CadenceSpacing.touchTarget,
                  icon: Icon(tab.icon, size: 18),
                  text: tab.label,
                ),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _controller,
            children: const [RulesTab(), McpTab()],
          ),
        ),
      ],
    );
  }
}
