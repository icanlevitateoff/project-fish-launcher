import 'dart:io';


import 'files.dart';
import 'notifier.dart';

/// The last lines of the log, for the Logs page
final ValueNotifier<List<String>> logLines = ValueNotifier(const []);

const int _maxLines = 2000;
final List<String> _pending = [];
IOSink? _sink;
bool _scheduled = false;

File get logFile => dataFile("logs", "launcher.log");

/// Starts a new log file and keeps the previous one as launcher.old.log
void openLog() {
  final file = logFile;
  file.parent.createSync(recursive: true);
  if (file.existsSync()) file.renameSync(dataFile("logs", "launcher.old.log").path);
  _sink = file.openWrite();
}

/// Writes what is still waiting to the file
Future<void> closeLog() async {
  final sink = _sink;
  _sink = null;
  await sink?.close();
}

void log(String message) {
  final line = "${DateTime.now().toIso8601String().substring(11, 23)} $message";
  _sink?.writeln(line);
  _pending.add(line);
  if (_scheduled) return;

  // The game can print thousands of lines per second: publish them in batches
  _scheduled = true;
  Future.delayed(const Duration(milliseconds: 250), () {
    _scheduled = false;
    final all = [...logLines.value, ..._pending];
    _pending.clear();
    logLines.value = all.length > _maxLines ? all.sublist(all.length - _maxLines) : all;
  });
}
