part of 'modules_page.dart';

class _ModuleCard extends StatelessWidget {
  const _ModuleCard({
    required this.name,
    required this.adult,
    required this.version,
    required this.id,
    required this.body,
    this.unavailable = false,
    this.trailing,
    this.leading = const [],
    this.actions = const [],
    this.onTap,
  });
  final String name;
  final bool adult;
  final String version;
  final String id;
  final List<Widget> body;
  final bool unavailable;
  final Widget? trailing;
  final List<Widget> leading;
  final List<Widget> actions;
  final VoidCallback? onTap;

  void _reveal(BuildContext context) {
    final box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      box.showOnScreen(rect: (Offset.zero & box.size).inflate(16));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final television = AppScope.of(context).television;
    final meta = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.35,
    );
    final footer = leading.isNotEmpty || actions.isNotEmpty;
    final bottom = footer ? 10.0 : 14.0;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DefaultTextStyle.merge(
          style: theme.textTheme.titleMedium?.copyWith(fontSize: 18),
          child: _ModuleTitle(name, adult: adult, unavailable: unavailable),
        ),
        const SizedBox(height: 2),
        Text(
          tr('版本：{0}', [version.isEmpty ? tr('未标注') : version]),
          style: meta,
        ),
        Text(tr('标识：{0}', [id]), style: meta),
        if (body.isNotEmpty) ...[const SizedBox(height: 6), ...body],
      ],
    );
    final header = television
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _televisionDetails(details, bottom)),
              if (trailing case final trailing?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 14, 12, 0),
                  child: trailing,
                ),
            ],
          )
        : Padding(
            padding: EdgeInsets.fromLTRB(18, 14, 12, bottom),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: details),
                ?trailing,
              ],
            ),
          );
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (focused && television) _reveal(context);
      },
      child: GroupCard(
        children: [
          InkWell(
            onTap: television ? null : onTap,
            child: Column(
              children: [
                header,
                if (footer) ...[
                  Divider(
                    height: 1,
                    indent: 18,
                    endIndent: 18,
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.6,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                    child: Row(
                      spacing: 8,
                      children: [...leading, const Spacer(), ...actions],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _televisionDetails(Widget details, double bottom) {
    final padded = Padding(
      padding: EdgeInsets.fromLTRB(18, 14, 12, bottom),
      child: details,
    );
    final tap = onTap;
    if (tap == null) return padded;
    return TileFocus(
      builder: (focusNode) =>
          InkWell(focusNode: focusNode, onTap: tap, child: padded),
    );
  }
}

ButtonStyle _cardButton(ColorScheme colors, {bool primary = false}) =>
    FilledButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      backgroundColor: primary ? colors.primaryContainer : null,
      foregroundColor: primary ? colors.onPrimaryContainer : null,
    );

class _InstalledCard extends StatelessWidget {
  const _InstalledCard({
    super.key,
    required this.module,
    required this.update,
    required this.enabled,
    required this.health,
    required this.probing,
    required this.requirements,
    required this.onToggle,
    required this.admin,
    required this.revision,
    required this.onDetails,
    required this.onUpdate,
    required this.onUninstall,
  });
  final SourceModule module;
  final ModuleIndexEntry? update;
  final bool enabled;
  final ModuleHealth? health;
  final bool probing;
  final List<String> requirements;
  final ValueChanged<bool>? onToggle;
  final bool admin;
  final int revision;
  final VoidCallback onDetails;
  final VoidCallback? onUpdate;
  final VoidCallback? onUninstall;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final television = AppScope.of(context).television;
    final card = _ModuleCard(
      name: module.name,
      adult: module.adult,
      version: module.version,
      id: module.id,
      unavailable: moduleHealthUnavailable(health),
      body: [
        if (module.error.isNotEmpty)
          Text(module.error, style: TextStyle(color: colors.error))
        else ...[
          if (requirements.isNotEmpty) ...[
            ModuleRequirementBadges(requirements: requirements),
            const SizedBox(height: 4),
          ],
          if (module.description.isNotEmpty) Text(module.description),
          const SizedBox(height: 4),
          ModuleHealthStatus(health: health, probing: probing),
          if (update case final update?)
            Text(
              tr('可更新到 {0}', [update.version]),
              style: TextStyle(color: colors.primary),
            ),
        ],
      ],
      trailing: television
          ? null
          : FocusRing(
              radius: 20,
              child: Switch(value: enabled, onChanged: onToggle),
            ),
      onTap: onDetails,
      leading: [
        if (!television && sourceAccountAvailable(module.id))
          SourceAccountButton(
            key: ValueKey(module.id),
            source: module.id,
            sourceName: module.name,
            admin: admin,
            revision: revision,
            style: _cardButton(colors),
          ),
      ],
      actions: television
          ? const []
          : [
              if (update != null) ...[
                FocusRing(
                  radius: 20,
                  child: FilledButton.tonalIcon(
                    style: _cardButton(colors, primary: true),
                    onPressed: onUpdate,
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: Text(tr('更新')),
                  ),
                ),
                FocusRing(
                  radius: 20,
                  child: IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    tooltip: tr('卸载'),
                    onPressed: onUninstall,
                    icon: const Icon(Icons.delete_outline_rounded),
                  ),
                ),
              ] else
                FocusRing(
                  radius: 20,
                  child: FilledButton.tonalIcon(
                    style: _cardButton(colors),
                    onPressed: onUninstall,
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: Text(tr('卸载')),
                  ),
                ),
            ],
    );
    return television && !enabled ? Opacity(opacity: 0.4, child: card) : card;
  }
}

class _IndexCard extends StatelessWidget {
  const _IndexCard({
    super.key,
    this.switching = false,
    required this.entry,
    required this.records,
    required this.requirements,
    required this.health,
    required this.onInstall,
  });
  final ModuleIndexEntry entry;
  final bool switching;
  final String? records;
  final List<String> requirements;
  final ModuleHealth? health;
  final VoidCallback? onInstall;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return _ModuleCard(
      name: entry.name,
      adult: entry.adult,
      version: entry.version,
      id: entry.id,
      unavailable: moduleHealthUnavailable(health),
      body: [
        if (requirements.isNotEmpty) ...[
          ModuleRequirementBadges(requirements: requirements),
          const SizedBox(height: 4),
        ],
        if (entry.description.isNotEmpty) Text(entry.description),
        if (records != null)
          Text(
            tr('待恢复：{0}', [records]),
            style: TextStyle(color: colors.primary),
          ),
      ],
      trailing: FocusRing(
        radius: 20,
        child: FilledButton.tonalIcon(
          style: _cardButton(colors, primary: true),
          onPressed: onInstall,
          icon: const Icon(Icons.download_rounded),
          label: Text(tr(switching ? '换源' : '安装')),
        ),
      ),
    );
  }
}

class _ModuleTitle extends StatelessWidget {
  const _ModuleTitle(
    this.text, {
    required this.adult,
    this.unavailable = false,
  });
  final String text;
  final bool adult;
  final bool unavailable;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 8,
    children: [
      Flexible(child: Text(text)),
      if (unavailable) const ModuleUnavailableBadge(),
      ContentRatingBadge(adult: adult),
    ],
  );
}

List<(String, String, int, bool, bool)> _moduleFacts(
  SourceModule module, {
  required bool install,
}) {
  final version = module.version.isEmpty ? tr('未标注') : module.version;
  final dynamicHosts = module.dynamicHosts;
  return [
    (
      tr('版本'),
      install && module.installed
          ? '${module.previous.isEmpty ? tr('未标注') : module.previous} → $version'
          : version,
      1,
      false,
      false,
    ),
    (tr('标识'), module.id, 1, false, false),
    (tr('内容分级'), module.adult ? tr('限制级') : tr('非限制级'), 1, false, false),
    (
      tr('可访问的域名'),
      module.hosts.isEmpty ? tr('无') : module.hosts.join('\n'),
      1,
      false,
      true,
    ),
    if (dynamicHosts != null)
      (
        tr('动态域名'),
        describeDynamicHostPolicy(module),
        3,
        isDynamicHostWarning(module),
        false,
      ),
    if (!install && dynamicHosts != null)
      (
        tr('当前动态域名'),
        dynamicHosts.active.isEmpty
            ? tr('尚未获取')
            : dynamicHosts.active.join('\n'),
        1,
        false,
        true,
      ),
    (
      tr('提供的功能'),
      [
        tr('目录、详情和播放'),
        for (final name in module.capabilities)
          moduleCapabilityNames[name] ?? name,
      ].join(tr('、')),
      2,
      false,
      false,
    ),
  ];
}

class _ModuleFact extends StatelessWidget {
  const _ModuleFact(this.title, this.body, {this.warning = false});
  final String title;
  final String body;
  final bool warning;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(title, style: Theme.of(context).textTheme.labelLarge),
        Text(
          body,
          style: warning
              ? TextStyle(color: Theme.of(context).colorScheme.error)
              : null,
        ),
      ],
    ),
  );
}
