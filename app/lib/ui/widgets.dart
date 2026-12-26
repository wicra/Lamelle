import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../figures.dart';
import '../state/studio.dart';
import 'glass.dart';

export '../figures.dart';

/// Gives the [Studio] to every screen, and rebuilds them when it changes.
class StudioScope extends InheritedNotifier<Studio> {
  const StudioScope({super.key, required Studio studio, required super.child}) : super(notifier: studio);
}

extension StudioContext on BuildContext {
  /// Rebuilds with each change.
  Studio get studio => dependOnInheritedWidgetOfExactType<StudioScope>()!.notifier!;

  /// For callbacks.
  Studio get readStudio => getInheritedWidgetOfExactType<StudioScope>()!.notifier!;

  ColorScheme get colors => Theme.of(this).colorScheme;
  TextTheme get texts => Theme.of(this).textTheme;
}

/// A phone on its side: the tools go beside the plate.
bool isLowScreen(BuildContext context) => isLow(MediaQuery.sizeOf(context));

bool isLow(Size screen) => screen.height < 520 && screen.width > screen.height;

/// A panel floating over the plate.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = EdgeInsets.zero, this.radius = 18});

  final Widget child;
  final EdgeInsets padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final inside = Padding(padding: padding, child: child);
    if (BlackGlass.of(context)) return Glass(radius: BorderRadius.circular(radius), child: inside);
    return Material(
      color: context.colors.surface.withValues(alpha: .94),
      elevation: 3,
      shadowColor: Colors.black54,
      borderRadius: BorderRadius.circular(radius),
      clipBehavior: Clip.antiAlias,
      child: inside,
    );
  }
}

/// Tells its size after each change.
class SizeReporter extends SingleChildRenderObjectWidget {
  const SizeReporter({super.key, required this.onSize, required Widget super.child});

  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSizeReporter(onSize);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) => (renderObject as _RenderSizeReporter).onSize = onSize;
}

class _RenderSizeReporter extends RenderProxyBox {
  _RenderSizeReporter(this.onSize);

  ValueChanged<Size> onSize;
  Size? _told;

  @override
  void performLayout() {
    super.performLayout();
    if (size == _told) return;
    final now = _told = size;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) onSize(now);
    });
  }
}

/// One line that gets smaller rather than being cut.
class FitText extends StatelessWidget {
  const FitText(this.text, {super.key, this.style, this.alignment = Alignment.center});

  final String text;
  final TextStyle? style;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: alignment,
    child: Text(text, maxLines: 1, softWrap: false, style: style),
  );
}

/// Icon above a short word.
class ToolButton extends StatelessWidget {
  const ToolButton({super.key, required this.icon, required this.label, required this.onTap, this.selected = false, this.width = 62});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool selected;
  final double width;

  @override
  Widget build(BuildContext context) {
    final color = onTap == null
        ? context.colors.onSurface.withValues(alpha: .38)
        : selected
        ? context.colors.onPrimaryContainer
        : context.colors.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? context.colors.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: width, minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 23, color: color),
                  const SizedBox(height: 3),
                  FitText(
                    label,
                    style: TextStyle(fontSize: 12, color: color, fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The tools for what is selected. Those that do not fit are a swipe away, the last one is always there.
class ToolRow extends StatelessWidget {
  const ToolRow({super.key, required this.tools, required this.more});

  final List<Widget> tools;
  final Widget more;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: FadedRow(child: Row(children: tools)),
      ),
      Padding(padding: const EdgeInsets.only(right: 4, bottom: 4), child: more),
    ],
  );
}

/// A row that scrolls sideways, and fades where there is more to see.
class FadedRow extends StatefulWidget {
  const FadedRow({super.key, required this.child});

  final Widget child;

  @override
  State<FadedRow> createState() => _FadedRowState();
}

class _FadedRowState extends State<FadedRow> {
  bool _before = false, _after = false;

  bool _look(ScrollMetrics m) {
    final before = m.extentBefore > 4, after = m.extentAfter > 4;
    if (before != _before || after != _after) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _before = before;
            _after = after;
          });
        }
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollMetricsNotification>(
    onNotification: (n) => _look(n.metrics),
    child: NotificationListener<ScrollUpdateNotification>(
      onNotification: (n) => _look(n.metrics),
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (box) => LinearGradient(
          colors: [Color(_before ? 0x00FFFFFF : 0xFFFFFFFF), Colors.white, Colors.white, Color(_after ? 0x00FFFFFF : 0xFFFFFFFF)],
          stops: const [0, .08, .88, 1],
        ).createShader(box),
        child: SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.fromLTRB(6, 2, 6, 6), child: widget.child),
      ),
    ),
  );
}

