// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'annotation_layer.dart';
import 'frame_probe.dart';
import 'reader_controller.dart';
import 'reader_geometry.dart';
import 'shape_painter.dart';
import 'stamp_painter.dart';
import 'text_box_painter.dart';
import 'text_selection.dart';

/// Width of each edge tap zone, as a fraction of the view width.
const tapZoneFraction = 0.2;

/// Pointer kinds that may pan and zoom. Stylus pointers never reach the
/// pan/zoom recognizers, so the pen can write without moving the page
/// (ADR-0006, AGENTS.md §7).
const panZoomDevices = {
  PointerDeviceKind.touch,
  PointerDeviceKind.mouse,
  PointerDeviceKind.trackpad,
};

/// What an annotation tool does with the pointers it takes on the page
/// (`docs/plan/05-ux-design.md` §7). Positions are local to the view.
///
/// A stylus is always taken while [accepts] says so, and never pans. A
/// finger or a mouse is taken alone: a second finger cancels the input and
/// the gesture becomes a pinch.
///
/// [PageSample.pressure] is the stylus pressure from 0 to 1, or null for
/// a finger or a mouse; [PageSample.time] is the event's time stamp.
abstract interface class PageInput {
  bool accepts(PointerDeviceKind kind);
  void start(PageSample sample, PointerDeviceKind kind);
  void update(PageSample sample);
  void end();
  void cancel();
}

/// A [PageInput] with something on the page to take hold of, as the box of
/// a selection: it takes a press there whatever tool is active, from a
/// finger too, which elsewhere pans.
abstract interface class GrabbingInput implements PageInput {
  /// Whether a press of [kind] at [position] takes hold of it.
  bool grabs(Offset position, PointerDeviceKind kind);

  /// Another input took a press: what could be held goes.
  void letGo();
}

/// A [PageInput] whose press can turn out to move the page, as the select
/// tool's drag does. The view then moves the page itself: a stylus never
/// reaches the pan and zoom recognizers.
abstract interface class PanningInput implements PageInput {
  /// Whether the press under way moves the page.
  bool get panning;
}

typedef PageSample = ({Offset position, double? pressure, Duration time});

/// [event] as a [PageSample]: the pressure of a stylus mapped to 0..1
/// from the range its digitizer reports.
PageSample pageSample(PointerEvent event) {
  final stylus =
      event.kind == PointerDeviceKind.stylus ||
      event.kind == PointerDeviceKind.invertedStylus;
  double? pressure;
  if (stylus) {
    final range = event.pressureMax - event.pressureMin;
    pressure = range > 0
        ? ((event.pressure - event.pressureMin) / range).clamp(0.0, 1.0)
        : event.pressure.clamp(0.0, 1.0);
  }
  return (
    position: event.localPosition,
    pressure: pressure,
    time: event.timeStamp,
  );
}

/// The pointer kind a [PageInput] sees for [event]: a stylus pressed with
/// its side button (`kPrimaryStylusButton`) counts as the eraser end
/// (`invertedStylus`), so both erase whatever tool is chosen (FR-INK-006,
/// FR-INK-007).
PointerDeviceKind inputKind(PointerEvent event) =>
    event.kind == PointerDeviceKind.stylus &&
        event.buttons & kPrimaryStylusButton != 0
    ? PointerDeviceKind.invertedStylus
    : event.kind;

/// The reader (FR-VIEW-001..004, FR-VIEW-017..019): pinch zoom, drag and
/// fling (or, in paged layouts, swipes and edge taps that turn pages),
/// double-tap smart zoom and mouse-wheel scrolling, painted from previews
/// and tiles held by [controller].
class ReaderView extends StatefulWidget {
  const ReaderView({
    super.key,
    required this.controller,
    this.probe,
    this.onLink,
    this.selection,
    this.onTap,
    this.colorFilter,
    this.sheetColor = const Color(0xFFFFFFFF),
    this.input,
    this.draftColor,
    this.onAnnotationTap,
    this.claimsTap,
    this.onLongPress,
  });

  final ReaderController controller;

  /// Called with the target of a tapped link (FR-VIEW-010).
  final void Function(LinkTarget target)? onLink;

  /// Text selection (FR-TEXT-004); none when null.
  final TextSelectionController? selection;

  /// Called for a tap away from links, edge zones and the selection.
  final VoidCallback? onTap;

  /// Tints rendered pages (FR-VIEW-005, FR-VIEW-016); none when null.
  final ColorFilter? colorFilter;

  /// Colour of a page sheet while its images load.
  final Color sheetColor;

  /// Records frame timings of each interaction (profile builds).
  final FrameProbe? probe;

  /// The active annotation tool's input; none when null.
  final PageInput? input;

  /// The colour of [HighlightLayer.draft].
  final Color? draftColor;

  /// Called first for a tap; returns true when an annotation took it (its
  /// menu opened), so the tap does nothing else (FR-MARK-005).
  final Future<bool> Function(Offset position)? onAnnotationTap;

  /// Whether a tap at a position goes to [onAnnotationTap] even in an edge
  /// zone, so it does not turn the page: there is an annotation there, or
  /// the active tool takes the tap (#303).
  final bool Function(Offset position)? claimsTap;

