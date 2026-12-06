import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/platform_session.dart';
import 'kugou_effect_api.dart';
import 'kugou_effect_trial_models.dart' show kugouEffectInt;
import 'platform_artwork.dart';

enum KugouEffectCatalogKind { official, dts, community, earphone }

class KugouEffectCatalogItem {
  const KugouEffectCatalogItem({
    required this.id,
    required this.name,
    required this.icon,
    required this.description,
    required this.kind,
    this.type,
  });

  final String id, name, icon, description;
  final KugouEffectCatalogKind kind;
  final int? type;
}

class KugouEffectCardReference {
  const KugouEffectCardReference({
    required this.id,
    required this.sort,
    required this.cardType,
    required this.jumpType,
  });

  final int id, sort, cardType, jumpType;
}

class KugouEffectIndex {
  const KugouEffectIndex({
    required this.selected,
    required this.vip,
    required this.official,
    required this.dts,
    required this.cards,
  });

  final List<KugouEffectCatalogItem> selected, vip, official, dts;
  final List<KugouEffectCardReference> cards;
}

class KugouEffectSearchPage {
  const KugouEffectSearchPage({required this.items, required this.hasMore});

  final List<KugouEffectCatalogItem> items;
  final bool hasMore;
}

class KugouEffectTopConfig {
  const KugouEffectTopConfig(this.ids, this.types, this.image, this.video);

  final List<String> ids;
  final List<int> types;
  final String image, video;
}

class KugouEffectCard {
  const KugouEffectCard(this.id, this.title, this.subtitle, this.items);

  final int id;
  final String title, subtitle;
  final List<KugouEffectCatalogItem> items;
}

class KugouEffectDeviceMatch {
  const KugouEffectDeviceMatch({
    required this.brandId,
    required this.modelId,
    required this.modelName,
    required this.effect,
  });

  final int brandId, modelId;
  final String modelName;
  final KugouEffectCatalogItem effect;
}

class KugouEffectAmbientCategory {
  const KugouEffectAmbientCategory(this.id, this.name, this.icon);

  final int id;
  final String name, icon;
}

class KugouEffectAmbientSound {
  const KugouEffectAmbientSound({
    required this.id,
    required this.name,
    required this.description,
    required this.icon,
    required this.classifyId,
    required this.classifyName,
    required this.author,
  });

  final int id, classifyId;
  final String name, description, icon, classifyName, author;
}

class KugouEffectAmbientPage {
  const KugouEffectAmbientPage(this.items, this.hasMore);

  final List<KugouEffectAmbientSound> items;
  final bool hasMore;
}

final kugouEffectCatalogRepositoryProvider =
    Provider<KugouEffectCatalogRepository>(
      (ref) => KugouEffectCatalogRepository(ref.watch(kugouEffectApiProvider)),
    );

/// Real public catalogue data. A returned VIP carousel, icon, or effect type
/// describes the catalogue only. Applying a sound is the runtime's decision.
class KugouEffectCatalogRepository {
  const KugouEffectCatalogRepository(this._api);

  final KugouEffectApi _api;
  static const _pageSize = 20;

  Future<KugouEffectIndex> index({PlatformSession? owner}) async {
    final data = _map(
      await _api.request(
        KugouEffectRoute.soundIndex,
        owner: owner,
        // Native index takes an account UID and a separate membership hint.
        // The public catalogue uses the neutral variant without asserting VIP.
        params: {'userid': owner?.userId ?? '0', 'vip_type': '0'},
      ),
    );
    final official = _parseList(
      data['sound'],
      (row) => _item(row, KugouEffectCatalogKind.official, type: 1),
    );
    final dts = _parseList(
      data['dts_sound'],
      (row) => _item(row, KugouEffectCatalogKind.dts, type: 8),
    );
    final details = {
      for (final row in [...official, ...dts]) row.id: row,
    };
    List<KugouEffectCatalogItem> picks(Object? input) {
      final result = _parseList(input, (row) {
        final id = _text(row['sound_id']);
        final item = details[id];
        final type = kugouEffectInt(row['eq_type']);
        if (item == null || item.type != type) return null;
        return (
          sort: kugouEffectInt(row['sort']) ?? 1000,
          item: KugouEffectCatalogItem(
            id: id,
            name: item.name,
            icon: _first([PlatformArtwork.normalize(row['icon']), item.icon]),
            description: _first([row['long_description'], item.description]),
            kind: item.kind,
            type: type,
          ),
        );
      }).toList()..sort((a, b) => a.sort.compareTo(b.sort));
      return List.unmodifiable(result.map((row) => row.item));
    }

    final cards = _parseList(data['card_collection'], (row) {
      final id = kugouEffectInt(row['id']);
      final sort = kugouEffectInt(row['sort']);
      final cardType = kugouEffectInt(row['card_type']);
      final jumpType = kugouEffectInt(row['jump_type']);
      if (id == null ||
          id <= 0 ||
          sort == null ||
          cardType == null ||
          jumpType == null) {
        return null;
      }
      return KugouEffectCardReference(
        id: id,
        sort: sort,
        cardType: cardType,
        jumpType: jumpType,
      );
    }).toList()..sort((a, b) => a.sort.compareTo(b.sort));
    return KugouEffectIndex(
      selected: picks(data['king_kong_selected']),
      vip: picks(data['king_kong_vip']),
      official: official,
      dts: dts,
      cards: List.unmodifiable(cards),
    );
  }

