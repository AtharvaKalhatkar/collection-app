import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

/// Keyboard fallback for every route, including dialogs. Local voucher shortcuts
/// take precedence. Commands reuse the live control's callback (and therefore its
/// validation, permission checks and confirmations), never a second save path.
class DesktopKeyboardWorkspace extends StatefulWidget {
  final Widget child;
  const DesktopKeyboardWorkspace({super.key, required this.child});

  static void showActions(BuildContext context) => context
      .findAncestorStateOfType<_DesktopKeyboardWorkspaceState>()
      ?._openActions();

  @override
  State<DesktopKeyboardWorkspace> createState() =>
      _DesktopKeyboardWorkspaceState();
}

class _DesktopKeyboardWorkspaceState extends State<DesktopKeyboardWorkspace> {
  bool _menuOpen = false;
  final _contentKey = GlobalKey();

  List<_KeyboardCommand> _commands() {
    final result = <_KeyboardCommand>[];
    void visit(Element element, {bool insideTap = false}) {
      if (element is RenderObjectElement) {
        final parentData = element.renderObject.parentData;
        // PageView/ListView retain elements in their keep-alive bucket even
        // though these are not part of the active page's controls.
        if (parentData is SliverMultiBoxAdaptorParentData &&
            parentData.keptAlive) {
          return;
        }
      }
      // An InheritedElement's lookup table includes itself; querying inherited
      // models on it would register a self-dependency. Only inspect consumers.
      if (element is InheritedElement) {
        element.visitChildren((child) => visit(child, insideTap: insideTap));
        return;
      }
      final widget = element.widget;
      if (widget is Offstage && widget.offstage ||
          widget is Visibility && !widget.visible ||
          widget is ExcludeFocus && widget.excluding ||
          widget is TickerMode && !widget.enabled) {
        return;
      }
      void add(String label, VoidCallback? action, {bool field = false}) {
        label = label.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (action == null || label.isEmpty) return;
        // Check only actionable elements: subscribing every layout element to
        // route changes would cause unnecessary rebuilds when a dialog opens.
        if (ModalRoute.of(element)?.isCurrent == false) return;
        result.add(
          _KeyboardCommand(
            label,
            element,
            action,
            field: field,
            detail: _contextLabel(element, label),
          ),
        );
      }

      if (widget is ButtonStyleButton) {
        add(_label(element), widget.onPressed);
        return;
      }
      if (widget is IconButton) {
        add(widget.tooltip ?? _label(element), widget.onPressed);
        return;
      }
      if (widget is TextField) {
        if (widget.enabled != false) {
          final label =
              widget.decoration?.labelText ??
              widget.decoration?.hintText ??
              'Text field';
          add(label, () => _focusControl(element), field: true);
        }
        return;
      }
      if (widget is DropdownButton || widget is DropdownButtonFormField) {
        // Read only nullability without casting a typed callback (e.g.
        // ValueChanged<String?>) to ValueChanged<dynamic>.
        if ((widget as dynamic).onChanged == null) {
          return;
        }
        add(
          _label(element).isEmpty ? 'Choose option' : _label(element),
          () => _focusControl(element),
          field: true,
        );
        return;
      }
      if (widget is PopupMenuButton) {
        final state = element is StatefulElement ? element.state : null;
        if (state is PopupMenuButtonState && widget.enabled) {
          add(widget.tooltip ?? 'More actions', state.showButtonMenu);
        }
        return;
      }
      if (widget is NavigationRail) {
        for (var i = 0; i < widget.destinations.length; i++) {
          final index = i;
          add(
            'Open ${_widgetLabel(widget.destinations[i].label)}',
            widget.onDestinationSelected == null
                ? null
                : () => widget.onDestinationSelected!(index),
          );
        }
        return;
      }
      if (widget is NavigationBar) {
        for (var i = 0; i < widget.destinations.length; i++) {
          final index = i;
          final destination = widget.destinations[i];
          if (destination is NavigationDestination && destination.enabled) {
            add(
              'Open ${destination.label}',
              widget.onDestinationSelected == null
                  ? null
                  : () => widget.onDestinationSelected!(index),
            );
          }
        }
        return;
      }
      if (widget is TabBar) {
        final controller =
            widget.controller ?? DefaultTabController.maybeOf(element);
        for (var i = 0; i < widget.tabs.length; i++) {
          final index = i;
          add(
            'Open ${_widgetLabel(widget.tabs[i])}',
            controller == null
                ? null
                : () {
                    controller.animateTo(index);
                    widget.onTap?.call(index);
                  },
          );
        }
        return;
      }
      if (widget is CheckboxListTile) {
        add(
          _label(element),
          widget.onChanged == null
              ? null
              : () => widget.onChanged!(widget.value != true),
        );
        return;
      }
      if (widget is SwitchListTile) {
        add(
          _label(element),
          widget.onChanged == null
              ? null
              : () => widget.onChanged!(!widget.value),
        );
        return;
      }
      if (widget is Checkbox) {
        add(
          'Toggle ${_nearbyLabel(element)}',
          widget.onChanged == null
              ? null
              : () => widget.onChanged!(widget.value != true),
        );
        return;
      }
      if (widget is Switch) {
        add(
          'Toggle ${_nearbyLabel(element)}',
          widget.onChanged == null
              ? null
              : () => widget.onChanged!(!widget.value),
        );
        return;
      }
      if (widget is FilterChip) {
        add(
          _widgetLabel(widget.label),
          widget.onSelected == null
              ? null
              : () => widget.onSelected!(!widget.selected),
        );
        return;
      }
      if (widget is ChoiceChip) {
        add(
          _widgetLabel(widget.label),
          widget.onSelected == null
              ? null
              : () => widget.onSelected!(!widget.selected),
        );
        return;
      }
      if (widget is ListTile && widget.onTap != null && widget.enabled) {
        add(_label(element), widget.onTap);
        // Still collect trailing controls with their own actions.
      } else if (widget is InkWell && widget.onTap != null && !insideTap) {
        add(_label(element), widget.onTap);
      } else if (widget is GestureDetector &&
          widget.onTap != null &&
          !insideTap) {
        add(_label(element), widget.onTap);
      }
      if (!insideTap &&
          widget is GestureDetector &&
          widget.onDoubleTap != null) {
        add('Open ${_label(element)}', widget.onDoubleTap);
      }
      if (!insideTap && widget is InkWell && widget.onDoubleTap != null) {
        add('Open ${_label(element)}', widget.onDoubleTap);
      }
      element.visitChildren(
        (child) => visit(
          child,
          insideTap:
              insideTap ||
              widget is InkWell ||
              widget is GestureDetector ||
              widget is ListTile,
        ),
      );
    }

    _contentKey.currentContext?.visitChildElements(visit);
    final seen = <String>{};
    return result
        .where(
          (command) =>
              seen.add('${command.label}:${identityHashCode(command.action)}'),
        )
        .toList();
  }