  /// A finger's long press at a position, once it is known whether it
  /// selected text there.
  final void Function(Offset position, {required bool onText})? onLongPress;

  @override
  State<ReaderView> createState() => _ReaderViewState();
}

class _ReaderViewState extends State<ReaderView>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker = createTicker(_onTick);

  /// Page turns and settling in paged layouts.
  late final AnimationController _turn =
      AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 220),
        )
        ..addListener(_onTurnTick)
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed) {
            widget.probe?.stop(_controller);
          }
        });
  ViewState? _turnFrom;
  ViewState? _turnTo;
  int _startSpread = 0;
  Simulation? _flingX;
  Simulation? _flingY;
  Offset _flingOrigin = Offset.zero;

  double _startZoom = 1;
  Offset _focalDocument = Offset.zero;
  Offset _lastFocal = Offset.zero;
  int _pointers = 0;
  Offset? _doubleTapAt;

  /// The finger or mouse pointer that may become an edge tap, where it went
  /// down and when; cleared when it moves, a second pointer arrives, or it
  /// is held too long.
  int? _edgePointer;
  Offset _edgeDownAt = Offset.zero;
  Duration _edgeDownTime = Duration.zero;

  ReaderController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    final state = binding.lifecycleState;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _controller.trimMemory(keepVisible: false);
    }
  }

  @override
  void didHaveMemoryPressure() => _controller.trimMemory();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden) {
      _controller.trimMemory(keepVisible: false);
    } else if (state == AppLifecycleState.resumed) {
      _controller.resumeRendering();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _turn.dispose();
    super.dispose();
  }

  /// Which selection handle a one-finger drag moves, if any.
  bool? _draggingStartHandle;

  /// The pointer the annotation input has, and the touches down now.
  int? _inputPointer;
  PointerDeviceKind? _inputKind;
  final _touches = <int>{};

  /// Where the input's pointer was when the page last followed it (see
  /// [PanningInput]), and how fast it goes.
  Offset _panFrom = Offset.zero;
  bool _inputPanned = false;
  VelocityTracker? _panVelocity;

  /// The pan/zoom recognizer is tracking the input's finger: it must not
  /// pan or fling until a second finger makes it a pinch.
  bool _inputGesture = false;

  /// A long press is selecting text.
  bool _selectingText = false;

  /// Where the last finger went down, so a one-finger drag counts from
  /// there (#175).
  Offset? _touchDown;

  void _onInputDown(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.touch) {
      _touches.add(event.pointer);
      _touchDown = event.localPosition;
    }
    final input = widget.input;
    if (_inputPointer != null) {
      // A second finger: the gesture is a pinch, not a markup.
      if (event.kind == PointerDeviceKind.touch &&
          _inputKind == PointerDeviceKind.touch) {
        _inputPointer = null;
        input?.cancel();
      }
      return;
    }
    final kind = inputKind(event);
    if (input == null) return;
    final grabbed =
        input is GrabbingInput && input.grabs(event.localPosition, kind);
    if (!grabbed && !input.accepts(kind)) return;
    if (kind == PointerDeviceKind.touch && _touches.length > 1) return;
    _inputPointer = event.pointer;
    _inputKind = kind;
    _ticker.stop();
    _panFrom = event.localPosition;
    _inputPanned = false;
    _panVelocity = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.localPosition);
    widget.probe?.start(what: 'stroke');
    input.start(pageSample(event), kind);
  }

  void _onInputMove(PointerMoveEvent event) {
    if (event.pointer == _inputPointer) {
      final watch = widget.probe == null ? null : (Stopwatch()..start());
      widget.input?.update(pageSample(event));
      if (watch != null) widget.probe?.input(watch.elapsed);
      _panWithInput(event);
    }
  }

  /// Moves the page with a [PanningInput]'s pointer. As with a finger, the
  /// drag counts from where the pointer went down (#175).
  void _panWithInput(PointerMoveEvent event) {
    _panVelocity?.addPosition(event.timeStamp, event.localPosition);
    final input = widget.input;
    if (input is! PanningInput || !input.panning) return;
    if (!_inputPanned) {
      _inputPanned = true;
      _turn.stop();
      _startSpread = _controller.currentSpread;
    }
    _controller.panBy(event.localPosition - _panFrom);
    _panFrom = event.localPosition;
  }

  void _onInputUp(PointerEvent event, {required bool cancelled}) {
    _touches.remove(event.pointer);
    if (_touches.isEmpty) _touchDown = null;
    // The pinch ends with the last finger. The scale recognizer reports
    // the end when the first finger lifts, with one still down, and not
    // again when that one lifts, so its end alone would leave ink tiles
    // waiting for a pinch that is over.
    if (_touches.isEmpty) _controller.pinching = false;
    if (event.pointer != _inputPointer) return;
    _inputPointer = null;
    if (cancelled) {
      widget.input?.cancel();
    } else {
      widget.input?.end();
    }
    if (_inputPanned) {
      _inputPanned = false;
      final velocity = _panVelocity?.getVelocity() ?? Velocity.zero;
      _endPan(
        cancelled
            ? Offset.zero
            : velocity.clampMagnitude(0, kMaxFlingVelocity).pixelsPerSecond,
      );
    } else {
      widget.probe?.stop(_controller);
    }
  }

  /// The selection handle within reach of [point]: true for the start one.
  bool? _handleAt(Offset point) {
    final handles = widget.selection?.handles();
    if (handles == null) return null;
    final (start, end) = handles;
    const reach = 32.0;
    final toStart = (point - start).distance, toEnd = (point - end).distance;
    if (toStart > reach && toEnd > reach) return null;
    return toStart <= toEnd;
  }

  void _onScaleStart(ScaleStartDetails details) {
    _inputGesture = _inputPointer != null && details.pointerCount == 1;
    if (_inputGesture) return;
    final handle = details.pointerCount == 1
        ? _handleAt(details.localFocalPoint)
        : null;
    _draggingStartHandle = handle;
    if (handle != null) {
      widget.selection?.beginHandleDrag(start: handle);
      return;
    }
    _ticker.stop();
    _turn.stop();
    _startSpread = _controller.currentSpread;
    widget.probe?.start();
    _startZoom = _controller.zoom;
    _focalDocument = _controller.toDocument(details.localFocalPoint);
    // The recognizer starts a drag only once the finger has moved past the
    // pan slop; counted from there, the page would lag the finger by that
    // distance (20 to 100 px measured on the tablet) for the whole drag,
    // and panning feels heavy (#175). A one-finger drag counts from where
    // the finger went down, so the first update catches up with it.
    _lastFocal =
        details.pointerCount == 1 && details.kind == PointerDeviceKind.touch
        ? _touchDown ?? details.localFocalPoint
        : details.localFocalPoint;
    _pointers = details.pointerCount;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (_inputGesture) {
      if (details.pointerCount < 2 || _inputPointer != null) return;
      // A second finger cancelled the markup: pinch from here.
      _inputGesture = false;
      _ticker.stop();
      _turn.stop();
      _startSpread = _controller.currentSpread;
      _pointers = 0;
    }
    final handle = _draggingStartHandle;
    if (handle != null) {
      widget.selection?.moveHandle(
        start: handle,
        screenPoint: details.localFocalPoint,
      );
      return;
    }
    if (details.pointerCount != _pointers) {
      // A finger was added or lifted: restart from here without a jump.
      _pointers = details.pointerCount;
      _startZoom = _controller.zoom / details.scale;
      _focalDocument = _controller.toDocument(details.localFocalPoint);
      _lastFocal = details.localFocalPoint;
    }
    if (details.pointerCount >= 2) {
      _controller.pinching = true;
      _controller.zoomAround(
        _startZoom * details.scale,
        _focalDocument,
        details.localFocalPoint,
      );
    } else {
      _controller.panBy(details.localFocalPoint - _lastFocal);
    }
    _lastFocal = details.localFocalPoint;
  }

  void _onScaleEnd(ScaleEndDetails details) {
    if (_inputGesture) {
      if (details.pointerCount == 0) _inputGesture = false;
      return;
    }
    if (_draggingStartHandle != null) {
      _draggingStartHandle = null;
      widget.selection?.endDrag();
      return;
    }
    // The recognizer also ends the gesture when a finger is added or lifted;
    // only the last finger lifting ends the interaction.
    if (details.pointerCount > 0) return;
    _controller.pinching = false;
    _endPan(_pointers <= 1 ? details.velocity.pixelsPerSecond : Offset.zero);
  }

  /// Ends a pan that let the page go at [velocity]: paged layouts settle on
  /// a spread, the others fling.
  void _endPan(Offset velocity) {
    if (_controller.layout?.paged ?? false) {
      final target = _controller.settle(
        startSpread: _startSpread,
        velocity: velocity,
      );
      if (target != null) {
        _animateTo(target); // The probe stops when the animation ends.
      } else {
        widget.probe?.stop(_controller);
      }
    } else if (velocity.distance > 50) {
      _flingOrigin = Offset.zero;
      _flingX = ClampingScrollSimulation(position: 0, velocity: velocity.dx);
      _flingY = ClampingScrollSimulation(position: 0, velocity: velocity.dy);
      _ticker.start();
    } else {
      widget.probe?.stop(_controller);
    }
  }

  void _onTick(Duration elapsed) {
    final t = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final position = Offset(_flingX!.x(t), _flingY!.x(t));
    _controller.panBy(position - _flingOrigin);
    _flingOrigin = position;
    if (_flingX!.isDone(t) && _flingY!.isDone(t)) {
      _ticker.stop();
      widget.probe?.stop(_controller);
    }
  }

  void _animateTo(ViewState target) {
    _ticker.stop();
    _turnFrom = (
      zoom: _controller.zoom,
      offset: _controller.offset,
      atFit: _controller.atFit,
    );
    _turnTo = target;
    _turn.forward(from: 0);
  }

  void _onTurnTick() {
    final from = _turnFrom, to = _turnTo;
    if (from == null || to == null) return;
    final t = Curves.easeOutCubic.transform(_turn.value);
    _controller.setView((
      zoom: from.zoom + (to.zoom - from.zoom) * t,
      offset: Offset.lerp(from.offset, to.offset, t)!,
      atFit: _turn.value == 1 ? to.atFit : from.atFit,
    ));
  }

  Future<void> _onLongPress(
    TextSelectionController selecting,
    Offset position,
  ) async {
    final onText = await selecting.selectWordAt(position);
    if (mounted) widget.onLongPress?.call(position, onText: onText);
  }

  /// Which edge tap zone [position] is in, in paged layouts with tap zones
  /// on (FR-VIEW-017): true for the left edge, false for the right, null
  /// elsewhere, and where [ReaderView.claimsTap] takes the tap (#303).
  bool? _edgeAt(Offset position, Size size) {
    if (!_controller.options.tapZones ||
        !(_controller.layout?.paged ?? false) ||
        (widget.claimsTap?.call(position) ?? false)) {
      return null;
    }
    final zone = size.width * tapZoneFraction;
    if (position.dx < zone) return true;
    if (position.dx > size.width - zone) return false;
    return null;
  }

  /// Turns one page towards the left or right edge. A tap during a turn
  /// animation continues from where that turn was going, so quick taps
  /// each turn one page.
  void _turnTowards({required bool left}) {
    final pending = _turn.isAnimating ? _turnTo : null;
    _turn.stop();
    if (pending != null) _controller.setView(pending);
    final target = _controller.turn(towardsLeft: left);
    if (target != null) _animateTo(target);
  }

  // Edge taps turn the page as soon as the finger lifts (FR-VIEW-017).
  // Going through the tap recognizer would wait for the double-tap timeout,
  // which edge taps never need: two quick edge taps simply turn two pages,
  // one per tap, and never zoom.
  void _onEdgePointerDown(PointerDownEvent event, Size size) {
    if (_edgePointer != null || !panZoomDevices.contains(event.kind)) {
      _edgePointer = null;
      return;
    }
    if (_edgeAt(event.localPosition, size) == null) return;
    _edgePointer = event.pointer;
    _edgeDownAt = event.localPosition;
    _edgeDownTime = event.timeStamp;
  }

  void _onEdgePointerMove(PointerMoveEvent event) {
    if (event.pointer == _edgePointer &&
        (event.localPosition - _edgeDownAt).distance > kTouchSlop) {
      _edgePointer = null;
    }
  }

  void _onEdgePointerUp(PointerUpEvent event, Size size) {
    if (event.pointer != _edgePointer) return;
    _edgePointer = null;
    if (event.timeStamp - _edgeDownTime > kLongPressTimeout) return;
    // A tap with text selected only clears the selection (see _onTapUp).
    if (widget.selection?.hasSelection ?? false) return;
    final left = _edgeAt(event.localPosition, size);
    if (left != null) {
      _ticker.stop();
      _turnTowards(left: left);
    }
  }

  Future<void> _onTapUp(TapUpDetails details, Size size) async {
    // A tap outside the text first clears the selection.
    final selection = widget.selection;
    if (selection != null && selection.hasSelection) {
      selection.clear();
      return;
    }
    // Edge taps already turned the page on pointer up.
    if (_edgeAt(details.localPosition, size) != null) return;
    if (widget.onAnnotationTap case final onAnnotationTap?) {
      if (await onAnnotationTap(details.localPosition)) return;
      if (!mounted) return;
    }
    final onLink = widget.onLink;
    final target = onLink == null
        ? null
        : await _controller.linkAt(details.localPosition);
    if (!mounted) return;
    if (target != null) {
      onLink!(target);
    } else {
      widget.onTap?.call();
    }
  }

  void _onDoubleTap(Size size) {
    final at = _doubleTapAt ?? size.center(Offset.zero);
    // On an edge each tap already turned a page on pointer up (recognizers
    // run after the Listener), so leave that turn animating; edge taps never
    // zoom.
    if (_edgeAt(at, size) != null) return;
    _ticker.stop();
    _turn.stop();
    _controller.smartZoom(at);
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    _ticker.stop();
    final layout = _controller.layout;
    final delta = event.scrollDelta;
    if (layout != null &&
        layout.paged &&
        (_controller.atFit || _controller.zoom <= 1.05)) {
      // One page per wheel step; steps during the turn animation are ignored.
      final step = delta.dy.abs() >= delta.dx.abs() ? delta.dy : delta.dx;
      if (step == 0 || _turn.isAnimating) return;
      final target = _controller.turnPage(forward: step > 0);
      if (target != null) _animateTo(target);
      return;
    }
    _turn.stop();
    if (layout is StripLayout && delta.dx == 0) {
      // A vertical wheel scrolls a horizontal strip sideways.
      _controller.panBy(Offset(-delta.dy, 0));
    } else {
      _controller.panBy(-delta);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final ratio = MediaQuery.devicePixelRatioOf(context);
        // Layout only changes numbers in the controller; it never rebuilds.
        if (_turn.isAnimating &&
            (size != _controller.viewSize ||
                ratio != _controller.devicePixelRatio)) {
          _turn.stop();
        }
        _controller
          ..resize(size, ratio)
          ..annotationTint = AnnotationTint.forPage(widget.sheetColor);
        final selecting =
            (widget.input?.accepts(PointerDeviceKind.touch) ?? false)
            ? null
            : widget.selection;
        return Listener(
          onPointerSignal: _onPointerSignal,
          onPointerDown: (event) {
            _onInputDown(event);
            _onEdgePointerDown(event, size);
          },
          onPointerMove: (event) {
            _onInputMove(event);
            _onEdgePointerMove(event);
          },
          onPointerUp: (event) {
            _onInputUp(event, cancelled: false);
            _onEdgePointerUp(event, size);
          },
          onPointerCancel: (event) {
            _onInputUp(event, cancelled: true);
            _edgePointer = null;
          },
          child: GestureDetector(
            supportedDevices: panZoomDevices,
            onScaleStart: _onScaleStart,
            onScaleUpdate: _onScaleUpdate,
            onScaleEnd: _onScaleEnd,
            onTapUp: (details) => _onTapUp(details, size),
            onDoubleTapDown: (details) => _doubleTapAt = details.localPosition,
            onDoubleTap: () => _onDoubleTap(size),
            // A finger that marks text must not start a selection.
            onLongPressStart: selecting == null
                ? null
                : (details) {
                    // Nor may one that holds a selected annotation.
                    if (_inputPointer != null) return;
                    _selectingText = true;
                    _ticker.stop();
                    _turn.stop();
                    unawaited(_onLongPress(selecting, details.localPosition));
                  },
            onLongPressMoveUpdate: selecting == null
                ? null
                : (details) {
                    if (!_selectingText) return;
                    unawaited(selecting.extendTo(details.localPosition));
                  },
            onLongPressEnd: selecting == null
                ? null
                : (_) {
                    if (_selectingText) selecting.endDrag();
                    _selectingText = false;
                  },
            child: Stack(
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    size: size,
                    painter: ReaderPainter(
                      _controller,
                      // Behind the page (UX §5): the deepest surface in the dark theme,
                      // a soft grey in the light one.
                      background:
                          Theme.of(context).brightness == Brightness.dark
                          ? colors.surfaceContainerLowest
                          : colors.surfaceContainerHigh,
                      probe: widget.probe,
                      selection: widget.selection,
                      highlightColors: {
                        HighlightLayer.searchHits: const Color(0x66FFD54F),
                        HighlightLayer.currentHit: const Color(0x99FF9800),
                        HighlightLayer.selection: colors.primary.withValues(
                          alpha: 0.3,
                        ),
                        HighlightLayer.draft: ?widget.draftColor,
                      },
                      handleColor: colors.primary,
                      colorFilter: widget.colorFilter,
                      sheetColor: widget.sheetColor,
                    ),
                  ),
                ),
                // The stroke being drawn repaints alone (ADR-0006).
                RepaintBoundary(
                  child: CustomPaint(
                    size: size,
                    painter: LiveStrokePainter(
                      _controller,
                      accent: colors.primary,
                    ),
                  ),
                ),
                if (widget.selection case final selection?)
                  SelectionMagnifier(selection: selection, viewSize: size),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// How many times ink was drawn as vectors because no image could stand
/// in for missing tiles; for tests.
@visibleForTesting
int debugInkVectorPasses = 0;

/// Paints the visible pages: a white sheet, the preview, then the tiles of
/// the current zoom bucket on top.
class ReaderPainter extends CustomPainter {
  ReaderPainter(
    this.controller, {
    required this.background,
    this.probe,
    this.selection,
    this.highlightColors = const {},
    this.handleColor = const Color(0xFF3F51B5),
    this.colorFilter,
    this.sheetColor = const Color(0xFFFFFFFF),
  }) : super(repaint: controller.repaint);

  final ColorFilter? colorFilter;
  final Color sheetColor;

  final TextSelectionController? selection;
  final Map<HighlightLayer, Color> highlightColors;
  final Color handleColor;

  final ReaderController controller;
  final Color background;
  final FrameProbe? probe;

  @override
  void paint(Canvas canvas, Size size) {
    // Clip to our bounds: an unclipped fill would cover the whole screen.
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..color = background);
    final layout = controller.layout;
    if (layout == null) return;
    final visible = controller.visibleRect;
    final offset = controller.offset;
    canvas
      ..save()
      ..scale(controller.zoom)
      ..translate(-offset.dx, -offset.dy);
    final sheet = Paint()..color = sheetColor;
    final image = Paint()
      ..filterQuality = FilterQuality.low
      ..colorFilter = colorFilter;
    var blank = false;
    for (final page in layout.pagesIn(visible)) {
      final rect = layout.pageRect(page);
      canvas.drawRect(rect, sheet);
      final preview = controller.cache.peek('p:$page');
      if (preview == null) {
        blank = true;
      } else {
        _draw(canvas, preview, rect, image);
      }
      final tiles = [
        for (final tile in controller.visibleTiles(page))
          (tile, controller.cache.peek(tile.key)),
      ];
      // Tiles of other zoom levels, while the current one's are missing:
      // a pinch asks for none until the fingers lift (#201).
      if (tiles.any((t) => t.$2 == null)) {
        for (final (standIn, destination) in controller.tileStandIns(page)) {
          _draw(canvas, standIn, destination, image);
        }
      }
      for (final (tile, tileImage) in tiles) {
        if (tileImage != null) {
          _draw(canvas, tileImage, tile.destination, image);
        }
      }
      _paintAnnotations(canvas, page);
    }
    for (final page in layout.pagesIn(visible)) {
      for (final MapEntry(key: layer, value: color)
          in highlightColors.entries) {
        final paint = Paint()..color = color;
        for (final rect in controller.highlights(layer, page)) {
          final target = controller.documentRect(page, rect);
          if (target != null) canvas.drawRect(target, paint);
        }
      }
    }
    canvas.restore();
    final handles = selection?.handles();
    if (handles != null) {
      final paint = Paint()..color = handleColor;
      for (final point in [handles.$1, handles.$2]) {
        canvas
          ..drawCircle(point + const Offset(0, 8), 8, paint)
          ..drawRect(Rect.fromLTWH(point.dx - 1, point.dy - 16, 2, 16), paint);
      }
    }
    probe?.painted(blank: blank);
  }

  /// Doxa's own annotations of [page] over its tiles (ADR-0005 §4):
  /// markup as vectors, then committed ink from its own tiles, the
  /// highlighter's with Multiply (FR-INK-004).
  void _paintAnnotations(Canvas canvas, int page) {
    final matrix = controller.userToDocument(page);
    if (matrix == null) return;
    final drawn = controller.drawnAnnotations(page);
    if (drawn.isEmpty) return;
    canvas
      ..save()
      ..transform(matrix);
    final tint = controller.annotationTint;
    for (final markup in drawn.whereType<TextMarkup>()) {
      paintMarkup(canvas, markup, tint);
    }
    // Shapes (FR-NOTE-004) under ink: a fill must not hide handwriting.
    for (final shape in drawn.whereType<ShapeAnnotation>()) {
      paintShape(canvas, shape, tint);
    }
    canvas.restore();
    final multiply = Paint()
      ..filterQuality = FilterQuality.low
      ..blendMode = tint.highlightBlend;
    final normal = Paint()..filterQuality = FilterQuality.low;
    for (final tool in [InkTool.highlighter, InkTool.pen]) {
      final paint = tool == InkTool.highlighter ? multiply : normal;
      final missing = ui.Path();
      final vectors = <InkAnnotation>{};
      for (final tile in controller.visibleTiles(page)) {
        final ink = controller.inkTile(tile, tool);
        if (ink != null) {
          _draw(canvas, ink, tile.destination, paint);
          continue;
        }
        final inks = controller.inksOn(tile, tool);
        if (inks.isEmpty) continue;
        missing.addRect(tile.destination);
        vectors.addAll(inks);
      }
      if (vectors.isEmpty) continue;
      // Until its tiles are rasterised, the page's ink preview and tiles
      // of other zoom levels stand in, a little soft for a moment; only
      // without any does ink draw as vectors there.
      final area = missing.getBounds().intersect(controller.visibleRect);
      // Only images over the missing part of the screen: a tile of a low
      // zoom level can cover more than the whole screen at a high one.
      final standIns = [
        for (final standIn in controller.inkStandIns(page, tool))
          if (standIn.$2.overlaps(area)) standIn,
      ];
      // Missing tiles are whole rectangles: no antialiasing needed.
      canvas
        ..save()
        ..clipRect(area)
        ..clipPath(missing, doAntiAlias: false);
      if (standIns.isEmpty) {
        debugInkVectorPasses++;
        canvas
          ..saveLayer(area, paint)
          ..transform(matrix);
        for (final ink in vectors) {
          paintInk(canvas, ink, tint);
        }
        canvas.restore();
      } else if (standIns.length == 1) {
        _draw(canvas, standIns.single.$1, standIns.single.$2, paint);
      } else {
        // Each image replaces what is under it, so ink with alpha is not
        // laid down twice; that needs a layer of its own.
        final replace = Paint()
          ..filterQuality = FilterQuality.low
          ..blendMode = BlendMode.src;
        canvas.saveLayer(area, paint);
        for (final (i, (image, destination)) in standIns.indexed) {
          _draw(canvas, image, destination, i == 0 ? normal : replace);
        }
        canvas.restore();
      }
      canvas.restore();
    }
    // Stamps (FR-NOTE-006) over ink, as the render instance hides them.
    final stamps = drawn.whereType<StampAnnotation>();
    if (stamps.isNotEmpty) {
      canvas
        ..save()
        ..transform(matrix);
      for (final stamp in stamps) {
        paintStamp(canvas, stamp, tint);
      }
      canvas.restore();
    }
    // Text boxes (FR-NOTE-003, FR-NOTE-007) over ink and stamps.
    final fonts = controller.textBoxFonts;
    final boxes = drawn.whereType<TextBoxAnnotation>();
    if (fonts != null && boxes.isNotEmpty) {
      canvas
        ..save()
        ..transform(matrix);
      for (final box in boxes) {
        paintTextBox(canvas, box, fonts, tint);
      }
      canvas.restore();
    }
    // The marks of markups with a note (FR-NOTE-002), then sticky notes,
    // over everything else and the same size at every zoom.
    for (final markup in drawn.whereType<TextMarkup>()) {
      if (!hasMarkupNote(markup)) continue;
      final box = controller.markupNoteRect(markup);
      if (box == null) continue;
      paintMarkupNoteIcon(
        canvas,
        box,
        annotationColor(markup).withValues(alpha: 1),
      );
    }
    for (final note in drawn.whereType<TextNote>()) {
      final box = controller.noteRect(note);
      if (box != null) paintNoteIcon(canvas, box, annotationColor(note));
    }
  }

  void _draw(Canvas canvas, ui.Image image, Rect destination, Paint paint) {
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      destination,
      paint,
    );
  }

  @override
  bool shouldRepaint(ReaderPainter oldDelegate) =>
      oldDelegate.controller != controller ||
      oldDelegate.background != background ||
      oldDelegate.selection != selection ||
      oldDelegate.handleColor != handleColor ||
      oldDelegate.colorFilter != colorFilter ||
      oldDelegate.sheetColor != sheetColor ||
      !mapEquals(oldDelegate.highlightColors, highlightColors);
}

/// Paints [ReaderController.liveStroke] on its own layer, so a pen sample
/// repaints only this stroke (ADR-0006), and the eraser's circle while it
/// erases ([ReaderController.eraserCursor]).
class LiveStrokePainter extends CustomPainter {
  LiveStrokePainter(this.controller, {this.accent = const Color(0xFF3F51B5)})
    : super(
        repaint: Listenable.merge([
          controller.repaint,
          controller.liveStroke,
          controller.eraserCursor,
          controller.eraserPreview,
          controller.liveShape,
          controller.liveCorners,
          controller.lassoOverlay,
        ]),
      );

  final ReaderController controller;

  /// The lasso's and the selection box's colour.
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final offset = controller.offset;
    final stroke = controller.liveStroke.value;
    if (stroke != null && stroke.points.isNotEmpty) {
      final matrix = controller.userToDocument(stroke.pageIndex);
      if (matrix != null) {
        canvas
          ..save()
          ..clipRect(Offset.zero & size)
          ..scale(controller.zoom)
          ..translate(-offset.dx, -offset.dy)
          ..transform(matrix)
          ..drawPath(stroke.path(), stroke.paint(controller.annotationTint))
          ..restore();
      }
    }
    final shape = controller.liveShape.value;
    if (shape != null) {
      final matrix = controller.userToDocument(shape.pageIndex);
      if (matrix != null) {
        canvas
          ..save()
          ..clipRect(Offset.zero & size)
          ..scale(controller.zoom)
          ..translate(-offset.dx, -offset.dy)
          ..transform(matrix);
        _paintMoving(canvas, shape);
        canvas.restore();
      }
    }
    _paintCorners(canvas, size, offset);
    _paintEraserPreview(canvas, size, offset);
    _paintLasso(canvas, size, offset);
    final eraser = controller.eraserCursor.value;
    final matrix = eraser == null
        ? null
        : controller.userToDocument(eraser.page);
    if (eraser == null || matrix == null) return;
    // A thin ring with a light fill, the same on light and dark pages.
    final centre = Offset(eraser.centre.x, eraser.centre.y);
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..scale(controller.zoom)
      ..translate(-offset.dx, -offset.dy)
      ..transform(matrix)
      ..drawCircle(
        centre,
        eraser.radius,
        Paint()..color = const Color(0x33808080),
      )
      ..drawCircle(
        centre,
        eraser.radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 / controller.zoom
          ..color = const Color(0xCC5A6070),
      )
      ..restore();
  }

  /// Draws [a], in PDF user space, as the page will: ink, a stamp, a shape
  /// or a text box. Notes keep their size on screen, so they are drawn
  /// apart.
  void _paintMoving(Canvas canvas, Annotation a) {
    final tint = controller.annotationTint;
    switch (a) {
      case InkAnnotation():
        paintInk(canvas, a, tint);
      case StampAnnotation():
        paintStamp(canvas, a, tint);
      case ShapeAnnotation():
        paintShape(canvas, a, tint);
      case TextBoxAnnotation():
        final fonts = controller.textBoxFonts;
        if (fonts != null) paintTextBox(canvas, a, fonts, tint);
      default:
        break;
    }
  }

  /// Marks where a tap ends the polyline being drawn, at a constant size on
  /// screen: a dot on its last corner, a ring on its first.
  void _paintCorners(Canvas canvas, Size size, Offset offset) {
    final corners = controller.liveCorners.value;
    final matrix = corners == null
        ? null
        : controller.userToDocument(corners.page);
    if (corners == null || matrix == null) return;
    Offset screen(PdfPoint p) =>
        (Offset(
              matrix[0] * p.x + matrix[4] * p.y + matrix[12],
              matrix[1] * p.x + matrix[5] * p.y + matrix[13],
            ) -
            offset) *
        controller.zoom;
    final last = screen(corners.last);
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..drawCircle(last, 6, Paint()..color = const Color(0xFFFFFFFF))
      ..drawCircle(last, 4.5, Paint()..color = accent);
    if (corners.first != corners.last) {
      final first = screen(corners.first);
      canvas
        ..drawCircle(first, 6, Paint()..color = const Color(0xFFFFFFFF))
        ..drawCircle(
          first,
          5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = accent,
        );
    }
    canvas.restore();
  }

  /// The lasso being drawn, the selected ink as it moves, and the
  /// selection box with its handles, at a constant size on screen.
  void _paintLasso(Canvas canvas, Size size, Offset offset) {
    final lasso = controller.lassoOverlay.value;
    final matrix = lasso == null ? null : controller.userToDocument(lasso.page);
    if (lasso == null || matrix == null) return;
    Offset screen(PdfPoint p) =>
        (Offset(
              matrix[0] * p.x + matrix[4] * p.y + matrix[12],
              matrix[1] * p.x + matrix[5] * p.y + matrix[13],
            ) -
            offset) *
        controller.zoom;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    if (lasso.moving.isNotEmpty) {
      canvas
        ..save()
        ..scale(controller.zoom)
        ..translate(-offset.dx, -offset.dy)
        ..transform(matrix);
      for (final a in lasso.moving) {
        _paintMoving(canvas, a);
      }
      canvas.restore();
      for (final note in lasso.moving.whereType<TextNote>()) {
        final box = controller.noteRect(note);
        if (box == null) continue;
        paintNoteIcon(
          canvas,
          (box.topLeft - offset) * controller.zoom & box.size * controller.zoom,
          annotationColor(note),
        );
      }
    }
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeJoin = StrokeJoin.round
      ..color = accent;
    if (lasso.path.length > 1) {
      canvas.drawPath(
        Path()..addPolygon(lasso.path.map(screen).toList(), false),
        line,
      );
    }
    final box = lasso.box;
    if (box != null) {
      final corners = box.map(screen).toList();
      canvas.drawPath(Path()..addPolygon(corners, true), line);
      final handle = lassoRotateHandle(corners);
      canvas.drawLine((corners[0] + corners[1]) / 2, handle, line);
      final fill = Paint()..color = const Color(0xFFFFFFFF);
      for (final point in [...corners, handle]) {
        canvas
          ..drawCircle(point, 7, fill)
          ..drawCircle(point, 7, line);
      }
    }
    canvas.restore();
  }

  /// What the eraser will take, faint, under what it will leave.
  void _paintEraserPreview(Canvas canvas, Size size, Offset offset) {
    final preview = controller.eraserPreview.value;
    final matrix = preview == null
        ? null
        : controller.userToDocument(preview.page);
    if (preview == null || matrix == null) return;
    void paintAll(List<Annotation> annotations) {
      for (final a in annotations) {
        if (a is TextMarkup) {
          paintMarkup(canvas, a, controller.annotationTint);
        } else {
          _paintMoving(canvas, a);
        }
      }
    }

    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..scale(controller.zoom)
      ..translate(-offset.dx, -offset.dy)
      ..transform(matrix)
      // The part to be erased shows through at a quarter of its strength.
      ..saveLayer(null, Paint()..color = const Color(0x40000000));
    paintAll(preview.original);
    canvas.restore();
    paintAll(preview.kept);
    canvas.restore();
  }

  @override
  bool shouldRepaint(LiveStrokePainter oldDelegate) =>
      oldDelegate.controller != controller;
}