  Future<List<KugouEffectTopConfig>> topConfig() async {
    final data = _map(await _api.request(KugouEffectRoute.topConfig));
    return _parseList(data['list'], (row) {
      final ids = row['eq_id'];
      final types = row['eq_type'];
      if (ids is! List || types is! List) return null;
      return KugouEffectTopConfig(
        List.unmodifiable(ids.map(_text).where((id) => id.isNotEmpty)),
        List.unmodifiable(types.map(kugouEffectInt).whereType<int>()),
        PlatformArtwork.normalize(row['img']),
        PlatformArtwork.normalize(row['video']),
      );
    });
  }

  Future<List<KugouEffectCard>> cards(
    Iterable<int> ids, {
    KugouEffectIndex? index,
  }) async {
    final all = ids.where((id) => id > 0).toSet();
    if (all.isEmpty) return const [];
    if (all.length > 30) throw ArgumentError('Too many Kugou effect cards');
    final data = await _api.request(
      KugouEffectRoute.cards,
      params: {'ids': all.join(',')},
    );
    if (data is! List) {
      throw const FormatException('Invalid Kugou effect cards');
    }
    final indexItems = [
      if (index != null) ...index.official,
      if (index != null) ...index.dts,
    ];
    return _parseList(data, (row) {
      final id = kugouEffectInt(row['id']);
      if (id == null || !all.contains(id)) return null;
      final items = _parseList(row['sound_list'], (sound) {
        final type = kugouEffectInt(sound['eq_type']);
        final effectId = _text(sound['eq_id']);
        final matching = indexItems
            .where((item) => item.id == effectId && item.type == type)
            .firstOrNull;
        final kind = switch (type) {
          1 => KugouEffectCatalogKind.official,
          8 => KugouEffectCatalogKind.dts,
          6 || 7 => KugouEffectCatalogKind.earphone,
          5 => KugouEffectCatalogKind.community,
          _ => null,
        };
        if (kind == null) return null;
        final details = switch (kind) {
          KugouEffectCatalogKind.official => sound['official_data'],
          KugouEffectCatalogKind.community => sound['market_data'],
          KugouEffectCatalogKind.earphone => sound['earphone_data'],
          KugouEffectCatalogKind.dts => sound['dts_data'],
        };
        if (details is! Map) return matching;
        return _item(
          {
            if (matching != null) ...{
              'name': matching.name,
              'description': matching.description,
              'icon': matching.icon,
            },
            ...details,
            'sound_id': effectId,
          },
          kind,
          type: type,
        );
      });
      return KugouEffectCard(
        id,
        _text(row['title']),
        _text(row['subtitle']),
        items,
      );
    });
  }

  Future<KugouEffectDeviceMatch?> matchDevice(String bluetoothName) async {
    final name = bluetoothName.trim();
    if (name.isEmpty || name.length > 160) {
      throw ArgumentError('Invalid Kugou bluetooth device name');
    }
    final data = _map(
      await _api.request(
        KugouEffectRoute.deviceMatch,
        params: {'bluetooth_name': name},
      ),
    );
    if (kugouEffectInt(data['match']) == 0) return null;
    final row = data['sound'];
    if (kugouEffectInt(data['match']) != 1 || row is! Map) {
      throw const FormatException('Invalid Kugou device match');
    }
    final brandId = kugouEffectInt(row['brand_id']);
    final modelId = kugouEffectInt(row['model_id']);
    final modelName = _text(row['model_name']);
    final effect = _item(
      {
        'sound_id': row['eq_id'],
        'name': row['name'],
        'model': modelName,
        'icon': row['earphone_img'],
        'description': row['brand_name'],
      },
      KugouEffectCatalogKind.earphone,
      type: kugouEffectInt(row['eq_type']),
    );
    if (brandId == null ||
        modelId == null ||
        modelName.isEmpty ||
        effect == null) {
      throw const FormatException('Invalid Kugou matched earphone');
    }
    return KugouEffectDeviceMatch(
      brandId: brandId,
      modelId: modelId,
      modelName: modelName,
      effect: effect,
    );
  }

  Future<List<KugouEffectCatalogItem>> dtsList() async {
    final data = _map(await _api.request(KugouEffectRoute.dtsList));
    return _parseList(
      data['list'],
      (row) => _item(row, KugouEffectCatalogKind.dts, type: 8),
    );
  }

  Future<KugouEffectCatalogItem> dtsDetail(String id) async {
    if (!RegExp(r'^C\d+$').hasMatch(id)) {
      throw ArgumentError('Invalid Kugou DTS identity');
    }
    final data = _map(
      await _api.request(KugouEffectRoute.dtsDetail, params: {'sound_id': id}),
    );
    final effect = _item(data, KugouEffectCatalogKind.dts, type: 8);
    if (effect == null || effect.id != id) {
      throw const FormatException('Kugou DTS detail returned another sound');
    }
    return effect;
  }

