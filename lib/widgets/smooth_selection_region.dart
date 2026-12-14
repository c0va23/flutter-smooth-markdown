import 'package:cupertino_ui/cupertino_ui.dart'
    show
        cupertinoDesktopTextSelectionHandleControls,
        cupertinoTextSelectionHandleControls;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart'
    show
        SelectedContent,
        SelectionEdgeUpdateEvent,
        SelectionEvent,
        SelectionHandler,
        SelectionRegistrar,
        SelectionResult,
        TextGranularity;

/// Signature for building the text selection context menu of a
/// [SmoothSelectionRegion].
///
/// Unlike [SelectableRegionContextMenuBuilder], the state passed in is a
/// [SmoothSelectionRegionState], which additionally exposes
/// [SmoothSelectionRegionState.dispatchEvent] and
/// [SmoothSelectionRegionState.registrar] for programmatic control.
typedef SmoothSelectionContextMenuBuilder = Widget Function(
  BuildContext context,
  SmoothSelectionRegionState selectableRegionState,
);

/// Controller for programmatic text selection in a [SmoothSelectionRegion].
///
/// This is the preferred API for callers that need to drive selection from
/// outside the markdown widget. It keeps widget state and [GlobalKey] usage out
/// of application code while preserving the same capabilities exposed by
/// [SmoothSelectionRegionState].
class SmoothSelectionController {
  SmoothSelectionRegionState? _state;

  /// Whether this controller is currently attached to a mounted
  /// [SmoothSelectionRegion].
  bool get isAttached => _state != null;

  /// The attached region state, if any.
  ///
  /// Prefer the controller methods for ordinary selection control. This is
  /// exposed for advanced integrations that need the full state surface.
  SmoothSelectionRegionState? get currentState => _state;

  void _attach(SmoothSelectionRegionState state) {
    _state = state;
  }

  void _detach(SmoothSelectionRegionState state) {
    if (identical(_state, state)) {
      _state = null;
    }
  }

  /// Selects all content in the attached region, showing handles and toolbar
  /// when [cause] is [SelectionChangedCause.toolbar].
  void selectAll(
      [SelectionChangedCause cause = SelectionChangedCause.toolbar]) {
    _state?.selectAll(cause);
  }

  /// Selects the word at [globalPosition].
  void selectWordAt(Offset globalPosition) {
    _state?.selectWordAt(globalPosition);
  }

  /// Selects the paragraph at [globalPosition].
  void selectParagraphAt(Offset globalPosition) {
    _state?.selectParagraphAt(globalPosition);
  }

  /// Clears the current selection.
  void clearSelection() {
    _state?.clearSelection();
  }

  /// The platform-default context menu button items for the current selection.
  List<ContextMenuButtonItem> get contextMenuButtonItems =>
      _state?.contextMenuButtonItems ?? const <ContextMenuButtonItem>[];

  /// The anchors used to position the text selection toolbar.
  TextSelectionToolbarAnchors get contextMenuAnchors =>
      _state?.contextMenuAnchors ??
      const TextSelectionToolbarAnchors(primaryAnchor: Offset.zero);

  /// Dispatches an arbitrary [SelectionEvent] to the attached region's
  /// contained `SelectionContainer`.
  SelectionResult? dispatchEvent(SelectionEvent event) =>
      _state?.dispatchEvent(event);

  /// The [SelectionRegistrar] captured from the attached region.
  SelectionRegistrar? get registrar => _state?.registrar;
}

/// A thin [SelectableRegion] adapter that exposes programmatic selection
/// control.
///
/// The widget keeps Flutter's built-in selection overlay, gestures, shortcuts,
/// handles, magnifier, and toolbar. It adds a stable controller/state surface
/// for selecting all content, selecting a word or paragraph at a press
/// position, and dispatching lower-level [SelectionEvent]s to the underlying
/// `SelectionContainer`.
///
/// Example:
///
/// ```dart
/// final controller = SmoothSelectionController();
///
/// SmoothMarkdown(
///   data: markdownText,
///   selectable: true,
///   selectionController: controller,
/// )
///
/// // Programmatic select-all (shows handles + toolbar):
/// controller.selectAll(SelectionChangedCause.toolbar);
///
/// // Lower-level: dispatch an arbitrary SelectionEvent straight to the
/// // SelectionContainer (fans out to every text selectable). Does not, by
/// // itself, drive the overlay.
/// controller.dispatchEvent(const SelectAllSelectionEvent());
/// ```
class SmoothSelectionRegion extends StatefulWidget {
  /// Creates a [SmoothSelectionRegion].
  ///
  /// Mirrors [SelectionArea.new], but [contextMenuBuilder] receives a
  /// [SmoothSelectionRegionState] instead of a plain [SelectableRegionState].
  const SmoothSelectionRegion({
    required this.child,
    super.key,
    this.focusNode,
    this.selectionControls,
    this.magnifierConfiguration,
    this.onSelectionChanged,
    this.contextMenuBuilder,
    this.controller,
  });

  /// {@macro flutter.widgets.Focus.focusNode}
  final FocusNode? focusNode;

