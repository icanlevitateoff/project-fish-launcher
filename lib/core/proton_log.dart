import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:path/path.dart' as path;

import 'log.dart';

/// Keeps Proton's log in developer mode from filling the disk. Wine writes about 5 KB for every line that
/// a game sends to the Windows debugger, and some versions send thousands of them per second.
///
/// Proton keeps steam-default.log open, so it can't be renamed. Whenever it reaches [limit], its content
/// goes to steam-default.old.log and it's emptied. The first part stays in steam-default.start.log,
/// because it says where the DLLs were loaded.
class ProtonLog {
  final Directory folder;
  final int limit;

  Timer? _timer;
  Future<void> _work = Future.value();
  final Map<String, int> _begins = {};
  final Set<String> _started = {};

  ProtonLog(this.folder, {this.limit = 100 << 20});

  /// Only call this once Proton runs. Before that, the file is still the one from last time.
  void start() {
    for (final file in _files(RegExp(r"^steam-[^.]+\.(start|old)\.log$"))) {
      file.deleteSync();
    }
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => check());
  }

  /// Call this once Proton is gone
  Future<void> stop() {
    _timer?.cancel();
    _timer = null;
    return _next(() async {
      for (final name in _begins.keys.toList()) {
        final file = File(name);
        final end = await file.length();
        final begin = await _begin(file, end);
        if (begin == 0) continue;
        // Without the gap
        final rest = File("$name.tmp");
        await _copy(file, rest, min(begin, end), end);
        await rest.rename(name);
      }
      _begins.clear();
    });
  }

  Future<void> check() => _next(() async {
    for (final file in _files(RegExp(r"^steam-[^.]+\.log$"))) {
      final end = await file.length();
      final begin = await _begin(file, end);
      if (end - begin < limit) continue;
      final name = path.withoutExtension(file.path);
      if (_started.add(file.path)) {
        await _copy(file, File("$name.start.log"), begin, begin + limit);
      } else {
        await _copy(file, File("$name.old.log"), max(begin, end - limit), end);
      }
      // Opening it like this empties it
      await (await file.open(mode: FileMode.write)).close();
      _begins[file.path] = end;
    }
  });

  /// Where the text starts. After it was emptied, Proton writes on at the old position, unless it always
  /// adds to the end. The gap reads as zeros and takes no space.
  Future<int> _begin(File file, int end) async {
    final begin = _begins[file.path] ?? 0;
    if (begin == 0 || end == 0) return begin;
    final first = await file.openRead(0, 1).first;
    return _begins[file.path] = first.first == 0 ? begin : 0;
  }

  Future<void> _next(Future<void> Function() action) => _work = _work.then((_) => action()).catchError((Object error) {
    log("[PROTON] Cannot shorten Proton's log: $error");
  });

  List<File> _files(RegExp name) =>
      folder.listSync().whereType<File>().where((file) => name.hasMatch(path.basename(file.path))).toList();
}

/// In an isolate, so that the window doesn't wait for the disk
Future<void> _copy(File from, File to, int begin, int end) {
  final (source, target) = (from.path, to.path);
  return Isolate.run(() {
    final input = File(source).openSync();
    final output = File(target).openSync(mode: FileMode.write);
    try {
      input.setPositionSync(begin);
      for (var left = end - begin; left > 0;) {
        final piece = input.readSync(min(left, 1 << 20));
        if (piece.isEmpty) break;
        output.writeFromSync(piece);
        left -= piece.length;
      }
    } finally {
      input.closeSync();
      output.closeSync();
    }
  });
}