/// Something to know about the plate, with what can be done about it.
class Advice extends StatelessWidget {
  const Advice({
    super.key,
    required this.text,
    this.action,
    this.onAction,
    this.onClose,
    this.kind = AdviceKind.warning,
    this.margin = const EdgeInsets.only(bottom: 10),
    this.lines = 3,
  });

  final String text;

  /// The most it takes; null for as many as it needs.
  final int? lines;
  final String? action;
  final VoidCallback? onAction, onClose;
  final AdviceKind kind;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final (icon, color, back) = switch (kind) {
      AdviceKind.warning => (Icons.warning_amber_rounded, colors.error, colors.errorContainer.withValues(alpha: .45)),
      AdviceKind.note => (Icons.info_outline, colors.onSurfaceVariant, colors.surfaceContainer),
      AdviceKind.idea => (Icons.auto_awesome, colors.onPrimaryContainer, colors.primaryContainer),
    };
    return Container(
      margin: margin,
      padding: EdgeInsets.fromLTRB(12, 4, onClose == null ? 4 : 0, 4),
      constraints: const BoxConstraints(minHeight: 48),
      decoration: BoxDecoration(color: back, borderRadius: BorderRadius.circular(14)),
      child: Row(
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(text, maxLines: lines, overflow: lines == null ? null : TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, height: 1.3)),
            ),
          ),
          if (action != null)
            TextButton(
              onPressed: onAction,
              child: Text(action!, style: const TextStyle(fontWeight: FontWeight.w700)),
            )
          else
            const SizedBox(width: 8),
          if (onClose != null) IconButton(tooltip: 'Fermer le conseil', onPressed: onClose, icon: const Icon(Icons.close, size: 18)),
        ],
      ),
    );
  }
}

enum AdviceKind { warning, note, idea }

/// A filament: its colour and number.
class FilamentDot extends StatelessWidget {
  const FilamentDot({super.key, required this.color, this.label = '', this.size = 28, this.selected = false});

  final Color color;
  final String label;
  final double size;
  final bool selected;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: selected ? context.colors.primary : context.colors.outlineVariant, width: selected ? 3 : 1),
    ),
    child: FitText(
      label,
      style: TextStyle(fontSize: size * .44, fontWeight: FontWeight.w700, color: color.computeLuminance() > .4 ? Colors.black87 : Colors.white),
    ),
  );
}

/// The filament of something on the plate, one touch away.
class FilamentMenu extends StatelessWidget {
  const FilamentMenu({super.key, required this.tooltip, required this.current, required this.onChosen, this.like});

  final String tooltip;

  /// From 1. A part may also have 0: that of its object, which is [like].
  final int current;
  final int? like;
  final ValueChanged<int> onChosen;

  @override
  Widget build(BuildContext context) {
    final slots = context.studio.presets.filaments;
    Color color(int n) => slots.elementAtOrNull((n == 0 ? like! : n) - 1)?.color ?? Colors.grey;
    PopupMenuItem<int> item(int n, String text) => PopupMenuItem(
      value: n,
      child: Row(
        children: [
          FilamentDot(color: color(n), label: n == 0 ? '' : '$n'),
          const SizedBox(width: 12),
          Flexible(child: Text(text)),
        ],
      ),
    );
    return PopupMenuButton<int>(
      tooltip: tooltip,
      initialValue: current,
      onSelected: onChosen,
      itemBuilder: (_) => [if (like != null) item(0, 'Comme l’objet'), for (final (i, f) in slots.indexed) item(i + 1, f.label.replaceFirst('Elegoo ', ''))],
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Semantics(
          label: '$tooltip : ${current == 0 ? 'comme l’objet' : '$current, ${slots.elementAtOrNull(current - 1)?.label ?? ''}'}',
          excludeSemantics: true,
          child: FilamentDot(color: color(current), label: current == 0 ? '' : '$current', size: 32),
        ),
      ),
    );
  }
}

/// A filament or a colour to choose: easy to touch, and with a name for those who cannot see it.
class DotButton extends StatelessWidget {
  const DotButton({super.key, required this.color, required this.name, required this.onTap, this.label = '', this.size = 40, this.selected = false});

  final Color color;
  final String name, label;
  final double size;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: name,
    excludeFromSemantics: true,
    child: Semantics(
      button: true,
      selected: selected,
      label: name,
      excludeSemantics: true,
      onTap: onTap,
      child: InkResponse(
        onTap: onTap,
        radius: 26,
        child: SizedBox.square(
          dimension: 48,
          child: Center(
            child: FilamentDot(color: color, label: label, size: size, selected: selected),
          ),
        ),
      ),
    ),
  );
}

/// A number typed by the user, sent when they are done.
class NumberField extends StatefulWidget {
  const NumberField({
    super.key,
    required this.value,
    required this.onChanged,
    this.label,
    this.unit = '',
    this.enabled = true,
    this.width,
    this.free = false,
    this.unset,
  });

