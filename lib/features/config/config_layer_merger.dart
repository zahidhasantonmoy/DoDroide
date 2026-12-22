import 'package:flutter/foundation.dart';
import 'config_models.dart';

@immutable
class MergedConfig {
  const MergedConfig({required this.values, required this.provenance});

  final Map<String, dynamic> values;
  final Map<String, ConfigLayer> provenance;

  ConfigLayer layerOf(String dotPath) =>
      provenance[dotPath] ?? ConfigLayer.systemDefault;

  dynamic getPath(String dotPath) {
    dynamic current = values;
    for (final part in dotPath.split('.')) {
      if (current is Map<String, dynamic> && current.containsKey(part)) {
        current = current[part];
      } else {
        return null;
      }
    }
    return current;
  }
}

/// Deep-merges configuration layers in Master Spec §2.3 order:
/// System Default -> app/config.json -> project.json overrides -> session override.
class ConfigLayerMerger {
  const ConfigLayerMerger._();

  static MergedConfig merge({
    required Map<String, dynamic> systemDefault,
    Map<String, dynamic>? appLayer,
    Map<String, dynamic>? projectLayer,
    Map<String, dynamic>? sessionLayer,
  }) {
    final result = <String, dynamic>{};
    final provenance = <String, ConfigLayer>{};

    _apply(result, provenance, systemDefault, ConfigLayer.systemDefault, '');
    if (appLayer != null) {
      _apply(result, provenance, appLayer, ConfigLayer.app, '');
    }
    if (projectLayer != null) {
      final overrides = projectLayer['overrides'];
      if (overrides is Map<String, dynamic>) {
        _apply(result, provenance, overrides, ConfigLayer.project, '');
      } else {
        _apply(result, provenance, projectLayer, ConfigLayer.project, '');
      }
    }
    if (sessionLayer != null) {
      _apply(result, provenance, sessionLayer, ConfigLayer.session, '');
    }

    return MergedConfig(values: result, provenance: provenance);
  }

  static void _apply(
    Map<String, dynamic> target,
    Map<String, ConfigLayer> provenance,
    Map<String, dynamic> source,
    ConfigLayer layer,
    String prefix,
  ) {
    source.forEach((key, value) {
      final path = prefix.isEmpty ? key : '$prefix.$key';
      if (value is Map<String, dynamic> &&
          target[key] is Map<String, dynamic>) {
        _apply(
          target[key] as Map<String, dynamic>,
          provenance,
          value,
          layer,
          path,
        );
      } else if (value is Map<String, dynamic>) {
        final nested = <String, dynamic>{};
        _apply(nested, provenance, value, layer, path);
        target[key] = nested;
        provenance[path] = layer;
      } else {
        target[key] = value;
        provenance[path] = layer;
      }
    });
  }
}
