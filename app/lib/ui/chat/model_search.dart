part of 'model_sheet.dart';

class _ModelSearch extends StatefulWidget {
  const _ModelSearch({
    required this.groups,
    required this.selected,
    required this.hint,
    required this.onBack,
    required this.onPick,
  });

  final List<ProviderGroup> groups;
  final ModelInfo? selected;
  final String hint;
  final VoidCallback onBack;
  final ValueChanged<ModelInfo>? onPick;

  @override
  State<_ModelSearch> createState() => _ModelSearchState();
}

class _ModelSearchState extends State<_ModelSearch> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  // Search across channels without changing the channel being browsed. Keep
  // the catalog's actual ModelInfo instances for the same selection checks.
  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final query = _search.text.trim().toLowerCase();
    final terms = query.split(RegExp(r'\s+'));
    final onPick = widget.onPick;
    final matches = [
      for (final group in widget.groups)
        for (final model in group.models)
          if (query.isEmpty ||
              terms.every('${group.id} ${group.name} ${model.id} ${model.name}'.toLowerCase().contains))
            (group.name, model),
    ];
    const inset = SheetTitleBar.inset;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: inset),
              child: TextField(
                key: const ValueKey('model-search'),
                controller: _search,
                autofocus: true,
                autocorrect: false,
                textInputAction: TextInputAction.search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: widget.hint,
                  prefixIcon: IconButton(
                    icon: const Icon(AppIcons.back),
                    tooltip: l10n.commonBack,
                    onPressed: widget.onBack,
                  ),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(AppIcons.clear),
                          tooltip: l10n.commonClear,
                          onPressed: () => setState(_search.clear),
                        ),
                ),
              ),
            ),
            Expanded(
              child: matches.isEmpty
                  ? Center(child: Text(l10n.engineProviderNoMatchingModels))
                  : ListView.separated(
                      key: ValueKey(query),
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.all(inset),
                      itemCount: matches.length,
                      separatorBuilder: (_, _) => const SizedBox(height: ModelCardGrid.gap),
                      itemBuilder: (context, index) {
                        final (channel, model) = matches[index];
                        return Row(
                          key: _cardKey(model),
                          children: [
                            Expanded(
                              child: _ModelCard(
                                name: shortModelName(model.name),
                                description: '$channel · ${model.id}',
                                selected: identical(widget.selected, model),
                                onTap: onPick == null ? null : () => onPick(model),
                              ),
                            ),
                            if (onPick != null) _VisibilityButton(model),
                          ],
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VisibilityButton extends ConsumerWidget {
  const _VisibilityButton(this.model);
  final ModelInfo model;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = hiddenModelsProvider(model.provider);
    final hidden = ref.watch(provider.select((ids) => ids.contains(model.id)));
    return IconButton(
      tooltip: hidden ? context.l10n.engineProviderShowModel : context.l10n.engineProviderHideModel,
      icon: Icon(hidden ? AppIcons.hideSecret : AppIcons.preview),
      onPressed: () {
        final ids = ref.read(provider).toSet();
        if (!ids.remove(model.id)) ids.add(model.id);
        unawaited(ref.read(provider.notifier).save(ids.toList()));
      },
    );
  }
}
