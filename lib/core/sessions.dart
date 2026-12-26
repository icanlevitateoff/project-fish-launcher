import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

import 'backend.dart';
import 'broker.dart';
import 'builds.dart';
import 'developer_log_config.dart';
import 'files.dart';
import 'game_data.dart';
import 'game_server_dll.dart';
import 'game_settings.dart';
import 'linux_os.dart';
import 'log.dart';
import 'notifier.dart';
import 'port_opener.dart';
import 'radio.dart';
import 'settings.dart';

const String kEmailDomain = "icanlevitate.xyz";

/// The game only starts with an anti-cheat token. Nothing checks it, so any well-formed one does.
const String _caldera =
    "eyJhbGciOiJFUzI1NiIsInR5cCI6IkpXVCJ9.eyJhY2NvdW50X2lkIjoiYmU5ZGE1YzJmYmVhNDQwN2IyZjQwZWJhYWQ4NTlhZDQiLCJnZW5lcmF0ZWQiOjE2Mzg3MTcyNzgsImNhbGRlcmFHdWlkIjoiMzgxMGI4NjMtMmE2NS00NDU3LTliNTgtNGRhYjNiNDgyYTg2IiwiYWNQcm92aWRlciI6IkVhc3lBbnRpQ2hlYXQiLCJub3RlcyI6IiIsImZhbGxiYWNrIjpmYWxzZX0.VAWQB67RTxhiWOxx7DBjnzDnXyyEnX7OljJm-j2d88G_WgwQ9wrE6lwMEHZHjBd1ISJdUO1UVUqkfLdU5nofBQ";

enum Role { player, server }

enum SessionState { idle, preparing, signingIn, running }

/// Splits what the user typed, keeping -Key="a b" together
List<String> splitArguments(String text) =>
    RegExp(r'(?:[^\s"]|"[^"]*")+').allMatches(text).map((match) => match[0]!).toList();

/// The game's command line. Arguments typed by the user replace ours with the same name.
List<String> gameArguments({required Role role, required String name, required String custom, bool headless = false, bool verbose = false}) {
  final own = splitArguments(custom);
  String key(String argument) => argument.split("=").first.toLowerCase();
  final replaced = own.map(key).toSet();
  final server = role == Role.server;
  return [
    for (final argument in [
      "-epicapp=Fortnite",
      "-epicenv=Prod",
      "-epiclocale=en-us",
      "-epicportal",
      "-skippatchcheck",
      "-nobe",
      "-fromfl=eac",
      "-fltoken=3db3ba5dcbd2e16703f3978d",
      "-caldera=$_caldera",
      "-AUTH_LOGIN=$name@$kEmailDomain",
      "-AUTH_PASSWORD=fish",
      "-AUTH_TYPE=epic",
      "-fishmp=${server ? "server" : "client"}",
      if (server) ...["-nosplash", "-nosound", if (headless) "-nullrhi"],
      if (verbose) "-log",
    ])
      if (!replaced.contains(key(argument))) argument,
    ...own
  ];
}

/// The arguments for running without a window that the game would ignore otherwise
List<String> argumentsToAllow(List<String> arguments) =>
    arguments.where((argument) => const {"-nullrhi", "-nosound", "-nosplash", "-log"}.contains(argument.toLowerCase())).toList();

/// What a line of the game's output means for us
enum Signal { signingIn, signedIn, noBackend, broken, closing, matchOver }

final RegExp _oneTeamLeft = RegExp(r"TeamsLeft: 1(?!\d)");

/// From season 26 on the game server only says that the match is over once everyone has seen the end.
/// Before that it says so when the last opponent dies.
bool waitsAfterMatch(String version) => (int.tryParse(version.split(".").first) ?? 0) < 26;

Signal? readSignal(String line) {
  if (line.contains("[UOnlineAccountCommon::ContinueLoggingIn]")) {
    return line.contains("(Completed)") ? Signal.signedIn : Signal.signingIn;
  }
  bool any(List<String> texts) => texts.any(line.contains);
  if (any(const ["Critical error", "when 0 bytes remain", "Pak chunk signature verification failed!", "LogWindows:Error: Fatal error!"])) {
    return Signal.broken;
  }
  if (any(const ["port 3551 failed: Connection refused", "Unable to login to Fortnite servers", "HTTP 400 response from ", "Network failure when attempting to check platform restrictions", "UOnlineAccountCommon::ForceLogout"])) {
    return Signal.noBackend;
  }
  if (line.contains("FOnlineSubsystemGoogleCommon::Shutdown()")) return Signal.closing;
  return _oneTeamLeft.hasMatch(line) ? Signal.matchOver : null;
}

/// The one game this computer plays, or the one it hosts
class Session extends ChangeNotifier {
  static final Session player = Session._(Role.player);
  static final Session server = Session._(Role.server);

  Session._(this.role) {
    if (role == Role.server) Settings.instance.addListener(_updatePort);
  }

  final Role role;
  SessionState state = SessionState.idle;
  Build? build;

  /// What is happening right now, or why it stopped
  String message = "";
  bool failed = false;

