import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart' show availableKugouPcmEffectIds;

enum KugouOfficialEffectOrder { recommended, newest }

/// The 20.8.8 “更多” picker's comparators are distinct from the home order.
/// Keep the official relative order among the presets offered by this build.
List<KugouOfficialEffectInfo> orderKugouOfficialEffects(
  List<KugouOfficialEffectInfo> catalog,
  KugouOfficialEffectOrder order,
) {
  final ids = switch (order) {
    KugouOfficialEffectOrder.recommended => const [
      'A1',
      'A2',
      'A12',
      'A11',
      'A9',
      'A3',
      'A6',
      'A4',
      'A7',
    ],
    KugouOfficialEffectOrder.newest => const [
      'A12',
      'A11',
      'A9',
      'A7',
      'A6',
      'A4',
      'A3',
      'A2',
      'A1',
    ],
  };
  final indexed = {for (final item in catalog) item.id: item};
  return [
    for (final id in ids) ?indexed[id],
    ...catalog.where((item) => !ids.contains(item.id)),
  ];
}

class KugouOfficialEffectInfo {
  const KugouOfficialEffectInfo({
    required this.id,
    required this.name,
    required this.description,
    required this.icon,
    this.trialType,
  });

  final String id, name, description, icon;
  final int? trialType;

  factory KugouOfficialEffectInfo.fromJson(Map<String, dynamic> row) =>
      KugouOfficialEffectInfo(
        id: row['id'] as String,
        name: row['name'] as String,
        description: row['description'] as String,
        icon: row['icon'] as String,
        trialType: 1,
      );
}

/// Fixed native official-list order comes from EQFunctionUtil and n.b.b in
/// 20.8.8. Public descriptions and index icons come from sound_index/index.
/// These catalog records carry no playback capability or account entitlement.
final kugouOfficialEffectCatalogProvider =
    FutureProvider<List<KugouOfficialEffectInfo>>((ref) async {
      final raw = await rootBundle.loadString(
        'assets/data/kugou-official-effects.json',
      );
      return (jsonDecode(raw) as List)
          .map(
            (row) => KugouOfficialEffectInfo.fromJson(
              Map<String, dynamic>.from(row as Map),
            ),
          )
          .where((item) => availableKugouPcmEffectIds.contains(item.id))
          .toList(growable: false);
    });