  /// As text: a setting may be "50%" or "nil".
  final String value;
  final ValueChanged<String> onChanged;
  final String? label;
  final String unit;
  final bool enabled;
  final double? width;

  /// Accepts any text, percent sign included.
  final bool free;

  /// Shown instead of "nil", for a setting that may be left without a value: emptying the field does so.
  final String? unset;

  @override
  State<NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<NumberField> {
  late final _text = TextEditingController(text: _french(widget.value));

  /// Numbers are shown with a comma; the engine wants a dot.
  static String _french(String value) => value == 'nil'
      ? ''
      : RegExp(r'^-?\d+\.\d+%?$').hasMatch(value)
      ? value.replaceFirst('.', ',')
      : value;
  late final _focus = FocusNode()..addListener(_focusChanged);

  void _focusChanged() {
    if (_focus.hasFocus) {
      _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
    } else {
      _send();
    }
  }

  void _send() {
    var value = _text.text.trim();
    if (!widget.free || RegExp(r'^-?\d+,\d+%?$').hasMatch(value)) value = value.replaceAll(',', '.');
    if (value.isEmpty && widget.unset != null) value = 'nil';
    if (value == widget.value) return;
    if (value.isEmpty || (!widget.free && value != 'nil' && double.tryParse(value) == null)) {
      _text.text = _french(widget.value);
      return;
    }
    widget.onChanged(value);
  }

  @override
  void didUpdateWidget(NumberField old) {
    super.didUpdateWidget(old);
    // A refused value goes back to what it was.
    final text = _french(widget.value);
    if (!_focus.hasFocus && _text.text != text) _text.text = text;
  }

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.width,
    child: TextField(
      controller: _text,
      focusNode: _focus,
      enabled: widget.enabled,
      textAlign: widget.width == null && widget.label == null && widget.free ? TextAlign.left : TextAlign.right,
      keyboardType: widget.free ? TextInputType.text : const TextInputType.numberWithOptions(decimal: true, signed: true),
      inputFormatters: widget.free ? null : [FilteringTextInputFormatter.allow(RegExp(r'[-0-9.,]'))],
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _focus.unfocus(),
      decoration: InputDecoration(
        label: widget.label == null ? null : FitText(widget.label!, alignment: Alignment.centerLeft),
        contentPadding: widget.label == null ? null : const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        hintText: widget.unset,
        floatingLabelBehavior: widget.unset == null ? null : FloatingLabelBehavior.always,
        constraints: const BoxConstraints(minHeight: 48),
        suffixText: widget.unit.isEmpty || widget.value == 'nil' ? null : widget.unit,
        suffixStyle: TextStyle(fontSize: 12, color: context.colors.onSurfaceVariant),
      ),
    ),
  );
}

/// A slider with its exact value beside.
class SlideField extends StatelessWidget {
  const SlideField({
    super.key,
    required this.name,
    required this.unit,
    required this.value,
    this.min = 0,
    required this.max,
    double? least,
    double? most,
    this.digits = 1,
    required this.onChanged,
    this.onDone,
    this.label,
    this.labelWidth,
  }) : least = least ?? min,
       most = most ?? max;

  final String name, unit;

  /// The ends of the slider, and what can be typed beyond.
  final double value, min, max, least, most;

  /// After the comma: by default a tenth, which is as precise as a finger.
  final int digits;
  final ValueChanged<double> onChanged;

  /// Once the finger is up, or the number typed.
  final ValueChanged<double>? onDone;

  /// Shown before the slider when it is not alone. As wide as those above and below.
  final String? label;
  final double? labelWidth;

  double _round(double v) => double.parse(v.toStringAsFixed(digits));

  @override
  Widget build(BuildContext context) => Row(
    children: [
      if (label != null)
        SizedBox(
          width: labelWidth,
          child: FitText(label!, alignment: Alignment.centerLeft),
        ),
      Expanded(
        child: Semantics(
          label: name,
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            semanticFormatterCallback: (v) => '${formatNumber(v, digits)} $unit',
            onChanged: (v) => onChanged(_round(v)),
            onChangeEnd: onDone == null ? null : (v) => onDone!(_round(v)),
          ),
        ),
      ),
      NumberField(
        width: 92,
        unit: narrowUnit(context, unit),
        value: fieldNumber(value),
        onChanged: (v) => (onDone ?? onChanged)(double.parse(v).clamp(least, most)),
      ),
    ],
  );
}

/// First line of the panel of a tool: the object it works on, what it does, and the way out.
class ToolTitle extends StatelessWidget {
  const ToolTitle({super.key, this.detail, this.actions = const []});

  final String? detail;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  studio.selectedObjects.firstOrNull?.name ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                if (detail != null) Text(detail!, style: TextStyle(fontSize: 12.5, color: context.colors.onSurfaceVariant)),
              ],
            ),
          ),
          ...actions,
          IconButton(tooltip: 'Fermer', icon: const Icon(Icons.close), onPressed: () => studio.setTool(Tool.none)),
        ],
      ),
    );
  }
}