  /// The server that was started just to play on it goes away with the game
  bool stopsWithPlayer = false;

  /// Whether it starts again by itself after it stops
  bool restarting = false;

  /// The season's folder that the game saves into, while it is starting or running
  String? _savedFolder;

  final List<ProtonProcess> _processes = [];
  int _run = 0;

  /// Open from the moment the game starts until it begins to sign in. Before that it installs
  /// small content updates into a folder that two copies of the game can share.
  Completer<void>? _installing;

  void _installed() {
    _installing?.complete();
    _installing = null;
  }

  bool get active => state != SessionState.idle;

  void _set(SessionState value, String text, {bool failure = false}) {
    state = value;
    message = text;
    failed = failure;
    if (text.isNotEmpty) log("[${role.name.toUpperCase()}] $text");
    if (role == Role.server) _updatePort();
    notifyListeners();
  }

  /// The port the server started with. Changing the setting only counts for the next start.
  int? _port;

  /// The router's port is open while the server runs, and also while it restarts
  void _updatePort() {
    final wanted = (active || restarting) && Settings.instance.openPort;
    unawaited(PortOpener.instance.want(wanted ? _port : null));
  }

  Future<void> start(Build target, {String? server, int? port}) async {
    if (active) return;
    final run = ++_run;
    build = target;
    final settings = Settings.instance;
    if (role == Role.server) _port = settings.gamePort;
    try {
      final executable = target.executable(kGameExecutable);
      if (!await executable.exists()) {
        throw "${target.version} is not at ${target.directory} any more. Add its folder again.";
      }

      _set(SessionState.preparing, "Getting the game server ready");
      final dll = await prepareGameServerDll();
      if (run != _run) return;

      _set(SessionState.preparing, "Starting the backend");
      await Backend.instance.start(server: server ?? "127.0.0.1", port: port ?? settings.gamePort);
      if (run != _run) return;
      // The game asks for its stations a while after it signed in, so this doesn't hold it up
      if (role == Role.player && !settings.remoteBackend) unawaited(CarRadio.instance.update());

      _set(SessionState.preparing,
          Platform.isLinux && !ProtonBroker.instance.running ? "Starting Proton. The first time takes a few minutes" : "Starting the game");
      await ProtonBroker.instance.ensureStarted(mounts: [target.directory, dll.parent.path, toolsDirectory.path]);
      if (run != _run) return;
      if (role == Role.server && await serverListening(settings.gamePort)) {
        throw "Another program is using port ${settings.gamePort}. Close it, or change the port on the Host page.";
      }

      if (Platform.isLinux) {
        final season = await seasonOfBuild(target);
        final folder = savedFolderName(season);
        if (run != _run) return;
        final other = role == Role.player ? Session.server : player;
        bool conflict() => other._savedFolder != null && other._savedFolder != folder;
        // It was stopped, but its processes need a moment to go away
        while (conflict() && !other.active) {
          await Future.delayed(const Duration(milliseconds: 200));
          if (run != _run) return;
        }
        if (conflict()) {
          throw "${other.build!.version} is still running, and it's from another season. Stop it first, so the two don't mix up their settings.";
        }
        _savedFolder = folder;
        final saved = useSavedFolder(folder);
        await bringSharedSettings(saved);
        if (season != null && season.chapter < 4) await fixAutomaticResolution(gameSettingsFile(saved));
        await syncDeveloperLogConfig(settings.developerMode, saved);
        await skipFirstBenchmark(gameSettingsFile(saved));
        if (run != _run) return;
      }

      // NVIDIA's crash helper makes old versions crash
      final aftermath = target.executable("GFSDK_Aftermath_Lib.dll");
      if (await aftermath.exists()) await aftermath.delete();

      // The game looks for these two, but they must not do anything
      for (final helper in ["FortniteLauncher.exe", "FortniteClient-Win64-Shipping_EAC.exe"]) {
        final file = target.executable(helper);
        if (!await file.exists()) continue;
        final process = await _launch(file, const [], suspended: true);
        if (run != _run) return process.kill() ? null : null;
        _processes.add(process);
      }

      // Two copies installing at once break each other, and the game then says its files are corrupt
      final other = role == Role.player ? Session.server : player;
      if (other._installing != null) {
        _set(SessionState.preparing, other.role == Role.server ? "Waiting for the server to load its files" : "Waiting for the game to load its files");
      }
      while (other._installing != null) {
        await other._installing!.future;
        if (run != _run) return;
      }
      _installing = Completer();

      final hosting = role == Role.server;
      final noGraphics = hosting ? whyNoGraphics() : null;
      if (noGraphics != null) log("[SERVER] This computer has $noGraphics, so the server runs without graphics");
      final arguments = gameArguments(
          role: role,
          name: hosting ? "Server" : _accountName(settings.playerName),
          custom: hosting ? settings.hostArguments : settings.playArguments,
          headless: settings.hostHeadless || noGraphics != null,
          verbose: settings.developerMode);
      final game = await _launch(
          executable,
          arguments,
          allow: hosting ? argumentsToAllow(arguments) : const [],
          // Old OpenSSL crashes on newer Intel processors without this
          environment: const {"OPENSSL_ia32cap": "~0x20000000"});
      if (run != _run) {
        game.kill();
        return;
      }
      _processes.add(game);
      _watch(game, run, dll);
      await game.inject(File(path.join(toolsDirectory.path, "sinum.dll")));
      if (run == _run && state == SessionState.preparing) _set(SessionState.signingIn, "Loading and signing in");
    } catch (error) {
      if (run == _run) await stop(reason: "$error", failure: true);
    }
  }

