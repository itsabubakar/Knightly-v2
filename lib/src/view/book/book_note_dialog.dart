import 'package:material_ui/material_ui.dart';

/// Asks for a note on the move [label] of a book ("17… Be6"), starting from its note [initial].
///
/// Returns the note written (empty to remove it), or null if cancelled.
Future<String?> showBookNoteDialog(
  BuildContext context, {
  required String label,
  String? initial,
}) async {
  final input = TextEditingController(text: initial);
  final note = await showAdaptiveDialog<String>(
    context: context,
    builder: (context) => AlertDialog.adaptive(
      title: Text('Note on $label'),
      content: Material(
        type: MaterialType.transparency,
        child: TextField(
          key: const ValueKey('book-note-input'),
          controller: input,
          autofocus: true,
          minLines: 2,
          maxLines: 6,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Why not Qb5 first?'),
        ),
      ),
      actions: [
        if (initial != null)
          TextButton(onPressed: () => Navigator.of(context).pop(''), child: const Text('Delete')),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        TextButton(
          key: const ValueKey('book-note-save'),
          onPressed: () => Navigator.of(context).pop(input.text),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  // Not disposed: the dialog's field is still drawn while it closes, after this returns.
  return note;
}

/// The note on the move shown on a reader's board, or a button to write one.
class const BookMoveNote({final String? note, required final VoidCallback onEdit, super.key})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final note = this.note;
    if (note == null) {
      return TextButton.icon(
        key: const ValueKey('book-add-note'),
        icon: const Icon(Icons.edit_note, size: 18),
        label: const Text('Add a note'),
        onPressed: onEdit,
      );
    }
    return InkWell(
      key: const ValueKey('book-note'),
      onTap: onEdit,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            const Icon(Icons.edit_note, size: 18),
            const SizedBox(width: 8),
            Expanded(child: Text(note, maxLines: 3, overflow: TextOverflow.ellipsis)),
          ],
        ),
      ),
    );
  }
}
