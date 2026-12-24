import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// Downloads one large file, and continues it if part of it is already there.
///
/// It runs in its own isolate and writes in large pieces: on the one that draws the window, every
/// small piece from the network waits for a turn, which limited downloads to a few MB/s.
class Fetch {
  final Uri address;
  final File file;

  /// How long to wait before asking again, if the server doesn't want to continue right away
  final List<Duration> patience;

  SendPort? _control;
  bool _stopped = false;

  Fetch(this.address, this.file, {this.patience = const [Duration(seconds: 5), Duration(seconds: 20), Duration(seconds: 30), Duration(seconds: 30)]});

  /// Returns once the file is complete, or the isolate has let go of it after [stop].
  /// Throws a message for the player if it fails.
  Future<void> run(void Function(int received, int total, int speed) onProgress) async {
    final messages = ReceivePort();
    String? failure;
    await Isolate.spawn(_run, (messages.sendPort, address, file.path, patience),
        onExit: messages.sendPort, onError: messages.sendPort);
    await for (final message in messages) {
      switch (message) {
        case SendPort control:
          _control = control;
          if (_stopped) control.send(null);
        case (int received, int total, int speed):
          if (!_stopped) onProgress(received, total, speed);
        case String text:
          failure = text;
        case [final error, _]:
          failure = "$error";
        case null:
          messages.close();
      }
    }
    _control = null;
    if (failure != null && !_stopped) throw failure;
  }

  void stop() {
    _stopped = true;
    _control?.send(null);
  }
}

const int _pieceSize = 4 << 20;

Future<void> _run((SendPort, Uri, String, List<Duration>) arguments) async {
  final (messages, address, path, patience) = arguments;
  final file = File(path);
  final control = ReceivePort();
  final stopped = Completer<void>();
  HttpClient? client;
  control.listen((_) {
    if (!stopped.isCompleted) stopped.complete();
    client?.close(force: true);
  });
  messages.send(control.sendPort);

  try {
    for (var attempt = 0; !stopped.isCompleted; attempt++) {
      client = HttpClient();
      final length = await file.exists() ? await file.length() : 0;
      final request = await client.getUrl(address);
      // Compressed on the way, it couldn't be continued
      request.headers.set(HttpHeaders.acceptEncodingHeader, "identity");
      if (length > 0) request.headers.set(HttpHeaders.rangeHeader, "bytes=$length-");
      final response = await request.close();
      final status = response.statusCode;
      if (status == HttpStatus.requestedRangeNotSatisfiable) return; // Already complete
      if (status != HttpStatus.ok && status != HttpStatus.partialContent) {
        throw "The download server answered with HTTP $status.";
      }
      if (length == 0 || status == HttpStatus.partialContent) {
        await _receive(response, file, length, messages);
        return;
      }
      if (response.contentLength == length) return;
      // It would send everything from the start. The mirror does that at times, and continues when asked later.
      client.close(force: true);
      if (attempt == patience.length) {
        throw "The download server can't continue this download right now. Try again in a few minutes.";
      }
      await Future.any([Future.delayed(patience[attempt]), stopped.future]);
    }
  } on IOException {
    messages.send("The connection was lost. Try again to continue where it stopped.");
  } on String catch (message) {
    messages.send(message);
  } finally {
    client?.close(force: true);
    control.close();
  }
}

Future<void> _receive(HttpClientResponse response, File file, int start, SendPort messages) async {
  final total = response.contentLength < 0 ? -1 : start + response.contentLength;
  final output = await file.open(mode: FileMode.append);
  final pending = BytesBuilder(copy: false);
  final clock = Stopwatch()..start();
  var received = start, reported = start;
  try {
    await for (final bytes in response) {
      pending.add(bytes);
      received += bytes.length;
      if (pending.length >= _pieceSize) await output.writeFrom(pending.takeBytes());
      if (clock.elapsedMilliseconds >= 500) {
        messages.send((received, total, (received - reported) * 1000 ~/ clock.elapsedMilliseconds));
        reported = received;
        clock.reset();
      }
    }
  } finally {
    try {
      await output.writeFrom(pending.takeBytes());
    } finally {
      await output.close();
    }
  }
}
