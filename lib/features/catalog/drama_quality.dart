import '../../core/models.dart';

/// 画质标签的识别顺序：越靠前越优先，命中即返回。
const _candidates = <(String, String)>[
  ('4k', '4K'),
  ('2160', '4K'),
  ('uhd', '4K'),
  ('蓝光', '蓝光'),
  ('bluray', '蓝光'),
  ('blu-ray', '蓝光'),
  ('1080', '1080P'),
  ('fhd', '1080P'),
  ('720', '720P'),
  ('540', '540P'),
  ('480', '480P'),
  ('超清', '超清'),
  ('高清', '高清'),
  ('hd', '高清'),
];

/// 卡片上要显示的字幕画质，取不到时返回空串。
///
/// 模块显式给出的 `quality` 最可信；否则从剧名、备注和标签里找。备注算出来
/// 的画质如果和 badge 是同一个词，就交给封面上的 badge 显示，避免重复。
String qualityLabelOf(Drama drama) {
  final explicit = _explicitLabel(drama.quality);
  if (explicit.isNotEmpty) return explicit;
  final detected = _detect([drama.title, drama.remark, ...drama.tags]);
  if (detected.isEmpty) return '';
  return _detect([drama.badge]) == detected ? '' : detected;
}

String _explicitLabel(String quality) {
  final text = quality.trim();
  if (text.isEmpty) return '';
  final known = _detect([text]);
  return known.isNotEmpty ? known : text;
}

String _detect(Iterable<String> fields) {
  final text = _fold(fields.join(' '));
  if (text.trim().isEmpty) return '';
  for (final (token, label) in _candidates) {
    if (_hits(text, token)) return label;
  }
  return '';
}

bool _hits(String text, String token) {
  final digit = _isDigit(token.codeUnitAt(0));
  final pattern = digit
      ? '(?<![a-z0-9])${RegExp.escape(token)}'
      : '(?<![a-z0-9])${RegExp.escape(token)}(?![a-z0-9])';
  return RegExp(pattern).hasMatch(text);
}

/// 全角 ASCII 折回半角后转小写，`４Ｋ` 和 `4K` 视为同一件事。
String _fold(String text) {
  final buffer = StringBuffer();
  for (final rune in text.runes) {
    final code = rune >= 0xFF01 && rune <= 0xFF5E ? rune - 0xFEE0 : rune;
    buffer.writeCharCode(code);
  }
  return buffer.toString().toLowerCase();
}

bool _isDigit(int code) => code >= 0x30 && code <= 0x39;
