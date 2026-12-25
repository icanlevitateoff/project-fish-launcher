class ChangeNotifier {
  final List<void Function()> _listeners = [];

  void addListener(void Function() listener) => _listeners.add(listener);

  void removeListener(void Function() listener) => _listeners.remove(listener);

  void notifyListeners() {
    for (final listener in _listeners.toList()) {
      listener();
    }
  }
}

class ValueNotifier<T> extends ChangeNotifier {
  T _value;

  ValueNotifier(this._value);

  T get value => _value;

  set value(T value) {
    if (_value == value) return;
    _value = value;
    notifyListeners();
  }
}