  /// The configuration for the magnifier used with selections in this region.
  final TextMagnifierConfiguration? magnifierConfiguration;

  /// Called when the selected content changes.
  final ValueChanged<SelectedContent?>? onSelectionChanged;

  /// The delegate to build the selection handles and toolbar for mobile devices.
  ///
  /// If it is null, a platform-specific selection control is used.
  final TextSelectionControls? selectionControls;

  /// The child widget this selection region applies to.
  final Widget child;

  /// Custom context menu builder. Receives a [SmoothSelectionRegionState].
  final SmoothSelectionContextMenuBuilder? contextMenuBuilder;

  /// Optional controller for driving selection without a [GlobalKey].
  final SmoothSelectionController? controller;

  @override
  State<SmoothSelectionRegion> createState() => SmoothSelectionRegionState();
}

/// State for [SmoothSelectionRegion].
///
/// Delegates the standard selection APIs ([selectAll], [clearSelection],
/// [contextMenuButtonItems], [contextMenuAnchors]) to the underlying
/// [SelectableRegionState], so they behave identically. On top of that, it
/// captures the inner `SelectionContainer`'s delegate (a
/// [SelectionHandler] + [SelectionRegistrar]) when the child subtree first
/// builds, and exposes:
///
/// * [dispatchEvent] — forward any [SelectionEvent] (e.g. a
///   `SelectAllSelectionEvent` or `ClearSelectionEvent`) to the contained
///   `SelectionContainer`, which fans it out to every text selectable in the
///   subtree. This is the literal `SelectionContainer + SelectAllSelectionEvent`
///   entry point.
/// * [registrar] — the [SelectionRegistrar] that collects the text selectables
///   in the subtree.
/// * [innerRegionState] — the wrapped [SelectableRegionState], for direct
///   access to the full framework API.
class SmoothSelectionRegionState extends State<SmoothSelectionRegion> {
  final GlobalKey<SelectableRegionState> _regionKey =
      GlobalKey<SelectableRegionState>();

  // The SelectionContainer's delegate (implements both SelectionHandler and
  // SelectionRegistrar). Captured from the child subtree's registrar scope.
  SelectionHandler? _containerHandler;
  SelectionRegistrar? _containerRegistrar;

  @override
  void initState() {
    super.initState();
    widget.controller?._attach(this);
  }

