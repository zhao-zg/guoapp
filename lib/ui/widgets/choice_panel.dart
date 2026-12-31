import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../app_scope.dart';
import '../shell/app_shell.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import 'category_filter.dart';
import 'focus_ring.dart';
import 'translated_text.dart';

class ChoiceOption<T> {
  const ChoiceOption(
    this.value,
    this.label, {
    this.translate,
    this.group,
    this.adult,
    this.unavailable = false,
  });
  final T value;
  final String label;
  final String? translate;
  final String? group;
  final bool? adult;

  /// 已知不可用的模块：单元格里在名称下方标出「不可用」。
  final bool unavailable;
}

class ChoiceGrid {
  const ChoiceGrid({
    required this.phone,
    required this.wide,
    required this.television,
    required this.wideWidth,
    required this.televisionWidth,
  });
  final int phone;
  final int wide;
  final int television;
  final double wideWidth;
  final double televisionWidth;

  static const sources = ChoiceGrid(
    phone: 3,
    wide: 3,
    television: 2,
    wideWidth: 420,
    televisionWidth: 400,
  );
  static const categories = ChoiceGrid(
    phone: 4,
    wide: 5,
    television: 4,
    wideWidth: 520,
    televisionWidth: 440,
  );
}

typedef ChoiceAction = ({String label, IconData icon, VoidCallback onPressed});

/// 选择面板；传 [optionsBuilder] 与 [rebuild] 时，[rebuild] 每次通知都会按最新数据
/// 重新生成选项（例如后台检测出新的不可用站源后即时刷新标记）。
Future<T?> showChoicePanel<T>({
  required BuildContext context,
  required String title,
  List<ChoiceOption<T>> options = const [],
  List<ChoiceOption<T>> Function()? optionsBuilder,
  Listenable? rebuild,
  required T? selected,
  required ChoiceGrid grid,
  ChoiceAction? action,
}) {
  final form = AppScope.formFactorOf(context);
  final columns = switch (form) {
    FormFactor.phone => grid.phone,
    FormFactor.pad || FormFactor.window => grid.wide,
    FormFactor.television => grid.television,
  };
  List<ChoiceOption<T>> currentOptions() => optionsBuilder?.call() ?? options;
  Widget panel(BuildContext context) {
    Widget build(List<ChoiceOption<T>> list) {
      final twoLine = list.any(
        (option) => option.translate != null || option.unavailable,
      );
      return _ChoicePanel<T>(
        form: form,
        title: title,
        options: list,
        selected: selected,
        twoLine: twoLine,
        columns: twoLine ? math.max(2, columns - 1) : columns,
        action: action,
      );
    }

    final listenable = rebuild;
    if (optionsBuilder == null || listenable == null) {
      return build(currentOptions());
    }
    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) => build(currentOptions()),
    );
  }

  switch (form) {
    case FormFactor.phone:
      final navigator = Navigator.of(context, rootNavigator: true);
      final labels = MaterialLocalizations.of(context);
      final route = ModalBottomSheetRoute<T>(
        capturedThemes: InheritedTheme.capture(
          from: context,
          to: navigator.context,
        ),
        barrierLabel: labels.scrimLabel,
        barrierOnTapHint: labels.scrimOnTapHint(labels.bottomSheetLabel),
        modalBarrierColor: Theme.of(context).bottomSheetTheme.modalBarrierColor,
        sheetAnimationStyle: AnimationStyle(
          duration: Motion.of(context, Motion.medium),
          reverseDuration: Motion.of(context, Motion.short),
          curve: Motion.enter,
          reverseCurve: Motion.exit,
        ),
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        constraints: const BoxConstraints(maxHeight: 640),
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
        builder: panel,
      );
      final bars = context.getInheritedWidgetOfExactType<ShellBars>();
      final result = navigator.push(route);
      bars?.onChoiceSheet(route);
      return result;
    case FormFactor.pad || FormFactor.window:
      return showAnchoredPanel<T>(
        context: context,
        width: grid.wideWidth,
        builder: panel,
      );
    case FormFactor.television:
      return showGeneralDialog<T>(
        context: context,
        barrierDismissible: true,
        barrierLabel: MaterialLocalizations.of(
          context,
        ).modalBarrierDismissLabel,
        barrierColor: Colors.black54,
        transitionDuration: Motion.of(context, Motion.medium),
        pageBuilder: (context, _, _) => Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            elevation: 8,
            child: SizedBox(
              width: grid.televisionWidth,
              height: double.infinity,
              child: panel(context),
            ),
          ),
        ),
        transitionBuilder: (context, animation, secondaryAnimation, child) {
          final curved = animation.drive(CurveTween(curve: Motion.enter));
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.08, 0),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
      );
  }
}