/// A magnifier over the text while a finger drags the selection, so the
/// finger does not hide where the selection ends (#223), as on Android.
/// It sits above the finger, and beside it near the top edge.
class SelectionMagnifier extends StatelessWidget {
  const SelectionMagnifier({
    super.key,
    required this.selection,
    required this.viewSize,
  });

  final TextSelectionController selection;
  final Size viewSize;

  static const size = Size(136, 56);
  static const scale = 1.5;

  /// Room between the finger and the magnifier.
  static const gap = 32.0;

  /// The magnifier's centre for a finger at [point] in a view of [view].
  static Offset centreFor(Offset point, Size view) {
    final halfWidth = size.width / 2, halfHeight = size.height / 2;
    final above = point.dy - gap - halfHeight;
    if (above - halfHeight >= 0) {
      return Offset(
        point.dx.clamp(halfWidth, math.max(halfWidth, view.width - halfWidth)),
        above,
      );
    }
    // Near the top: beside the finger, on the side with room.
    final right = point.dx + gap + halfWidth;
    final x = right + halfWidth <= view.width
        ? right
        : point.dx - gap - halfWidth;
    return Offset(
      x,
      point.dy.clamp(
        halfHeight,
        math.max(halfHeight, view.height - halfHeight),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: selection.dragPoint,
      builder: (context, point, _) {
        if (point == null) return const SizedBox.shrink();
        final centre = centreFor(point, viewSize);
        final colours = Theme.of(context).colorScheme;
        return Positioned(
          left: centre.dx - size.width / 2,
          top: centre.dy - size.height / 2,
          child: IgnorePointer(
            child: RawMagnifier(
              key: const ValueKey('selection-magnifier'),
              size: size,
              magnificationScale: scale,
              // What is under the finger, seen from the magnifier's centre.
              focalPointOffset: point - centre,
              clipBehavior: Clip.hardEdge,
              decoration: MagnifierDecoration(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: colours.outlineVariant),
                ),
                shadows: const [
                  BoxShadow(
                    blurRadius: 6,
                    color: Color(0x33000000),
                    offset: Offset(0, 2),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
