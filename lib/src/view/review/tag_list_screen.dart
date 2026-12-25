import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/verdict_tags.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/platform_alert_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// The tag list: rename or remove tags, add your own, bring back the starter ones.
class const TagListScreen({super.key}) extends ConsumerWidget {
  static Route<dynamic> buildRoute() {
    return buildScreenRoute(screen: const TagListScreen());
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tags = ref.watch(tagListProvider);
    final tagList = ref.read(tagListProvider.notifier);
    final verdictTags = ref.watch(verdictTagListProvider);
    final verdictList = ref.read(verdictTagListProvider.notifier);
    return PlatformScaffold(
      appBar: const PlatformAppBar(title: Text('Tags')),
      body: ListView(
        children: [
          for (final kind in TagKind.values)
            ListSection(
              header: Text(kind.label),
              children: [
                for (final tag in tags.where((tag) => tag.kind == kind))
                  ListTile(
                    key: ValueKey('tag-${tag.id}'),
                    title: Text(tag.label),
                    subtitle: tag.meaning != null ? Text(tag.meaning!) : null,
                    onTap: () =>
                        _editMoveTag(context, title: 'Edit tag', kind: kind, tag: tag).then(
                          (edit) => edit != null
                              ? tagList.edit(
                                  tag.id,
                                  label: edit.label,
                                  description: edit.description,
                                )
                              : null,
                        ),
                    trailing: IconButton(
                      tooltip: 'Remove ${tag.label}',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => tagList.remove(tag.id),
                    ),
                  ),
                ListTile(
                  leading: const Icon(Icons.add),
                  title: Text('Add a tag to ${kind.label.toLowerCase()}'),
                  onTap: () => _editMoveTag(context, title: 'New tag', kind: kind).then((edit) {
                    if (edit != null) {
                      tagList.add(edit.label, kind, description: edit.description);
                    }
                  }),
                ),
              ],
            ),
          // The game tags: the user's verdict on a whole game.
          for (final kind in VerdictKind.values)
            ListSection(
              header: Text('Game tags · ${kind.label}'),
              children: [
                for (final tag in verdictTags.where((tag) => tag.kind == kind))
                  ListTile(
                    title: Text(tag.label),
                    onTap: () => _editTag(
                      context,
                      title: 'Rename game tag',
                      initial: tag.label,
                    ).then((label) => label != null ? verdictList.rename(tag.id, label) : null),
                    trailing: IconButton(
                      tooltip: 'Remove ${tag.label}',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => verdictList.remove(tag.id),
                    ),
                  ),
                ListTile(
                  leading: const Icon(Icons.add),
                  title: Text('Add a ${kind.label.toLowerCase()} game tag'),
                  onTap: () => _editTag(context, title: 'New game tag').then((label) {
                    if (label != null) verdictList.add(label, kind);
                  }),
                ),
              ],
            ),
          ListSection(
            children: [
              ListTile(
                leading: const Icon(Icons.restart_alt),
                title: const Text('Restore the starter tags'),
                subtitle: const Text('Their names and descriptions too. Keeps your own tags'),
                onTap: () {
                  tagList.restoreStarterTags();
                  verdictList.restoreStarterTags();
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Asks for a move tag's name and description; null if cancelled or left without a name.
  Future<({String label, String description})?> _editMoveTag(
    BuildContext context, {
    required String title,
    required TagKind kind,
    GameTag? tag,
  }) {
    final name = TextEditingController(text: tag?.label);
    final description = TextEditingController(text: tag?.description);
    return showAdaptiveDialog<({String label, String description})>(
      context: context,
      builder: (context) => PlatformAlertDialog(
        title: Text(title),
        content: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const ValueKey('tag-name-field'),
                controller: name,
                autofocus: tag == null,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'Name',
                  hintText: kind == .mistake ? 'e.g. Rushed move' : null,
                ),
              ),
              const SizedBox(height: 12.0),
              TextField(
                key: const ValueKey('tag-description-field'),
                controller: description,
                minLines: 2,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'What it means (optional)',
                  hintText: 'e.g. I moved before checking their threats',
                ),
              ),
            ],
          ),
        ),
        actions: [
          PlatformDialogAction(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          PlatformDialogAction(
            cupertinoIsDefaultAction: true,
            onPressed: () {
              final label = name.text.trim();
              Navigator.of(context)
                  .pop(label.isEmpty ? null : (label: label, description: description.text.trim()));
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ).whenComplete(() {
      name.dispose();
      description.dispose();
    });
  }

  /// Asks for a tag name; null if cancelled.
  Future<String?> _editTag(
    BuildContext context, {
    required String title,
    TagKind? kind,
    String? initial,
  }) {
    final controller = TextEditingController(text: initial);
    return showAdaptiveDialog<String>(
      context: context,
      builder: (context) => PlatformAlertDialog(
        title: Text(title),
        content: Material(
          type: MaterialType.transparency,
          child: TextField(
            controller: controller,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(hintText: kind == .mistake ? 'e.g. Rushed move' : null),
          ),
        ),
        actions: [
          PlatformDialogAction(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          PlatformDialogAction(
            cupertinoIsDefaultAction: true,
            onPressed: () {
              final label = controller.text.trim();
              Navigator.of(context).pop(label.isEmpty ? null : label);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }
}