  static String _widgetLabel(Widget widget) {
    if (widget is Text) {
      return widget.data ?? widget.textSpan?.toPlainText() ?? '';
    }
    if (widget is Tab) {
      return widget.text ?? _widgetLabel(widget.child ?? const SizedBox());
    }
    if (widget is Tooltip) return widget.message ?? '';
    return '';
  }

  static String _label(Element element) {
    final parts = <String>[];
    final icons = <String>[];
    void visit(Element child) {
      final widget = child.widget;
      final text = _widgetLabel(widget);
      if (text.isNotEmpty) {
        parts.add(text);
        return;
      }
      if (widget is InputDecorator) {
        final text = widget.decoration.labelText ?? widget.decoration.hintText;
        if (text != null) parts.add(text);
      }
      if (widget is Icon) {
        final name = widget.semanticLabel ?? _iconLabel(widget.icon);
        if (name.isNotEmpty) icons.add(name);
      }
      if (parts.join(' ').length < 180) child.visitChildren(visit);
    }

    visit(element);
    return parts.isEmpty ? icons.join(' ') : parts.join(' ');
  }

  static String _iconLabel(IconData? icon) => switch (icon) {
    Icons.edit || Icons.edit_outlined || Icons.edit_rounded => 'Edit',
    Icons.delete || Icons.delete_outline || Icons.delete_forever => 'Delete',
    Icons.close || Icons.close_rounded => 'Close',
    Icons.add || Icons.add_circle_outline => 'Add',
    Icons.print || Icons.print_outlined => 'Print',
    Icons.search || Icons.search_rounded => 'Search',
    Icons.refresh || Icons.refresh_rounded => 'Refresh',
    Icons.more_vert || Icons.more_horiz => 'More actions',
    Icons.arrow_back || Icons.arrow_back_ios || Icons.chevron_left => 'Back',
    Icons.chevron_right || Icons.arrow_forward => 'Next',
    Icons.save || Icons.save_outlined => 'Save',
    _ => '',
  };

  static String _nearbyLabel(Element element) {
    var label = _label(element);
    if (label.isNotEmpty) return label;
    var levels = 0;
    element.visitAncestorElements((parent) {
      label = _label(parent);
      return label.isEmpty && ++levels < 4;
    });
    return label.isEmpty ? 'selection' : label;
  }

