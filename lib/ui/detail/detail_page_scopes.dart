part of 'detail_page.dart';

class _DetailSplitScope extends InheritedWidget {
  const _DetailSplitScope({required this.split, required super.child});
  final bool split;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_DetailSplitScope>()!.split;

  @override
  bool updateShouldNotify(_DetailSplitScope oldWidget) =>
      split != oldWidget.split;
}

class _EpisodeColumnsScope extends InheritedWidget {
  const _EpisodeColumnsScope({required this.columns, required super.child});
  final int columns;

  static int of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_EpisodeColumnsScope>()!
      .columns;

  @override
  bool updateShouldNotify(_EpisodeColumnsScope oldWidget) =>
      columns != oldWidget.columns;
}
