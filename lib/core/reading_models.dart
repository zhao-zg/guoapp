class LibraryKind {
  const LibraryKind({
    required this.id,
    required this.name,
    this.style = 'cover',
  });
  factory LibraryKind.fromJson(Map<String, dynamic> json) => LibraryKind(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    style: json['style'] as String? ?? 'cover',
  );
  final String id;
  final String name;
  final String style;
  bool get isCover => style != 'avatar';
}

class ComicPage {
  const ComicPage({this.url = '', this.referer = '', this.text = ''});
  factory ComicPage.fromJson(Map<String, dynamic> json) => ComicPage(
    url: json['url'] as String? ?? '',
    referer: json['referer'] as String? ?? '',
    text: json['text'] as String? ?? '',
  );
  final String url;
  final String referer;
  final String text;
  bool get hasText => text.trim().isNotEmpty;
}

class NovelChapter {
  const NovelChapter({
    this.title = '',
    this.paragraphs = const [],
    this.nextId = '',
    this.prevId = '',
  });
  factory NovelChapter.fromJson(Map<String, dynamic> json) => NovelChapter(
    title: json['title'] as String? ?? '',
    paragraphs: (json['paragraphs'] as List? ?? const [])
        .whereType<String>()
        .toList(),
    nextId: json['nextId'] as String? ?? '',
    prevId: json['prevId'] as String? ?? '',
  );
  final String title;
  final List<String> paragraphs;
  final String nextId;
  final String prevId;
}