Future<T?> showAnchoredPanel<T>({
  required BuildContext context,
  required double width,
  required WidgetBuilder builder,
  ThemeData? theme,
  bool menu = false,
}) {
  final navigator = Navigator.of(context);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final anchor = context.findRenderObject()! as RenderBox;
  return navigator.push(
    _AnchoredRoute<T>(
      anchor:
          anchor.localToGlobal(Offset.zero, ancestor: overlay) & anchor.size,
      width: width,
      builder: builder,
      theme: theme,
      menu: menu,
      transitionDuration: Motion.of(
        context,
        menu ? Motion.short : Motion.medium,
      ),
      reverseTransitionDuration: Motion.of(context, Motion.short),
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    ),
  );
}

class _ChoicePanel<T> extends StatefulWidget {
  const _ChoicePanel({
    required this.form,
    required this.title,
    required this.options,
    required this.selected,
    required this.twoLine,
    required this.columns,
    required this.action,
  });
  final FormFactor form;
  final String title;
  final List<ChoiceOption<T>> options;
  final T? selected;
  final bool twoLine;
  final int columns;
  final ChoiceAction? action;

  @override
  State<_ChoicePanel<T>> createState() => _ChoicePanelState<T>();
}

class _ChoicePanelState<T> extends State<_ChoicePanel<T>> {
  String? _group;

