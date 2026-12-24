import 'package:flutter/services.dart';

/// Watches the keyboard for up, up, down, down, left, right, left, right, B, A
class KonamiCode {
  static const _code = [
    LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.keyB, LogicalKeyboardKey.keyA,
  ];

  final VoidCallback onEntered;
  final List<LogicalKeyboardKey> _last = [];

  KonamiCode(this.onEntered);

  /// Keeps the two letters to itself, because the arrows may have moved the focus into a text field
  bool onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    _last.add(event.logicalKey);
    if (_last.length > _code.length) _last.removeAt(0);
    if (_endsWith(_code.length)) {
      _last.clear();
      onEntered();
      return true;
    }
    return _endsWith(_code.length - 1);
  }

  /// Whether the last keys are the first [count] of the code
  bool _endsWith(int count) {
    if (_last.length < count) return false;
    final start = _last.length - count;
    for (var i = 0; i < count; i++) {
      if (_last[start + i] != _code[i]) return false;
    }
    return true;
  }
}
