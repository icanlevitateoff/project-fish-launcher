/// Flutter's classes for listening to changes. bin/terminal.dart has to run without Flutter, so it gets our own.
library;

export 'package:flutter/foundation.dart' if (dart.library.cli) 'notifier_terminal.dart' show ChangeNotifier, ValueNotifier;