  @override
  Widget build(BuildContext context) {
    final form = widget.form;
    final television = form == FormFactor.television;
    final spacing = television ? 12.0 : 8.0;
    final options = widget.options;
    final groups = <String>[];
    for (final option in options) {
      final group = option.group;
      if (group != null && !groups.contains(group)) groups.add(group);
    }
    final grouped = groups.length > 1;
    final active = grouped && groups.contains(_group) ? _group : null;
    final visible = active == null
        ? options
        : [
            for (final option in options)
              if (option.group == active) option,
          ];
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final header = Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.title,
                style: (television ? text.headlineSmall : text.titleLarge)
                    ?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontSize: television || form == FormFactor.phone
                          ? null
                          : 17,
                    ),
              ),
              Text(
                tr('{0} 个', [visible.length]),
                style: (television ? text.bodyMedium : text.bodySmall)
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
        if (form == FormFactor.phone)
          IconButton(
            tooltip: tr('关闭'),
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close_rounded),
          ),
      ],
    );
    return Padding(
      padding: switch (form) {
        FormFactor.phone => const EdgeInsets.fromLTRB(16, 0, 4, 20),
        FormFactor.pad ||
        FormFactor.window => const EdgeInsets.fromLTRB(16, 12, 16, 12),
        FormFactor.television => const EdgeInsets.fromLTRB(32, 36, 48, 32),
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          SizedBox(height: television ? 20 : 12),
          Flexible(
            child: Padding(
              padding: EdgeInsets.only(
                right: form == FormFactor.phone ? 12 : 0,
              ),
              child: grouped
                  ? _grouped(options, groups, active, spacing)
                  : _grid(options, spacing),
            ),
          ),
          if (widget.action case final action?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FocusRing(
                child: TextButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    action.onPressed();
                  },
                  icon: Icon(action.icon),
                  label: Text(action.label),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _grid(
    List<ChoiceOption<T>> options,
    double spacing, {
    bool nested = false,
  }) {
    final form = widget.form;
    final television = form == FormFactor.television;
    return GridView.builder(
      shrinkWrap: true,
      primary: nested ? false : null,
      physics: nested ? const NeverScrollableScrollPhysics() : null,
      padding: nested ? EdgeInsets.zero : EdgeInsets.all(television ? 12 : 6),
      itemCount: options.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: widget.columns,
        mainAxisSpacing: spacing,
        crossAxisSpacing: spacing,
        mainAxisExtent: switch ((form, widget.twoLine)) {
          (FormFactor.phone, false) => 44,
          (FormFactor.phone, true) => 58,
          (FormFactor.pad || FormFactor.window, false) => 36,
          (FormFactor.pad || FormFactor.window, true) => 50,
          (FormFactor.television, false) => 48,
          (FormFactor.television, true) => 64,
        },
      ),
      itemBuilder: (context, index) => _ChoiceCell<T>(
        option: options[index],
        selected: options[index].value == widget.selected,
        form: form,
      ),
    );
  }

  Widget _grouped(
    List<ChoiceOption<T>> options,
    List<String> groups,
    String? active,
    double spacing,
  ) {
    final form = widget.form;
    final colors = Theme.of(context).colorScheme;
    final panelColor = switch (form) {
      FormFactor.phone || FormFactor.television => colors.surfaceContainerLow,
      FormFactor.pad || FormFactor.window => colors.surfaceContainerHigh,
    };
    int count(String group) =>
        options.where((option) => option.group == group).length;
    final inset = form == FormFactor.television ? 12.0 : 6.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(inset, 4, inset, 4),
          child: CategoryFilterBar<String>(
            backgroundColor: panelColor,
            selected: active,
            options: [
              CategoryFilterItem(null, tr('全部'), options.length),
              for (final group in groups)
                CategoryFilterItem(group, group, count(group)),
            ],
            onSelected: (group) => setState(() => _group = group),
          ),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            primary: false,
            padding: EdgeInsets.all(inset),
            children: [
              for (final group in active == null ? groups : [active]) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 10, 6, 4),
                  child: CategorySectionHeader(
                    title: group,
                    count: count(group),
                  ),
                ),
                _grid(
                  [
                    for (final option in options)
                      if (option.group == group) option,
                  ],
                  spacing,
                  nested: true,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ChoiceCell<T> extends StatelessWidget {
  const _ChoiceCell({
    required this.option,
    required this.selected,
    required this.form,
  });
  final ChoiceOption<T> option;
  final bool selected;
  final FormFactor form;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final adult = option.adult ?? false;
    final radius = switch (form) {
      FormFactor.phone => 12.0,
      FormFactor.pad || FormFactor.window => 10.0,
      FormFactor.television => 14.0,
    };
    return FocusRing(
      radius: radius,
      child: Material(
        color: selected
            ? adult
                  ? colors.errorContainer
                  : colors.secondaryContainer
            : Colors.transparent,
        shape: smoothShape(
          radius,
          side: selected
              ? BorderSide.none
              : BorderSide(
                  color: adult
                      ? colors.error.withValues(alpha: 0.45)
                      : colors.outlineVariant,
                ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          autofocus: selected,
          focusColor: Colors.transparent,
          onTap: () => Navigator.pop(context, option.value),
          child: Semantics(
            selected: selected,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (adult)
                          Container(
                            width: 6,
                            height: 6,
                            margin: const EdgeInsets.only(right: 4),
                            decoration: BoxDecoration(
                              color: selected
                                  ? colors.onErrorContainer
                                  : colors.error,
                              shape: BoxShape.circle,
                            ),
                          ),
                        Flexible(
                          child: Text(
                            option.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: form == FormFactor.television ? 15 : 14,
                              fontWeight: selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: selected
                                  ? adult
                                        ? colors.onErrorContainer
                                        : colors.onSecondaryContainer
                                  : adult
                                  ? colors.error
                                  : option.unavailable
                                  ? colors.onSurfaceVariant
                                  : colors.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (option.unavailable)
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Text(
                          tr('不可用'),
                          style: TextStyle(
                            fontSize: form == FormFactor.television ? 12 : 10,
                            fontWeight: FontWeight.w600,
                            color: selected
                                ? adult
                                      ? colors.onErrorContainer
                                      : colors.onSecondaryContainer
                                : colors.error,
                          ),
                        ),
                      ),
                    if (option.translate case final source?)
                      TranslatedText(
                        source,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: form == FormFactor.television ? 13 : 11,
                          color: selected
                              ? colors.onSecondaryContainer
                              : colors.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AnchoredRoute<T> extends PopupRoute<T> {
  _AnchoredRoute({
    required this.anchor,
    required this.width,
    required this.builder,
    this.theme,
    required this.menu,
    required this.transitionDuration,
    required this.reverseTransitionDuration,
    required this.barrierLabel,
  });
  final Rect anchor;
  final double width;
  final WidgetBuilder builder;
  final ThemeData? theme;
  final bool menu;
  @override
  final Duration transitionDuration;
  @override
  final Duration reverseTransitionDuration;
  @override
  final String barrierLabel;

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (menu) return child;
    final curved = animation.drive(CurveTween(curve: Motion.enter));
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, .025),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }

  @override
  Widget buildPage(BuildContext context, _, _) {
    final activeTheme = theme ?? Theme.of(context);
    final colors = activeTheme.colorScheme;
    Widget panel = Material(
      color: menu ? const Color(0xFF222226) : colors.surfaceContainerHigh,
      elevation: 6,
      shape: menu
          ? smoothShape(12)
          : smoothShape(16, side: BorderSide(color: colors.outlineVariant)),
      clipBehavior: Clip.antiAlias,
      child: Builder(builder: builder),
    );
    if (menu) {
      final curved = animation!.drive(CurveTween(curve: Motion.standard));
      panel = FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          alignment: Alignment.bottomRight,
          scale: Tween(begin: .92, end: 1.0).animate(curved),
          child: panel,
        ),
      );
    }
    return CustomSingleChildLayout(
      delegate: _AnchoredLayout(anchor, width),
      child: theme != null ? Theme(data: activeTheme, child: panel) : panel,
    );
  }
}

class _AnchoredLayout extends SingleChildLayoutDelegate {
  const _AnchoredLayout(this.anchor, this.width);
  final Rect anchor;
  final double width;
  static const _margin = 16.0;
  static const _gap = 6.0;

  bool _placeAbove(double maxHeight) {
    final below = maxHeight - anchor.bottom - _gap - _margin;
    final above = anchor.top - _gap - _margin;
    return below < 220 && above > below;
  }

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final maxWidth = math.min(width, constraints.maxWidth - _margin * 2);
    final above = _placeAbove(constraints.maxHeight);
    final available = above
        ? anchor.top - _gap - _margin
        : constraints.maxHeight - anchor.bottom - _gap - _margin;
    return BoxConstraints(
      maxWidth: maxWidth,
      minWidth: maxWidth,
      maxHeight: math.max(0, available),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final x = (anchor.right - childSize.width).clamp(
      _margin,
      math.max(_margin, size.width - childSize.width - _margin),
    );
    final y = _placeAbove(size.height)
        ? math.max(_margin, anchor.top - _gap - childSize.height)
        : anchor.bottom + _gap;
    return Offset(x.toDouble(), y.toDouble());
  }

  @override
  bool shouldRelayout(_AnchoredLayout oldDelegate) =>
      anchor != oldDelegate.anchor || width != oldDelegate.width;
}
