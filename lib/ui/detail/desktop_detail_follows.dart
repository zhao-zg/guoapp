part of 'desktop_detail.dart';

class DesktopOtherFollowsDialog extends StatefulWidget {
  const DesktopOtherFollowsDialog({
    super.key,
    required this.store,
    required this.drama,
  });

  final LocalStore store;
  final Drama drama;

  @override
  State<DesktopOtherFollowsDialog> createState() =>
      _DesktopOtherFollowsDialogState();
}

class _DesktopOtherFollowsDialogState extends State<DesktopOtherFollowsDialog> {
  Set<String>? _followed;
  final _busy = <String>{};
  String? _error;

  List<LocalProfile> get _others => [
    for (final profile in widget.store.profiles)
      if (!profile.admin) profile,
  ];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final followed = await widget.store.profilesFollowing(widget.drama.id);
      if (mounted) setState(() => _followed = followed);
    } catch (failure) {
      if (mounted) {
        setState(() {
          _followed = {};
          _error = failure is StateError ? failure.message : '$failure';
        });
      }
    }
  }

  Future<void> _toggle(LocalProfile profile, bool next) async {
    if (_busy.contains(profile.id)) return;
    setState(() {
      _busy.add(profile.id);
      _error = null;
      if (next) {
        _followed!.add(profile.id);
      } else {
        _followed!.remove(profile.id);
      }
    });
    try {
      await widget.store.setFavoriteForProfile(
        profile.id,
        widget.drama,
        following: next,
      );
    } catch (failure) {
      if (!mounted) return;
      setState(() {
        if (next) {
          _followed!.remove(profile.id);
        } else {
          _followed!.add(profile.id);
        }
        _error = failure is StateError ? failure.message : '$failure';
      });
    } finally {
      if (mounted) setState(() => _busy.remove(profile.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final followed = _followed;
    final others = _others;
    return DesktopSettingsDialogFrame(
      title: tr('为其他用户追剧'),
      maxWidth: 440,
      content: followed == null
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(
                heightFactor: 1,
                child: SizedBox.square(
                  dimension: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.2),
                ),
              ),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (others.isNotEmpty)
                  GroupCard(
                    children: [
                      for (final (index, profile) in others.indexed) ...[
                        if (index > 0)
                          Divider(
                            height: 1,
                            thickness: 1,
                            indent: 16,
                            endIndent: 16,
                            color: desktopSettingsDividerColor(colors),
                          ),
                        _profileRow(
                          context,
                          profile: profile,
                          checked: followed.contains(profile.id),
                        ),
                      ],
                    ],
                  ),
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      error,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.error,
                      ),
                    ),
                  ),
              ],
            ),
      actions: [
        DesktopDialogButton(
          label: tr('完成'),
          tone: DesktopDialogButtonTone.primary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  Widget _profileRow(
    BuildContext context, {
    required LocalProfile profile,
    required bool checked,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final allowed = profile.allows(widget.drama.source);
    final enabled = (checked || allowed) && !_busy.contains(profile.id);
    final subtitle = !allowed
        ? tr('未开放此站源')
        : !profile.browse
        ? tr('仅看追剧')
        : null;
    return InkWell(
      onTap: enabled ? () => _toggle(profile, !checked) : null,
      splashFactory: NoSplash.splashFactory,
      overlayColor: AppTheme.overlay(colors.onSurface),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          spacing: 12,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    profile.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: enabled
                          ? colors.onSurface
                          : colors.onSurfaceVariant,
                    ),
                  ),
                  if (subtitle != null)
                    Text(subtitle, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            Checkbox(
              value: checked,
              onChanged: enabled
                  ? (value) => _toggle(profile, value ?? false)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