  Future<List<KugouEffectAmbientCategory>> ambientCategories() async {
    final data = _map(await _api.request(KugouEffectRoute.ambientCategories));
    return _parseList(data['list'], (row) {
      final id = kugouEffectInt(row['id']);
      final name = _text(row['name']);
      if (id == null || id <= 0 || name.isEmpty) return null;
      final icons = row['icon'];
      final icon = icons is List
          ? icons
                    .whereType<Map>()
                    .map((icon) => PlatformArtwork.normalize(icon['url']))
                    .where((url) => url.isNotEmpty)
                    .firstOrNull ??
                ''
          : '';
      return KugouEffectAmbientCategory(id, name, icon);
    });
  }

  Future<KugouEffectAmbientPage> ambientSounds(
    int classifyId, {
    int page = 1,
  }) async {
    if (classifyId <= 0 || page < 1 || page > 100) {
      throw ArgumentError('Invalid Kugou ambient page');
    }
    final data = _map(
      await _api.request(
        KugouEffectRoute.ambientSounds,
        params: {
          'classify': '$classifyId',
          'page': '$page',
          'pagesize': '$_pageSize',
        },
      ),
    );
    final total = kugouEffectInt(data['total']);
    final raw = data['list'];
    if (total == null || total < 0 || raw is! List) {
      throw const FormatException('Invalid Kugou ambient page');
    }
    final items = _parseList(raw, (row) {
      final id = kugouEffectInt(row['id']);
      final actualClassify = kugouEffectInt(row['classify_id']);
      final name = _text(row['name']);
      if (id == null ||
          id <= 0 ||
          actualClassify != classifyId ||
          name.isEmpty) {
        return null;
      }
      return KugouEffectAmbientSound(
        id: id,
        name: name,
        description: _text(row['description']),
        icon: PlatformArtwork.normalize(row['icon_url']),
        classifyId: classifyId,
        classifyName: _text(row['classify_name']),
        author: _text(row['user_name']),
      );
    });
    return KugouEffectAmbientPage(items, page * _pageSize < total);
  }

  Future<KugouEffectSearchPage> search(String keyword, {int page = 1}) async {
    final term = keyword.trim();
    if (term.isEmpty || term.length > 160 || page < 1 || page > 100) {
      throw ArgumentError('Invalid Kugou effect search');
    }
    final data = _map(
      await _api.request(
        KugouEffectRoute.search,
        params: {
          'keyword': term,
          'sound_ver': '2',
          'earphone_vip': '1',
          'super_vip': '1',
          'page': '$page',
          'pagesize': '$_pageSize',
          'api_ver': '1',
        },
      ),
    );
    final total = kugouEffectInt(data['total']);
    if (total == null ||
        total < 0 ||
        (data['custom_sound'] != null && data['custom_sound'] is! List) ||
        (data['earphone'] != null && data['earphone'] is! List)) {
      throw const FormatException('Invalid Kugou effect search page');
    }
    return KugouEffectSearchPage(
      items: List.unmodifiable([
        ..._parseList(
          data['custom_sound'],
          (row) => _item(row, KugouEffectCatalogKind.community),
        ),
        ..._parseList(
          data['earphone'],
          (row) => _item(row, KugouEffectCatalogKind.earphone),
        ),
      ]),
      hasMore: page * _pageSize < total,
    );
  }

  Future<List<String>> hotwords() async {
    final data = _map(await _api.request(KugouEffectRoute.hotwords));
    final words = data['hotwords'];
    if (words is! List) {
      throw const FormatException('Invalid Kugou effect hotwords');
    }
    return List.unmodifiable(words.map(_text).where((word) => word.isNotEmpty));
  }

  static Map _map(Object value) {
    if (value is Map) return value;
    throw const FormatException('Invalid Kugou effect catalogue');
  }

  static List<T> _parseList<T>(Object? input, T? Function(Map) parse) =>
      input is List
      ? List.unmodifiable(input.whereType<Map>().map(parse).whereType<T>())
      : const [];

  static KugouEffectCatalogItem? _item(
    Map row,
    KugouEffectCatalogKind kind, {
    int? type,
  }) {
    final id = _first([
      row['sound_id'],
      if (kind == KugouEffectCatalogKind.official) row['comment_id'],
      row['model_id'],
      row['id'],
    ]);
    final name = _first([row['name'], row['model']]);
    if (id.isEmpty || name.isEmpty) return null;
    return KugouEffectCatalogItem(
      id: id,
      name: name,
      icon: _first([
        PlatformArtwork.normalize(row['index_icon']),
        PlatformArtwork.normalize(row['icon_url']),
        PlatformArtwork.normalize(row['icon']),
      ]),
      description: _first([
        row['long_description'],
        row['description'],
        row['intro'],
        row['subtitle'],
      ]),
      kind: kind,
      type: type,
    );
  }

  static String _first(Iterable<Object?> values) =>
      values.map(_text).where((value) => value.isNotEmpty).firstOrNull ?? '';

  static String _text(Object? value) =>
      value is String || value is int ? '$value'.trim() : '';
}
