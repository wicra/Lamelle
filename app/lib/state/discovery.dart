import 'studio.dart';

/// What the user was already shown or tried: the app helps once, then keeps quiet.
class Discovery {
  Discovery(this._studio);

  final Studio _studio;
  static const _key = 'discovered';

  Set<String> get _known => {...?(_studio.prefs[_key] as List?)?.cast<String>()};

  bool knows(String what) => _known.contains(what);

  Future<void> learn(String what) async {
    if (!knows(what)) await _studio.setPref(_key, [..._known, what]);
  }

  /// To be shown again, because the user asks for it.
  Future<void> forget(Iterable<String> what) => _studio.setPref(_key, [..._known.difference(what.toSet())]);
}
