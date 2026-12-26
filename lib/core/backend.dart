import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;

import 'backend_ports.dart';
import 'files.dart';
import 'log.dart';
import 'notifier.dart';
import 'settings.dart';

const int kBackendPort = 3551;

/// Used for chat and matchmaking when the system keeps port 80 for itself
const int kFallbackXmppPort = 3552;

enum BackendState { stopped, starting, running }

/// The accounts and matchmaking service that the game signs in to, always at 127.0.0.1:3551.
/// Either LawinServer on this computer, or a proxy to someone else's backend.
class Backend extends ChangeNotifier {
  static final Backend instance = Backend._();

  Backend._();

  BackendState state = BackendState.stopped;
  String? error;
  Process? _process;
  HttpServer? _proxy;
  Future<void>? _starting;

  Directory get directory => Directory(path.join(dataDirectory.path, "backend"));

  void _set(BackendState value, [String? message]) {
    state = value;
    error = message;
    notifyListeners();
  }

  /// [server] is the game server that matchmaking sends players to
  Future<void> start({required String server, required int port}) async {
    await _starting;
    if (state == BackendState.running) {
      if (!Settings.instance.remoteBackend) await _configureServer(server, port);
      return;
    }
    _starting = _start(server, port);
    try {
      await _starting;
    } catch (failure) {
      await stop();
      _set(BackendState.stopped, "$failure");
      rethrow;
    } finally {
      _starting = null;
    }
  }

  Future<void> _start(String server, int port) async {
    _set(BackendState.starting);
    if (Settings.instance.remoteBackend) {
      await _startProxy(Settings.instance.remoteBackendAddress.trim());
    } else {
      await _startLocal(server, port);
    }
    _set(BackendState.running);
  }