/// What to do now with a tool, or why it cannot.
class PanelText extends StatelessWidget {
  const PanelText(this.text, {super.key, this.bad = false});

  final String text;
  final bool bad;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
    child: Text(text, style: TextStyle(fontSize: 13, height: 1.3, color: bad ? context.colors.error : context.colors.onSurfaceVariant)),
  );
}

/// The unit of three numbers side by side. On a small screen, or with large letters, the numbers need the room.
String narrowUnit(BuildContext context, String unit) => MediaQuery.sizeOf(context).width < MediaQuery.textScalerOf(context).scale(345) ? '' : unit;

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: context.colors.onSurfaceVariant, fontWeight: FontWeight.w700, fontSize: 13.5, letterSpacing: .1),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// A sheet that leaves the plate visible above it.
Future<T?> openSheet<T>(BuildContext context, Widget child, {double height = .62}) {
  final studio = context.readStudio;
  // It was said about what the sheet now hides.
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    barrierColor: Colors.black26,
    // The sheet is drawn below: its look may change while it is open.
    backgroundColor: Colors.transparent,
    elevation: 0,
    showDragHandle: false,
    builder: (context) => StudioScope(
      studio: studio,
      child: _Sheet(
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * height),
            child: child,
          ),
        ),
      ),
    ),
  );
}

/// Its surface, up to the handle.
class _Sheet extends StatelessWidget {
  const _Sheet({required this.child});

  final Widget child;

  static const _radius = BorderRadius.vertical(top: Radius.circular(24));

  @override
  Widget build(BuildContext context) {
    final inside = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          label: MaterialLocalizations.of(context).modalBarrierDismissLabel,
          container: true,
          button: true,
          onTap: () => closePage(context),
          child: SizedBox(
            height: 48,
            width: 64,
            child: Center(
              child: Container(
                width: 34,
                height: 4,
                decoration: BoxDecoration(color: context.colors.onSurfaceVariant, borderRadius: BorderRadius.circular(2)),
              ),
            ),
          ),
        ),
        Flexible(child: child),
      ],
    );
    return BlackGlass.of(context)
        ? Glass(radius: _radius, deep: true, child: inside)
        : Material(color: context.colors.surface, borderRadius: _radius, clipBehavior: Clip.antiAlias, child: inside);
  }
}

Future<T?> openPage<T>(BuildContext context, Widget child) {
  final studio = context.readStudio;
  // It was said about the page before, and placed for its buttons.
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  return Navigator.of(context).push<T>(
    MaterialPageRoute(
      builder: (_) => StudioScope(
        studio: studio,
        child: _Column(child: child),
      ),
    ),
  );
}

/// A page as wide as one reads: on a tablet, it stands in the middle.
class _Column extends StatelessWidget {
  const _Column({required this.child});

  final Widget child;
  static const _widest = 760.0;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    if (screen.width <= _widest + 80) return child;
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Center(
        child: SizedBox(
          width: _widest,
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(size: Size(_widest, screen.height)),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Closes the page, the sheet or the question that shows `context`: one is not meant to close what another one opened. Nothing when it is
/// already closing, as when the back button was touched while the app was working: the one below stays.
void closePage<T>(BuildContext context, [T? result]) {
  final route = ModalRoute.of(context);
  if (route != null && !route.isActive) return;
  assert(route?.isCurrent ?? true, 'This context is not that of the page on top');
  Navigator.pop(context, result);
}

Future<bool?> confirm(BuildContext context, String text, {String yes = 'Oui', String no = 'Non', String? title}) => showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    title: title == null ? null : Text(title),
    scrollable: true,
    content: Text(text),
    actions: [
      TextButton(onPressed: () => closePage(context, false), child: Text(no)),
      TextButton(onPressed: () => closePage(context, true), child: Text(yes)),
    ],
  ),
);

Future<String?> askText(BuildContext context, String title, {String initial = '', String action = 'Enregistrer', int lines = 1}) {
  final text = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      scrollable: true,
      content: TextField(
        controller: text,
        autofocus: true,
        minLines: lines,
        maxLines: lines == 1 ? 1 : 14,
        style: lines == 1 ? null : const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
        onSubmitted: lines == 1 ? (value) => closePage(context, value) : null,
      ),
      actions: [
        TextButton(onPressed: () => closePage(context), child: const Text('Annuler')),
        TextButton(onPressed: () => closePage(context, text.text), child: Text(action)),
      ],
    ),
  );
}

/// What was said before no longer matters.
void startSlicing(BuildContext context) {
  ScaffoldMessenger.of(context).clearSnackBars();
  context.readStudio.slice();
}