  @override
  void didUpdateWidget(SmoothSelectionRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller?._detach(this);
      widget.controller?._attach(this);
    }
  }

  @override
  void dispose() {
    widget.controller?._detach(this);
    // Drop the captured SelectionContainer delegate references so that, if a
    // caller still holds this state after the widget is unmounted, dispatch
    // calls become safe no-ops instead of reaching a detached container.
    _containerHandler = null;
    _containerRegistrar = null;
    super.dispose();
  }

  /// The wrapped [SelectableRegionState]. `null` before first build.
  SelectableRegionState? get innerRegionState => _regionKey.currentState;

  @override
  Widget build(BuildContext context) {
    assert(debugCheckHasMaterialLocalizations(context));
    final selectionControls =
        widget.selectionControls ?? _defaultSelectionControls(context);

    return SelectableRegion(
      key: _regionKey,
      focusNode: widget.focusNode,
      magnifierConfiguration: widget.magnifierConfiguration ??
          TextMagnifier.adaptiveMagnifierConfiguration,
      onSelectionChanged: widget.onSelectionChanged,
      selectionControls: selectionControls,
      contextMenuBuilder: widget.contextMenuBuilder == null
          ? null
          : (BuildContext context, SelectableRegionState state) {
              return widget.contextMenuBuilder!(context, this);
            },
      child: Builder(
        builder: (BuildContext childContext) {
          // SelectionContainer exposes its delegate as the subtree's
          // SelectionRegistrar via SelectionRegistrarScope. Capture both facets.
          final Object? registrar = SelectionContainer.maybeOf(childContext);
          _containerHandler = registrar as SelectionHandler?;
          _containerRegistrar = registrar as SelectionRegistrar?;
          return widget.child;
        },
      ),
    );
  }

  TextSelectionControls _defaultSelectionControls(BuildContext context) {
    return switch (Theme.of(context).platform) {
      TargetPlatform.android ||
      TargetPlatform.fuchsia =>
        materialTextSelectionHandleControls,
      TargetPlatform.linux ||
      TargetPlatform.windows =>
        desktopTextSelectionHandleControls,
      TargetPlatform.iOS => cupertinoTextSelectionHandleControls,
      TargetPlatform.macOS => cupertinoDesktopTextSelectionHandleControls,
    };
  }

  // ─── Programmatic, overlay-driven APIs (delegate to SelectableRegionState) ───

  /// Selects all the content in this region. Shows selection handles and, when
  /// [cause] is [SelectionChangedCause.toolbar], the context toolbar.
  ///
  /// Mirrors [SelectableRegionState.selectAll].
  void selectAll(
      [SelectionChangedCause cause = SelectionChangedCause.toolbar]) {
    innerRegionState?.selectAll(cause);
  }

  /// Selects the content spanning the [granularity] boundary (word or
  /// paragraph) that contains [globalPosition], and shows the selection
  /// handles + context toolbar.
  ///
  /// Shared implementation behind [selectWordAt] and [selectParagraphAt].
  /// SelectableRegionState only exposes [selectAll] as a public overlay-driving
  /// entry point, and once the whole region is selected the granular
  /// `SelectWordSelectionEvent` / `SelectParagraphSelectionEvent` events no
  /// longer narrow it (`SelectWordSelectionEvent` short-circuits because the
  /// press point is "within the current selection"; `SelectParagraphSelectionEvent`
  /// leaves non-pressed paragraphs selected). So this first enters the
  /// selection state via [selectAll] — which creates and shows the overlay —
  /// then narrows the selection by moving both selection edges to
  /// [globalPosition] at [granularity]: the start edge snaps to the boundary
  /// start and the end edge to the boundary end, collapsing the selection to
  /// that single span and clearing the rest. The region rebuilds the
  /// already-visible overlay, repositioning the handles + toolbar.
  ///
  /// [globalPosition] is in global (screen) coordinates — pass the press
  /// position from the gesture that triggered selection (e.g.
  /// `LongPressStartDetails.globalPosition`). Points outside the selectable
  /// text are handled by the framework, so the call is always safe, but they
  /// may clear the temporary select-all state without selecting a span.
  void _selectAt(Offset globalPosition, TextGranularity granularity) {
    // Enter the selection state via the only public overlay-driving path:
    // creates and shows the handles + toolbar.
    innerRegionState?.selectAll(SelectionChangedCause.toolbar);
    // Narrow the selection to the pressed boundary by moving both edges to the
    // press position at the requested granularity (start edge → boundary
    // start, end edge → boundary end), so the selection collapses to that
    // single span and the rest is cleared.
    _containerHandler?.dispatchSelectionEvent(
      SelectionEdgeUpdateEvent.forStart(
        globalPosition: globalPosition,
        granularity: granularity,
      ),
    );
    _containerHandler?.dispatchSelectionEvent(
      SelectionEdgeUpdateEvent.forEnd(
        globalPosition: globalPosition,
        granularity: granularity,
      ),
    );
  }

  /// Selects the word at [globalPosition] and shows the selection handles and
  /// context toolbar — the programmatic equivalent of a native long-press at
  /// that point.
  ///
  /// Prefer this over [selectAll] when entering selection mode anchored on the
  /// user's press position (e.g. a long-press menu's "select text" action).
  /// See [_selectAt] for how the overlay is surfaced while narrowing to a
  /// word.
  void selectWordAt(Offset globalPosition) =>
      _selectAt(globalPosition, TextGranularity.word);

  /// Selects the paragraph containing [globalPosition] and shows the selection
  /// handles and context toolbar.
  ///
  /// Prefer this over [selectAll] when entering selection mode anchored on the
  /// user's press position (e.g. a long-press menu's "select text" action).
  /// See [_selectAt] for how the overlay is surfaced while narrowing to a
  /// paragraph.
  void selectParagraphAt(Offset globalPosition) =>
      _selectAt(globalPosition, TextGranularity.paragraph);

  /// Clears the current selection.
  ///
  /// Mirrors [SelectableRegionState.clearSelection].
  void clearSelection() {
    innerRegionState?.clearSelection();
  }

  /// The [ContextMenuButtonItem]s for the platform-default selection menu.
  ///
  /// Mirrors [SelectableRegionState.contextMenuButtonItems].
  List<ContextMenuButtonItem> get contextMenuButtonItems =>
      innerRegionState?.contextMenuButtonItems ??
      const <ContextMenuButtonItem>[];

  /// The anchors used to position the text selection toolbar.
  ///
  /// Mirrors [SelectableRegionState.contextMenuAnchors].
  TextSelectionToolbarAnchors get contextMenuAnchors =>
      innerRegionState?.contextMenuAnchors ??
      const TextSelectionToolbarAnchors(primaryAnchor: Offset.zero);

  // ─── Lower-level SelectionContainer entry points ───

  /// Dispatch an arbitrary [SelectionEvent] to the contained
  /// [SelectionContainer]'s delegate.
  ///
  /// The container fans the event out to every registered text selectable in
  /// the subtree. For example, to programmatically select everything *without*
  /// driving the overlay:
  ///
  /// ```dart
  /// state.dispatchEvent(const SelectAllSelectionEvent());
  /// ```
  ///
  /// Note: dispatching an event directly does not, by itself, show or hide the
  /// selection handles/toolbar. Use [selectAll] / [clearSelection] when you
  /// need the overlay to react; use [dispatchEvent] when you want raw fan-out
  /// only. Returns the [SelectionResult] reported by the container (or `null`
  /// if the container has not mounted yet).
  SelectionResult? dispatchEvent(SelectionEvent event) =>
      _containerHandler?.dispatchSelectionEvent(event);

  /// The [SelectionRegistrar] that collects the text selectables in the
  /// subtree (the inner [SelectionContainer]'s delegate). `null` before the
  /// child subtree has built.
  SelectionRegistrar? get registrar => _containerRegistrar;
}