  Future<void> stop() async {
    final process = _process, proxy = _proxy;
    _process = null;
    _proxy = null;
    process?.kill();
    await proxy?.close(force: true);
    await process?.exitCode.timeout(const Duration(seconds: 5), onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      return -1;
    });
    _set(BackendState.stopped);
  }

  File get _pidFile => dataFile("backend.pid");

  /// Ends the backend of a launcher that crashed or was killed, which would keep the port
  Future<void> _stopLeftover() async {
    if (!Platform.isLinux || !await _pidFile.exists()) return;
    final pid = int.tryParse(await _pidFile.readAsString());
    await _pidFile.delete();
    final program = Link("/proc/$pid/exe");
    // It can end at any moment, and other people's processes don't tell
    final running = await program.target().then<String?>((target) => target, onError: (_) => null);
    if (pid != null && running == path.join(toolsDirectory.path, "node")) {
      log("[BACKEND] Stopping the one an earlier launcher left behind");
      Process.killPid(pid, ProcessSignal.sigkill);
      await Future.delayed(const Duration(milliseconds: 300));
    }
  }

  Future<void> _startLocal(String server, int port) async {
    await _stopLeftover();
    if (await _answers("http://127.0.0.1:$kBackendPort")) {
      throw "Another backend is already running on port $kBackendPort. Close it, or the other launcher, first.";
    }

    final bundled = Directory(path.join(toolsDirectory.path, "backend"));
    if (!await bundled.exists()) throw "This launcher was built without its backend.";
    final to = directory.path;
    await _copyInBackground(bundled.path, to);

    var xmpp = Settings.instance.xmppPort;
    if (!await canListenOnXmppPort(xmpp)) {
      log("[BACKEND] Port $xmpp needs administrator rights, using $kFallbackXmppPort");
      xmpp = kFallbackXmppPort;
    }
    await setCloudStorageXmppPort(File(path.join(to, "CloudStorage", "DefaultEngine.ini")), xmpp);
    await _configure({
      "XMPP": {"port": "$xmpp"}
    });
    await _configureServer(server, port);

    final process = Platform.isWindows
        ? await Process.start(path.join(to, "lawinserver.exe"), const [], workingDirectory: to)
        : await Process.start(path.join(toolsDirectory.path, "node"), const ["index.js"],
            workingDirectory: to,
            // The AppImage brings a library that Node.js needs
            environment: await File(path.join(toolsDirectory.path, "libatomic.so.1")).exists()
                ? {"LD_LIBRARY_PATH": toolsDirectory.path}
                : null);
    _process = process;
    if (Platform.isLinux) await _pidFile.writeAsString("${process.pid}");
    for (final stream in [process.stdout, process.stderr]) {
      stream
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen((line) => log("[BACKEND] $line"));
    }
    var exited = false;
    unawaited(process.exitCode.then((code) {
      exited = true;
      log("[BACKEND] Exited with code $code");
      if (identical(_process, process)) {
        _process = null;
        if (state == BackendState.running) _set(BackendState.stopped, "The backend stopped. The logs say why.");
      }
    }));

    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (!await _answers("http://127.0.0.1:$kBackendPort")) {
      if (exited) throw "The backend could not start. The logs say why.";
      if (DateTime.now().isAfter(deadline)) throw "The backend took too long to start.";
      await Future.delayed(const Duration(milliseconds: 250));
    }
  }

  Future<void> _configureServer(String server, int port) => _configure({
        "GameServer": {"ip": server, "port": "$port"}
      });

  /// LawinServer reads this file again for every match
  Future<void> _configure(Map<String, Map<String, String>> sections) async {
    final file = File(path.join(directory.path, "Config", "config.ini"));
    final original = await file.readAsString();
    var content = original;
    sections.forEach((section, values) => content = setIniValues(content, section, values));
    if (content != original) await writeSafely(file, utf8.encode(content));
  }

  Future<void> _startProxy(String address) async {
    if (address.isEmpty) throw "Enter the address of the backend first.";
    var target = Uri.parse(address.contains("://") ? address : "http://$address");
    if (target.host.isEmpty) throw "$address is not a valid address.";
    if (!target.hasPort) target = target.replace(port: kBackendPort);
    if (!await _answers("$target")) throw "The backend at ${target.host}:${target.port} doesn't answer.";

    final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, kBackendPort)
        .onError<SocketException>((_, _) => throw "Another program is using port $kBackendPort.");
    _proxy = proxy;
    final client = HttpClient()..autoUncompress = false;
    proxy.autoCompress = false;
    proxy.listen((request) => _forward(client, target, request), onDone: () => client.close(force: true));
  }

  Future<void> _forward(HttpClient client, Uri target, HttpRequest request) async {
    final response = request.response;
    try {
      final outgoing = await client.openUrl(
          request.method,
          Uri(
              scheme: target.scheme,
              host: target.host,
              port: target.port,
              path: request.uri.path,
              query: request.uri.hasQuery ? request.uri.query : null));
      outgoing.followRedirects = false;
      request.headers.forEach((name, values) {
        if (!_connectionHeaders.contains(name)) outgoing.headers.set(name, values);
      });
      outgoing.contentLength = request.contentLength;
      await outgoing.addStream(request);
      final incoming = await outgoing.close();
      response.statusCode = incoming.statusCode;
      incoming.headers.forEach((name, values) {
        if (!_connectionHeaders.contains(name)) response.headers.set(name, values);
      });
      response.contentLength = incoming.contentLength;
      await response.addStream(incoming);
    } catch (failure) {
      log("[BACKEND] ${request.method} ${request.uri.path}: $failure");
      try {
        response.statusCode = HttpStatus.badGateway;
      } catch (_) {
        // The answer had already started
      }
    }
    await response.close().catchError((_) {});
  }

  Future<bool> _answers(String url) async {
    try {
      final response = await http
          .get(Uri.parse(url).replace(path: "/fortnite/api/versioncheck"))
          .timeout(const Duration(seconds: 3));
      return response.statusCode < 500;
    } catch (_) {
      return false;
    }
  }
}

const Set<String> _connectionHeaders = {"host", "connection", "transfer-encoding", "content-length", "keep-alive"};

/// What players change stays theirs when the backend is updated
const Set<String> _kept = {"Config", "profiles", "ClientSettings"};

/// Outside of [Backend], because an isolate can't take the closure of an object that has futures
Future<void> _copyInBackground(String from, String to) => Isolate.run(() => copyBackend(from, to));

/// Copies the bundled backend to where it can write, unless that version is already there
void copyBackend(String from, String to) {
  final stamp = File(path.join(to, ".version"));
  final index = File(path.join(from, "package-lock.json")).statSync();
  final version = "${index.size} ${index.modified.millisecondsSinceEpoch}";
  if (stamp.existsSync() && stamp.readAsStringSync() == version) return;

  for (final entry in Directory(from).listSync(recursive: true, followLinks: false)) {
    if (entry is! File) continue;
    final relative = path.relative(entry.path, from: from);
    final target = File(path.join(to, relative));
    if (_kept.contains(path.split(relative).first) && target.existsSync()) continue;
    target.parent.createSync(recursive: true);
    entry.copySync(target.path);
  }
  stamp.writeAsStringSync(version);
}
