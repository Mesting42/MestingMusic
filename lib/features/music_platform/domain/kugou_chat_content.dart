/// A parsed run keeps the original wire spelling for selection/accessibility.
/// Only names from the shipped Kugou chat table become local emoji assets;
/// arbitrary bracketed prose and Unicode emoji remain unchanged.
class KugouChatTextRun {
  const KugouChatTextRun(this.text, {this.emojiName, this.asset});

  final String text;
  final String? emojiName, asset;
}

/// Ordinary chat uses 202 for photos and 205 for image/GIF expressions.
/// Both an explicit media type and a usable URL are required: a URL in an
/// ordinary text message must not silently become a remote image request.
class KugouChatImage {
  const KugouChatImage._(
    this.uri,
    this.type,
    this.aspectRatio,
    this.width,
    this.height,
  );

  final Uri uri;
  final int type;
  final double aspectRatio;
  final int width, height;
  bool get isExpression => type == 205;
  String get label => isExpression ? '表情' : '图片';

  static bool isImageType(int? type) => type == 202 || type == 205;

  static KugouChatImage? fromPayload(int? type, Map<String, dynamic> payload) {
    if (!isImageType(type)) return null;
    // Official 205 carries url and thumbUrl. Prefer the actual expression so
    // animated formats are decoded rather than only displaying a static thumb.
    Uri? uri;
    for (final value in [
      payload['url'],
      if (type == 205) payload['thumbUrl'],
    ]) {
      if (value is! String || value.length > 2048) continue;
      final candidate = Uri.tryParse(value.trim());
      if (candidate != null &&
          const {'http', 'https'}.contains(candidate.scheme) &&
          candidate.host.endsWith('.kugou.com') &&
          candidate.userInfo.isEmpty &&
          !candidate.hasPort &&
          !candidate.hasFragment) {
        // Ordinary imagemsg.bssdl.kugou.com receipts can be HTTP-only. On the
        // connected device the same object decodes via HTTP while forced HTTPS
        // fails its TLS handshake. Preserve the server-selected scheme, just as
        // its signed path/query are preserved. Android already permits media
        // traffic to these first-party domains in network_security_config.xml.
        uri = candidate;
        break;
      }
    }
    if (uri == null) return null;
    final width = double.tryParse('${payload['width']}');
    final height = double.tryParse('${payload['height']}');
    final ratio =
        width != null &&
            height != null &&
            width.isFinite &&
            height.isFinite &&
            width > 0 &&
            height > 0
        ? (width / height).clamp(.25, 4).toDouble()
        : 1.0;
    // The renderer requests only the typed first-party media URL, without
    // attaching account credentials or replacing its CDN/scheme.
    return KugouChatImage._(
      uri,
      type!,
      ratio,
      width != null && width.isFinite && width > 0 ? width.round() : 0,
      height != null && height.isFinite && height > 0 ? height.round() : 0,
    );
  }
}

abstract final class KugouChatContent {
  static const assetDirectory = 'assets/images/kugou-chat-emoji';

  /// Official 20.8.8 `msgcenter.utils.d` uses these 97 names in this order.
  /// Asset provenance pins the source APK, resource IDs and member digests.
  static const emojiNames = [
    '微笑',
    '撇嘴',
    '色',
    '发呆',
    '得意',
    '流泪',
    '害羞',
    '闭嘴',
    '睡',
    '大哭',
    '尴尬',
    '发怒',
    '调皮',
    '呲牙',
    '惊讶',
    '难过',
    '酷',
    '冷汗',
    '抓狂',
    '撅嘴',
    '偷笑',
    '可爱',
    '白眼',
    '傲慢',
    '饥饿',
    '困',
    '惊恐',
    '流汗',
    '憨笑',
    '大兵',
    '奋斗',
    '咒骂',
    '疑问',
    '嘘',
    '晕',
    '折磨',
    '衰',
    '骷髅',
    '敲打',
    '再见',
    '擦汗',
    '抠鼻',
    '鼓掌',
    '糗大了',
    '坏笑',
    '左哼哼',
    '右哼哼',
    '哈欠',
    '鄙视',
    '委屈',
    '快哭了',
    '阴险',
    '亲亲',
    '吓',
    '可怜',
    '菜刀',
    '西瓜',
    '啤酒',
    '篮球',
    '乒乓',
    '咖啡',
    '饭',
    '猪头',
    '玫瑰',
    '凋谢',
    '示爱',
    '爱心',
    '心碎',
    '蛋糕',
    '闪电',
    '炸弹',
    '刀',
    '足球',
    '瓢虫',
    '手机',
    '月亮',
    '太阳',
    '礼物',
    '抱抱',
    '强',
    '喝彩',
    '握手',
    '胜利',
    '抱拳',
    '勾引',
    '拳头',
    '差劲',
    '爱你',
    'NO',
    'OK',
    '擦鼻血',
    '哼哼哼',
    '吐舌头',
    '哇啊啊',
    '猥琐笑',
    '呦呦呦',
    '眨眼',
  ];

  static final _emojiAssets = {
    for (var index = 0; index < emojiNames.length; index++)
      emojiNames[index]:
          '$assetDirectory/face-${index.toString().padLeft(3, '0')}.webp',
  };
  static final _token = RegExp(r'\[/([^\[\]\r\n]{1,24})\]');

  /// Composer and message rendering share the same shipped spelling/table.
  static String? emojiAsset(String name) => _emojiAssets[name];

  static List<KugouChatTextRun> parseText(String text) {
    final runs = <KugouChatTextRun>[];
    var start = 0;
    for (final match in _token.allMatches(text)) {
      final name = match.group(1)!;
      final asset = _emojiAssets[name];
      if (asset == null) continue;
      if (match.start > start) {
        runs.add(KugouChatTextRun(text.substring(start, match.start)));
      }
      runs.add(
        KugouChatTextRun(match.group(0)!, emojiName: name, asset: asset),
      );
      start = match.end;
    }
    if (start < text.length || runs.isEmpty) {
      runs.add(KugouChatTextRun(text.substring(start)));
    }
    return List.unmodifiable(runs);
  }

  /// Inbox rows need a short readable label rather than inline image widgets.
  static String preview(String text) => parseText(
    text,
  ).map((run) => run.asset == null ? run.text : '[表情]').join();
}