  static String _contextLabel(Element element, String label) {
    var detail = '';
    var levels = 0;
    element.visitAncestorElements((parent) {
      if (++levels > 8) return false;
      if (parent.widget is Row ||
          parent.widget is ListTile ||
          parent.widget is Card) {
        final text = _label(parent).replaceAll(RegExp(r'\s+'), ' ').trim();
        if (text != label && text.length > label.length && text.length <= 180) {
          detail = text;
          return false;
        }
      }
      return true;
    });
    return detail;
  }

  static void _focusControl(Element element) {
    FocusNode? node;
    FocusNode? fallback;
    void visit(Element child) {
      if (node != null) return;
      if (child.widget case EditableText(:final focusNode)) {
        node = focusNode;
        return;
      }
      if (child.widget case Focus(:final focusNode?)) {
        if (focusNode.canRequestFocus && !focusNode.skipTraversal) {
          fallback ??= focusNode;
        }
      }
      if (fallback == null && child is! InheritedElement) {
        final candidate = Focus.maybeOf(child);
        if (candidate != null &&
            candidate.canRequestFocus &&
            !candidate.skipTraversal) {
          var withinControl = candidate.context == element;
          candidate.context?.visitAncestorElements((ancestor) {
            if (ancestor == element) withinControl = true;
            return !withinControl;
          });
          if (withinControl) fallback = candidate;
        }
      }
      child.visitChildren(visit);
    }

    visit(element);
    (node ?? fallback)?.requestFocus();
    Scrollable.ensureVisible(
      element,
      duration: const Duration(milliseconds: 120),
    );
  }

  Future<void> _openActions({
    String query = '',
    bool help = false,
    List<_KeyboardCommand>? commands,
  }) async {
    if (_menuOpen) return;
    final available = commands ?? _commands();
    final routeContext = available.isEmpty
        ? FocusManager.instance.primaryFocus?.context
        : available.first.element;
    if (routeContext == null ||
        !routeContext.mounted ||
        Navigator.maybeOf(routeContext) == null) {
      return;
    }
    _menuOpen = true;
    final previousFocus = FocusManager.instance.primaryFocus;
    try {
      final selected = await showDialog<_KeyboardCommand>(
        context: routeContext,
        builder: (_) =>
            _CommandPalette(commands: available, query: query, help: help),
      );
      // Restore the original focus before invoking; a new dialog may then take it.
      if (previousFocus?.context?.mounted == true) {
        previousFocus?.requestFocus();
      }
      if (selected != null &&
          selected.element.mounted &&
          ModalRoute.of(selected.element)?.isCurrent != false) {
        // Resolve against current controls, since busy/permission state may have
        // changed while the command menu was open.
        final live = _commands().where(
          (c) =>
              c.element == selected.element &&
              c.label == selected.label &&
              c.detail == selected.detail,
        );
        if (live.isNotEmpty) live.first.action();
      }
    } finally {
      _menuOpen = false;
    }
  }

  void _shortcut(RegExp pattern, String query, {bool field = false}) {
    final matches = _commands()
        .where(
          (c) => c.field == field && pattern.hasMatch(c.label.toLowerCase()),
        )
        .toList();
    if (matches.length == 1) {
      matches.single.action();
    } else {
      _openActions(
        query: matches.isEmpty ? query : '',
        commands: matches.isEmpty ? null : matches,
      );
    }
  }

  void _back() {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) return;
    final route = ModalRoute.of(focusContext);
    if (route == null || !route.isCurrent) return;
    // maybePop honours PopScope/Form safeguards and nested navigation. Never
    // close the application just because Escape was pressed at its root.
    if (route.canPop || route.willHandlePopInternally) {
      Navigator.of(focusContext).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(
        LogicalKeyboardKey.keyK,
        control: true,
        includeRepeats: false,
      ): _openActions,
      const SingleActivator(
        LogicalKeyboardKey.keyK,
        meta: true,
        includeRepeats: false,
      ): _openActions,
      const SingleActivator(LogicalKeyboardKey.f1, includeRepeats: false): () =>
          _openActions(help: true),
      const SingleActivator(
        LogicalKeyboardKey.keyF,
        control: true,
        includeRepeats: false,
      ): () =>
          _shortcut(RegExp(r'search|filter|find'), 'search', field: true),
      const SingleActivator(
        LogicalKeyboardKey.keyS,
        control: true,
        includeRepeats: false,
      ): () =>
          _shortcut(RegExp(r'\bsave\b|\baccept\b'), 'save'),
      const SingleActivator(
        LogicalKeyboardKey.keyP,
        control: true,
        includeRepeats: false,
      ): () =>
          _shortcut(RegExp(r'\bprint\b|\bpreview\b'), 'print'),
      const SingleActivator(
        LogicalKeyboardKey.keyN,
        control: true,
        includeRepeats: false,
      ): () =>
          _shortcut(RegExp(r'^(new |add |create )'), 'new'),
      const SingleActivator(
        LogicalKeyboardKey.keyE,
        control: true,
        includeRepeats: false,
      ): () =>
          _shortcut(RegExp(r'\bexport\b'), 'export'),
      const _OutsideTextActivator(LogicalKeyboardKey.keyP): () =>
          _shortcut(RegExp(r'\bprint\b|\bpreview\b'), 'print'),
      const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false):
          _back,
    },
    child: Focus(
      autofocus: true,
      child: KeyedSubtree(key: _contentKey, child: widget.child),
    ),
  );
}

