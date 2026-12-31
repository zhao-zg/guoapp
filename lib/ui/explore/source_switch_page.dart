import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/sources/module_category.dart';
import '../../features/sources/module_health_runner.dart';
import '../../features/sources/module_probe.dart';
import '../../features/storage/local_store.dart';
import '../app_scope.dart';
import '../theme/app_theme.dart';
import '../widgets/desktop_page_header.dart';
import '../widgets/motion/motion_widgets.dart';
import '../widgets/status_view.dart';

class SourceSwitchPage extends StatefulWidget {
  const SourceSwitchPage({
    super.key,
    required this.store,
    required this.onSelected,
  });

  final LocalStore store;
  final VoidCallback onSelected;

  @override
  State<SourceSwitchPage> createState() => _SourceSwitchPageState();
}

class _SourceSwitchPageState extends State<SourceSwitchPage> {
  bool _switching = false;
  ModuleHealthRunner? _healthRunner;
  late final _initialHealth = widget.store.moduleHealth;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = widget.store;
    if (_healthRunner != null || !store.profile.admin || store.locked) return;
    final runner = _healthRunner = ModuleHealthRunner(
      repository: AppScope.of(context).repository,
      store: store,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(runner.run(store.browseSources.map((site) => site.id)));
      }
    });
  }

  @override
  void dispose() {
    _healthRunner?.dispose();
    super.dispose();
  }

  Future<void> _select(String id) async {
    if (_switching || !widget.store.canBrowse) return;
    if (id != widget.store.source) {
      setState(() => _switching = true);
      try {
        await widget.store.setSource(id);
      } catch (_) {
        if (mounted && ModalRoute.isCurrentOf(context) == true) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(tr('未能切换站源，请重试'))));
        }
        return;
      } finally {
        if (mounted) setState(() => _switching = false);
      }
    }
    if (mounted &&
        ModalRoute.isCurrentOf(context) == true &&
        widget.store.source == id) {
      widget.onSelected();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final store = widget.store;
      final groups = [
        for (final (category, group) in groupModulesByCategory(
          store.browseSources,
          moduleCategoryOfSite,
        ))
          (
            category,
            [
              ...group.where(
                (site) => !moduleHealthUnavailable(_initialHealth[site.id]),
              ),
              ...group.where(
                (site) => moduleHealthUnavailable(_initialHealth[site.id]),
              ),
            ],
          ),
      ];
      final current = store.source;
      final colors = Theme.of(context).colorScheme;
      final desktop = AppScope.formFactorOf(context) == FormFactor.window;
      return Scaffold(
        appBar: desktop ? null : AppBar(title: Text(tr('切换站源'))),
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (desktop)
                DesktopPageHeader(title: tr('切换站源'), actions: const []),
              Expanded(
                child: StaggerScope(
                  offsetY: 16,
                  child: !store.canBrowse || groups.isEmpty
                      ? StaggerWave(
                          wave: 0,
                          child: StatusView(
                            title: tr('暂无可用站源'),
                            message: store.profile.admin
                                ? tr('在模块管理中开启站源，即可浏览剧集。')
                                : null,
                            icon: Icons.public_off_rounded,
                          ),
                        )
                      : LayoutBuilder(
                          builder: (context, constraints) {
                            final inset = desktop
                                ? DesktopPageHeader.inset
                                : 16.0;
                            final usable = math.max(
                              0.0,
                              constraints.maxWidth - inset * 2,
                            );
                            final columns = math.max(
                              1,
                              ((usable + 12) / (192 + 12)).ceil(),
                            );
                            return CustomScrollView(
                              slivers: [
                                for (final (category, group) in groups) ...[
                                  SliverToBoxAdapter(
                                    child: Padding(
                                      padding: EdgeInsets.fromLTRB(
                                        inset,
                                        12,
                                        inset,
                                        8,
                                      ),
                                      child: Text(
                                        moduleCategoryLabel(category),
                                        style: Theme.of(
                                          context,
                                        ).textTheme.titleSmall,
                                      ),
                                    ),
                                  ),
                                  SliverPadding(
                                    padding: EdgeInsets.fromLTRB(
                                      inset,
                                      0,
                                      inset,
                                      16,
                                    ),
                                    sliver: SliverGrid.builder(
                                      gridDelegate:
                                          const SliverGridDelegateWithMaxCrossAxisExtent(
                                            maxCrossAxisExtent: 192,
                                            mainAxisExtent: 58,
                                            crossAxisSpacing: 12,
                                            mainAxisSpacing: 12,
                                          ),
                                      itemCount: group.length,
                                      itemBuilder: (context, index) {
                                        final site = group[index];
                                        final selected = site.id == current;
                                        final unavailable =
                                            moduleHealthUnavailable(
                                              store.moduleHealth[site.id],
                                            );
                                        return StaggerWave(
                                          key: ValueKey(site.id),
                                          wave:
                                              (index ~/ columns) +
                                              (index % columns),
                                          child: Semantics(
                                            selected: selected,
                                            inMutuallyExclusiveGroup: true,
                                            child: TextButton(
                                              onPressed: _switching
                                                  ? null
                                                  : () => _select(site.id),
                                              style: TextButton.styleFrom(
                                                shape: smoothShape(
                                                  AppRadius.item,
                                                ),
                                                backgroundColor: selected
                                                    ? colors.accentOn(
                                                        colors.surface,
                                                      )
                                                    : colors.surfaceContainer,
                                                foregroundColor: selected
                                                    ? colors.primary
                                                    : colors.onSurface,
                                                overlayColor: colors.onSurface,
                                                splashFactory:
                                                    NoSplash.splashFactory,
                                              ),
                                              child: Column(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  Text(
                                                    site.name,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 15,
                                                      fontWeight: selected
                                                          ? FontWeight.w700
                                                          : FontWeight.w500,
                                                    ),
                                                  ),
                                                  if (unavailable)
                                                    Text(
                                                      tr('不可用'),
                                                      style: Theme.of(
                                                        context,
                                                      ).textTheme.labelSmall,
                                                    ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ],
                              ],
                            );
                          },
                        ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
