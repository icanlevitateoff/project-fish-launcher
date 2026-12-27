import 'dart:io';

import 'files.dart';

const String kAlreadyOpen = "The launcher is already open.";

// Held until the launcher is gone. The system gives it back even after a crash.
RandomAccessFile? _lock;

/// Whether this is the only launcher with these settings. Two would stop each other's backend and overwrite each
/// other's settings, also when one of them hosts in a terminal.
bool claimInstance() {
  if (_lock != null) return true;
  RandomAccessFile? file;
  try {
    dataDirectory.createSync(recursive: true);
    file = dataFile("launcher.lock").openSync(mode: FileMode.append);
    file.lockSync();
    _lock = file;
    return true;
  } on FileSystemException catch (error) {
    file?.closeSync();
    // Some network folders have no locks. That's no reason not to start.
    final code = error.osError?.errorCode;
    return !(Platform.isWindows ? code == 33 : code == 11 || code == 13);
  }
}
