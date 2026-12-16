part of 'detail_page.dart';

class _DescriptionDialog extends StatefulWidget {
  const _DescriptionDialog({required this.drama});
  final Drama drama;

  @override
  State<_DescriptionDialog> createState() => _DescriptionDialogState();
}

class _DescriptionDialogState extends State<_DescriptionDialog> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(KeyEvent event) {
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -120.0,
      LogicalKeyboardKey.arrowDown => 120.0,
      _ => null,
    };
    if (event is KeyUpEvent || step == null) return KeyEventResult.ignored;
    if (_scroll.hasClients) {
      final position = _scroll.position;
      _scroll.animateTo(
        (position.pixels + step).clamp(0, position.maxScrollExtent),
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
      );
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: (_, event) => _onKey(event),
    child: AlertDialog(
      title: Text(widget.drama.title),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          controller: _scroll,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Text(
                widget.drama.description,
                style: const TextStyle(fontSize: 16, height: 1.7),
              ),
              TranslatedText(
                widget.drama.description,
                style: const TextStyle(
                  fontSize: 16,
                  height: 1.7,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        FocusRing(
          radius: 20,
          child: TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('关闭')),
          ),
        ),
      ],
    ),
  );
}

class _OtherFollowsDialog extends StatefulWidget {
  const _OtherFollowsDialog({required this.store, required this.drama});
  final LocalStore store;
  final Drama drama;

  @override
  State<_OtherFollowsDialog> createState() => _OtherFollowsDialogState();
}

class _OtherFollowsDialogState extends State<_OtherFollowsDialog> {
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
    final colors = Theme.of(context).colorScheme;
    final followed = _followed;
    final others = _others;
    final firstEnabled = others.indexWhere(
      (profile) =>
          (followed?.contains(profile.id) ?? false) ||
          profile.allows(widget.drama.source),
    );
    return AlertDialog(
      title: Text(tr('为其他用户追剧')),
      content: SizedBox(
        width: 420,
        child: followed == null
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  heightFactor: 1,
                  child: SizedBox.square(
                    dimension: 24,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  ),
                ),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 360),
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final (index, profile) in others.indexed)
                          Builder(
                            builder: (context) {
                              final checked = followed.contains(profile.id);
                              final allowed = profile.allows(
                                widget.drama.source,
                              );
                              final enabled =
                                  (checked || allowed) &&
                                  !_busy.contains(profile.id);
                              final subtitle = !allowed
                                  ? tr('未开放此站源')
                                  : !profile.browse
                                  ? tr('仅看追剧')
                                  : null;
                              return TileFocus(
                                builder: (focusNode) => ListTile(
                                  focusNode: focusNode,
                                  autofocus: index == firstEnabled,
                                  enabled: enabled,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  title: Text(
                                    profile.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: subtitle == null
                                      ? null
                                      : Text(subtitle),
                                  trailing: ExcludeFocus(
                                    child: Checkbox(
                                      value: checked,
                                      onChanged: enabled
                                          ? (value) =>
                                                _toggle(profile, value ?? false)
                                          : null,
                                    ),
                                  ),
                                  onTap: enabled
                                      ? () => _toggle(profile, !checked)
                                      : null,
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                  if (_error case final error?)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        error,
                        style: TextStyle(fontSize: 13, color: colors.error),
                      ),
                    ),
                ],
              ),
      ),
      actions: [
        FocusRing(
          radius: 20,
          child: FilledButton(
            autofocus: followed != null && firstEnabled < 0,
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('完成')),
          ),
        ),
      ],
    );
  }
}
