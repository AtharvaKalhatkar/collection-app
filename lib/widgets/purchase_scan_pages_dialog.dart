import 'package:flutter/material.dart';
import '../services/document_scanner.dart';

/// Collect pages of one invoice before sending the ordered set to extraction.
class PurchaseScanPagesDialog extends StatefulWidget {
  final ScannedDocument firstPage;
  final Future<ScannedDocument?> Function() capturePage;

  const PurchaseScanPagesDialog({
    super.key,
    required this.firstPage,
    required this.capturePage,
  });

  @override
  State<PurchaseScanPagesDialog> createState() =>
      _PurchaseScanPagesDialogState();
}

class _PurchaseScanPagesDialogState extends State<PurchaseScanPagesDialog> {
  late final List<ScannedDocument> _pages = [widget.firstPage];
  int _page = 0;
  bool _capturing = false;
  bool _submitted = false;
  String? _error;

  Future<void> _addPage() async {
    if (_capturing || _submitted) return;
    setState(() {
      _capturing = true;
      _error = null;
    });
    try {
      final page = await widget.capturePage();
      if (!mounted) return;
      if (page != null) {
        setState(() {
          _pages.add(page);
          _page = _pages.length - 1;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  void _removePage() {
    if (_capturing || _pages.isEmpty) return;
    setState(() {
      _pages.removeAt(_page);
      if (_page >= _pages.length) {
        _page = _pages.isEmpty ? 0 : _pages.length - 1;
      }
    });
  }

  void _readPages() {
    if (_capturing || _submitted || _pages.isEmpty) return;
    _submitted = true;
    Navigator.pop(context, List<ScannedDocument>.unmodifiable(_pages));
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_capturing,
    child: Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(
        width: 1000,
        height: MediaQuery.sizeOf(context).height * .85,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Review scanned bill',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              const Text(
                'Scan every page of this invoice in order. Read all pages together when finished.',
              ),
              const SizedBox(height: 8),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  IconButton(
                    key: const ValueKey('scan_previous_page'),
                    tooltip: 'Previous page',
                    onPressed: _page > 0 ? () => setState(() => _page--) : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text(
                    _pages.isEmpty
                        ? 'No pages'
                        : 'Page ${_page + 1} of ${_pages.length}',
                    key: const ValueKey('scan_page_count'),
                  ),
                  IconButton(
                    key: const ValueKey('scan_next_preview'),
                    tooltip: 'Next page',
                    onPressed: _page + 1 < _pages.length
                        ? () => setState(() => _page++)
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                  TextButton.icon(
                    key: const ValueKey('scan_remove_page'),
                    onPressed: _capturing || _pages.isEmpty
                        ? null
                        : _removePage,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Remove this page'),
                  ),
                ],
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    '$_error\nYour previous pages are kept. Try scanning this page again.',
                    key: const ValueKey('scan_page_error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              Expanded(
                child: _pages.isEmpty
                    ? const Center(
                        child: Text('No pages yet. Scan a page to continue.'),
                      )
                    : InteractiveViewer(
                        key: ValueKey(_pages[_page]),
                        child: Image.memory(
                          _pages[_page].bytes,
                          fit: BoxFit.contain,
                          errorBuilder: (_, error, stack) => const Center(
                            child: Text(
                              'This page could not be displayed. Remove it and scan again.',
                            ),
                          ),
                        ),
                      ),
              ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: _capturing ? null : () => Navigator.pop(context),
                    child: const Text('Discard'),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('scan_add_page'),
                    onPressed: _capturing ? null : _addPage,
                    icon: _capturing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.scanner_outlined),
                    label: Text(
                      _capturing
                          ? 'Waiting for scanner...'
                          : _pages.isEmpty
                          ? 'Scan a page'
                          : 'Scan next page',
                    ),
                  ),
                  FilledButton(
                    key: const ValueKey('scan_read_all'),
                    onPressed: _capturing || _pages.isEmpty ? null : _readPages,
                    child: Text('Read all pages (${_pages.length})'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
