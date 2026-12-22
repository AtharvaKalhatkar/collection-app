import 'package:flutter/material.dart';

/// Shared second-step confirmation dialog for delete, remove, and reset actions
/// so no destructive button executes on a single accidental tap.
Future<bool> confirmDeleteAction(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Delete',
  String cancelLabel = 'Cancel',
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (dlgCtx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      title: Row(
        children: [
          const Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
          ),
        ],
      ),
      content: Text(message, style: const TextStyle(fontSize: 13.5)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dlgCtx, false),
          child: Text(cancelLabel),
        ),
        FilledButton(
          key: const ValueKey('confirm_delete_ok_btn'),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFDC2626),
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(dlgCtx, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return ok == true;
}