  Future<ProtonProcess> _launch(File file, List<String> arguments, {bool suspended = false, Map<String, String>? environment, List<String> allow = const []}) =>
      ProtonProcess.start(
          executable: file,
          args: arguments,
          workingDirectory: file.parent.path,
          name: "${role.name}-${path.basenameWithoutExtension(file.path)}",
          environment: environment,
          suspended: suspended,
          allow: allow);

  void _watch(ProtonProcess game, int run, File dll) {
    var injected = false;
    void onLine(List<int> bytes) {
      final line = utf8.decode(bytes, allowMalformed: true);
      log("[${role.name.toUpperCase()}] $line");
      if (run != _run) return;
      switch (readSignal(line)) {
        case Signal.signingIn:
          _installed();
        case Signal.signedIn when !injected:
          _installed();
          injected = true;
          unawaited(_onSignedIn(game, run, dll));
        case Signal.noBackend when !injected:
          stop(reason: "The game could not sign in to the backend. The logs say more.", failure: true);
        case Signal.broken:
          stop(reason: "The game crashed. The logs say more.", failure: true);
        case Signal.closing:
          stop(reason: "");
        case Signal.matchOver when role == Role.server && Settings.instance.hostRestart:
          unawaited(_restart(run));
        default:
      }
    }

    game.stdout.listen(onLine);
    game.stderr.listen(onLine);
    unawaited(game.exitCode.then((code) {
      if (run != _run) return;
      final early = !injected;
      stop(reason: early ? "The game closed before it finished loading (code $code)." : "", failure: early);
    }));
  }

  Future<void> _onSignedIn(ProtonProcess game, int run, File dll) async {
    try {
      await game.inject(dll);
      if (run != _run) return;
      if (role == Role.player) {
        _set(SessionState.running, "Playing");
        Library.instance.countPlay(build!);
        return;
      }
      _set(SessionState.signingIn, "Loading the map");
      while (run == _run && !await serverListening(Settings.instance.gamePort)) {
        await Future.delayed(const Duration(seconds: 2));
      }
      if (run == _run) _set(SessionState.running, "Ready for players on port ${Settings.instance.gamePort}");
    } catch (error) {
      if (run == _run) await stop(reason: "$error", failure: true);
    }
  }

  Future<void> _restart(int run) async {
    final again = build!;
    if (!waitsAfterMatch(again.version)) {
      _set(SessionState.running, "Match over");
    } else {
      _set(SessionState.running, "Match over. Restarting in 15 seconds");
      await Future.delayed(const Duration(seconds: 15));
      if (run != _run) return;
    }
    final withPlayer = stopsWithPlayer;
    restarting = true;
    final stopping = stop(reason: "Restarting for the next match");
    stopsWithPlayer = withPlayer;
    final stopped = _run;
    await stopping;
    restarting = false;
    // It could have been stopped or started in the meantime
    if (_run == stopped) await start(again);
    _updatePort();
  }

  Future<void> stop({String reason = "", bool failure = false}) async {
    _run++;
    _installed();
    final processes = _processes.toList();
    _processes.clear();
    for (final process in processes) {
      process.kill();
    }
    _set(SessionState.idle, reason, failure: failure);
    if (role == Role.server) stopsWithPlayer = false;
    if (role == Role.player && server.stopsWithPlayer) unawaited(server.stop());
    final stopped = _run;
    await Future.wait(processes.map((process) => process.exitCode))
        .timeout(const Duration(seconds: 10), onTimeout: () => const []);
    // Not earlier, because the game saves into it until it is gone
    if (_run == stopped) _savedFolder = null;
  }
}

/// Stops the games, the backend and Proton
Future<void> stopEverything() async {
  await Future.wait([Session.player.stop(), Session.server.stop()]);
  await Future.wait([Backend.instance.stop(), ProtonBroker.instance.shutdown(), PortOpener.instance.want(null)])
      .timeout(const Duration(seconds: 8), onTimeout: () => const []);
  Settings.instance.flush();
}

/// The part before the @ is the player's name in the game
String _accountName(String name) {
  final clean = name.trim().replaceAll(RegExp(r'[\s@"]+'), "_");
  return clean.isEmpty ? kDefaultPlayerName : clean;
}

/// Whether something on this computer has the game server's UDP port open
Future<bool> serverListening(int port) async {
  try {
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, port, reuseAddress: false);
    socket.close();
    return false;
  } on SocketException {
    return true;
  }
}
