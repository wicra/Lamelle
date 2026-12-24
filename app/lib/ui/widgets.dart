import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state/studio.dart';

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

/// A panel floating over the plate.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = EdgeInsets.zero, this.radius = 18});

  final Widget child;
  final EdgeInsets padding;
  final double radius;

  @override
  Widget build(BuildContext context) => Material(
    color: context.colors.surface.withValues(alpha: .94),
    elevation: 3,
    shadowColor: Colors.black54,
    borderRadius: BorderRadius.circular(radius),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: padding, child: child),
  );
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
  const ToolButton({super.key, required this.icon, required this.label, required this.onTap, this.selected = false, this.width = 66});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool selected;
  final double width;

  @override
  Widget build(BuildContext context) {
    final color = onTap == null
        ? context.colors.onSurface.withValues(alpha: .35)
        : selected
        ? context.colors.primary
        : context.colors.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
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
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(fontSize: 11.5, color: color, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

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
    child: Text(
      label,
      style: TextStyle(fontSize: size * .44, fontWeight: FontWeight.w700, color: color.computeLuminance() > .4 ? Colors.black87 : Colors.white),
    ),
  );
}

/// A number typed by the user, sent when they are done.
class NumberField extends StatefulWidget {
  const NumberField({super.key, required this.value, required this.onChanged, this.label, this.unit = '', this.enabled = true, this.width, this.free = false});

  /// As text: a setting may be "50%" or "nil".
  final String value;
  final ValueChanged<String> onChanged;
  final String? label;
  final String unit;
  final bool enabled;
  final double? width;

  /// Accepts any text, percent sign included.
  final bool free;

  @override
  State<NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<NumberField> {
  late final _text = TextEditingController(text: widget.value);
  late final _focus = FocusNode()..addListener(_focusChanged);

  void _focusChanged() {
    if (_focus.hasFocus) {
      _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
    } else {
      _send();
    }
  }

  void _send() {
    final value = _text.text.trim().replaceAll(',', '.');
    if (value == widget.value) return;
    if (value.isEmpty || (!widget.free && double.tryParse(value) == null)) {
      _text.text = widget.value;
      return;
    }
    widget.onChanged(value);
  }

  @override
  void didUpdateWidget(NumberField old) {
    super.didUpdateWidget(old);
    // A refused value goes back to what it was.
    if (!_focus.hasFocus && _text.text != widget.value) _text.text = widget.value;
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
        labelText: widget.label,
        suffixText: widget.unit.isEmpty ? null : widget.unit,
        suffixStyle: TextStyle(fontSize: 12, color: context.colors.onSurfaceVariant),
      ),
    ),
  );
}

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
            style: TextStyle(color: context.colors.primary, fontWeight: FontWeight.w600, fontSize: 13.5),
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
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    barrierColor: Colors.black26,
    builder: (context) => StudioScope(
      studio: studio,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * height),
          child: child,
        ),
      ),
    ),
  );
}

Future<T?> openPage<T>(BuildContext context, Widget child) {
  final studio = context.readStudio;
  return Navigator.of(context).push<T>(
    MaterialPageRoute(
      builder: (_) => StudioScope(studio: studio, child: child),
    ),
  );
}

Future<bool?> confirm(BuildContext context, String text, {String yes = 'Oui', String no = 'Non', String? title}) => showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    title: title == null ? null : Text(title),
    content: SingleChildScrollView(child: Text(text)),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: Text(no)),
      TextButton(onPressed: () => Navigator.pop(context, true), child: Text(yes)),
    ],
  ),
);

Future<String?> askText(BuildContext context, String title, {String initial = '', String action = 'Enregistrer', int lines = 1}) {
  final text = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: text,
        autofocus: true,
        minLines: lines,
        maxLines: lines == 1 ? 1 : 14,
        style: lines == 1 ? null : const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
        onSubmitted: lines == 1 ? (value) => Navigator.pop(context, value) : null,
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        TextButton(onPressed: () => Navigator.pop(context, text.text), child: Text(action)),
      ],
    ),
  );
}

// ---- Figures as people write them

String formatDuration(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  if (h >= 24) return '${h ~/ 24}\u00A0j\u00A0${h % 24}\u00A0h';
  if (h > 0) return '$h\u00A0h\u00A0${m.toString().padLeft(2, '0')}';
  if (m > 0) return m < 10 && s > 0 ? '$m\u00A0min\u00A0$s\u00A0s' : '$m\u00A0min';
  return '$s\u00A0s';
}

String formatNumber(double v, [int digits = 1]) {
  var text = v.toStringAsFixed(digits);
  if (text.contains('.')) text = text.replaceFirst(RegExp(r'\.?0+$'), '');
  return (text == '-0' ? '0' : text).replaceFirst('.', ',');
}

/// As typed in a field.
String fieldNumber(double v, [int digits = 2]) => formatNumber(v, digits).replaceFirst(',', '.');

String formatBytes(int bytes) => bytes < 1000000 ? '${(bytes / 1000).ceil()} ko' : '${formatNumber(bytes / 1000000)} Mo';

/// What was said before no longer matters.
void startSlicing(BuildContext context) {
  ScaffoldMessenger.of(context).clearSnackBars();
  context.readStudio.slice();
}
