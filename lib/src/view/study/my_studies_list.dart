import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/model/study/study_repository.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/view/study/study_screen.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:material_ui/material_ui.dart';

/// The signed in user's studies, private ones included, the most recently updated first: the Mine
/// tab of the studies.
class const MyStudiesList({super.key}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final studies = ref.watch(myStudiesProvider);
    return RefreshIndicator.adaptive(
      onRefresh: () => ref.refresh(myStudiesProvider.future),
      child: switch (studies) {
        AsyncData(:final value) when value.isEmpty => ListView(
          children: const [
            Padding(
              padding: Styles.bodyPadding,
              child: Text(
                'No studies of yours yet. Create one with +, or from a book.',
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
        AsyncData(:final value) => ListView(
          children: [
            ListSection(
              hasLeading: true,
              children: [
                for (final study in value)
                  ListTile(
                    key: ValueKey('my-study-${study.id.value}'),
                    leading: const Icon(Icons.local_library_outlined),
                    title: Text(study.name),
                    subtitle: Text('Updated ${DateFormat.yMMMd().format(study.updatedAt)}'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).pushHidingTabBar(
                      StudyScreen.buildRoute((id: study.id, initialChapter: null)),
                    ),
                  ),
              ],
            ),
          ],
        ),
        AsyncError() => ListView(
          children: const [
            Padding(
              padding: Styles.bodyPadding,
              child: Text('Could not load your studies.', textAlign: TextAlign.center),
            ),
          ],
        ),
        _ => const Center(child: CircularProgressIndicator.adaptive()),
      },
    );
  }
}