class _OutsideTextActivator extends SingleActivator {
  const _OutsideTextActivator(super.trigger) : super(includeRepeats: false);
  @override
  bool accepts(KeyEvent event, HardwareKeyboard state) {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context?.widget is EditableText ||
        context?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return false;
    }
    return super.accepts(event, state);
  }
}

/// A keyboard-accessible discard prompt shared by embedded voucher workflows.
Future<bool> confirmKeyboardDiscard(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Leave this entry?'),
        content: const Text(
          'Unsaved changes will be discarded. Stay here to finish or save the entry.',
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard changes'),
          ),
        ],
      ),
    ) ??
    false;

class _KeyboardCommand {
  final String label;
  final Element element;
  final VoidCallback action;
  final bool field;
  final String detail;
  const _KeyboardCommand(
    this.label,
    this.element,
    this.action, {
    this.field = false,
    this.detail = '',
  });
}

class _CommandPalette extends StatefulWidget {
  final List<_KeyboardCommand> commands;
  final String query;
  final bool help;
  const _CommandPalette({
    required this.commands,
    required this.query,
    required this.help,
  });
  @override
  State<_CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<_CommandPalette> {
  late final _query = TextEditingController(text: widget.query);
  final _scroll = ScrollController();
  int _selected = 0;
  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<_KeyboardCommand> get _matches {
    final words = _query.text.toLowerCase().trim().split(RegExp(r'\s+'));
    return widget.commands
        .where(
          (c) => words.every('${c.label} ${c.detail}'.toLowerCase().contains),
        )
        .toList();
  }

  void _move(int delta) {
    final matches = _matches;
    if (matches.isEmpty) return;
    setState(() => _selected = (_selected + delta) % matches.length);
    if (_scroll.hasClients) {
      _scroll.jumpTo(
        (_selected * 52.0).clamp(0.0, _scroll.position.maxScrollExtent),
      );
    }
  }

  void _accept() {
    final matches = _matches;
    if (matches.isNotEmpty) {
      Navigator.pop(context, matches[_selected.clamp(0, matches.length - 1)]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final matches = _matches;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(
          LogicalKeyboardKey.escape,
          includeRepeats: false,
        ): () =>
            Navigator.pop(context),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
        const SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
            _accept,
        const SingleActivator(
          LogicalKeyboardKey.numpadEnter,
          includeRepeats: false,
        ): _accept,
      },
      child: Dialog(
        child: SizedBox(
          width: 640,
          height: 560,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.help
                            ? 'Keyboard shortcuts & actions'
                            : 'Actions on this screen',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close (Esc)',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              if (widget.help)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: Text(
                    'Ctrl+K  All actions   •   Ctrl+F  Search   •   Ctrl+S  Save\n'
                    'Ctrl+P / P  Print   •   Ctrl+N  New   •   Ctrl+E  Export\n'
                    'Tab / Shift+Tab  Next / previous control   •   Enter / Space  Activate\n'
                    'Arrow keys  Navigate lists   •   Esc  Close / back one step\n'
                    'P works outside text fields. Multiple matching actions show a choice.',
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: TextField(
                  autofocus: true,
                  controller: _query,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Type an action or field name…',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() => _selected = 0),
                  onSubmitted: (_) => _accept(),
                ),
              ),
              Expanded(
                child: matches.isEmpty
                    ? const Center(
                        child: Text(
                          'No enabled action matches on this screen.',
                        ),
                      )
                    : ListView.builder(
                        controller: _scroll,
                        itemExtent: 52,
                        itemCount: matches.length,
                        itemBuilder: (context, index) => ListTile(
                          selected: index == _selected,
                          selectedTileColor: Theme.of(
                            context,
                          ).colorScheme.primaryContainer,
                          leading: Icon(
                            matches[index].field
                                ? Icons.input
                                : Icons.bolt_outlined,
                          ),
                          title: Text(
                            '${matches[index].field ? 'Go to: ' : ''}${matches[index].label}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: matches[index].detail.isEmpty
                              ? null
                              : Text(
                                  matches[index].detail,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                          onTap: () => Navigator.pop(context, matches[index]),
                        ),
                      ),
              ),
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  '↑ ↓ Choose   •   Enter Run   •   Esc Back',
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
