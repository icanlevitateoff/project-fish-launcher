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

/// What tests itself, see test_run.dart: a server without players, or a player's game that plays on a normal server
enum TestKind { server, player }

enum SessionState { idle, preparing, signingIn, running }

/// Splits what the user typed, keeping -Key="a b" together
List<String> splitArguments(String text) =>
    RegExp(r'(?:[^\s"]|"[^"]*")+').allMatches(text).map((match) => match[0]!).toList();

/// The game's command line. Arguments typed by the user replace ours with the same name.
List<String> gameArguments(
    {required Role role, required String name, required String custom, bool headless = false, TestKind? test, bool verbose = false, String address = "", int? port}) {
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
      if (server) ...["-nosplash", "-nosound", if (headless) "-nullrhi", if (test == TestKind.server) "-fishtest", if (address.isNotEmpty) "-multihome=$address", if (port != null) "-port=$port"]
      else if (test == TestKind.player) "-fishplaytest",
      if (verbose) "-log",
    ])
      if (!replaced.contains(key(argument))) argument,
    ...own
  ];
}

/// The arguments for a server that the game would ignore otherwise. Only their names matter to it.
List<String> argumentsToAllow(List<String> arguments) => arguments
    .map((argument) => argument.split("=").first)
    .where((name) => const {"-nullrhi", "-nosound", "-nosplash", "-log", "-multihome"}.contains(name.toLowerCase()))
    .toList();

/// What a line of the game's output means for us
enum Signal { signingIn, signedIn, noBackend, broken, closing, matchOver, noDirectX12 }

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
  if (line.contains("HandleError: MissingRequiredShadersError")) return Signal.noDirectX12;
  if (line.contains("FOnlineSubsystemGoogleCommon::Shutdown()")) return Signal.closing;
  return _oneTeamLeft.hasMatch(line) ? Signal.matchOver : null;
}

/// Why a game that nobody stopped is gone, or nothing if it closed normally. Not every crash gets into
/// the game's output, but Windows' own errors, such as 0xC0000005, end up in the exit code.
/// Without its DirectX 12 files, which common copies of 30.00 lack, the game changes its own setting to
/// DirectX 11 and closes.
String exitReason(int code, {required bool loaded, bool noDirectX12 = false}) {
  if (noDirectX12 && !loaded) {
    return "This copy of the game has no DirectX 12 files, so it closes and switches to DirectX 11. Start it again.";
  }
  // -1 is ours, for when the game runner is gone too
  final crashed = code != -1 && code.toUnsigned(32) >= 0xC0000000;
  final text = crashed ? "code 0x${code.toUnsigned(32).toRadixString(16).toUpperCase()}" : "code $code";
  if (!loaded) return "The game closed before it finished loading ($text).";
  if (code == 0) return "";
  return "The game ${crashed ? "crashed" : "closed unexpectedly"} ($text). The logs may say more.";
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

  /// How much of a download that [message] is about is there, from 0 to 1
  double? progress;

  /// The server that was started just to play on it goes away with the game
  bool stopsWithPlayer = false;

  /// The test it's part of. The server then doesn't open the router's port or restart by itself.
  TestKind? testing;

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
    progress = null;
    if (text.isNotEmpty) log("[${role.name.toUpperCase()}] $text");
    if (role == Role.server) _updatePort();
    notifyListeners();
  }

  void _downloading(String text, int received, int total) {
    if (message != text) _set(SessionState.preparing, text);
    final percent = total > 0 ? received * 100 ~/ total : 0;
    if (progress == percent / 100) return;
    progress = percent / 100;
    notifyListeners();
  }

  /// The port and address the server started with. Changing the settings only counts for the next start.
  int? _port;
  String _address = "";

  /// Whether something still uses that port, which the server's process does for a moment after it was stopped
  Future<bool> get portTaken async => _port != null && await serverListening(_port!, _address);

  /// The router's port is open while the server runs, and also while it restarts
  void _updatePort() {
    final wanted = (active || restarting) && testing == null && Settings.instance.openPort;
    unawaited(PortOpener.instance.want(wanted ? _port : null, _address));
  }

  Future<void> start(Build target, {String? server, int? port, TestKind? test}) async {
    if (active) return;
    testing = test;
    final run = ++_run;
    build = target;
    final settings = Settings.instance;
    if (role == Role.server) {
      // The player that tests itself always joins 127.0.0.1:7777
      _port = test == TestKind.player ? 7777 : settings.gamePort;
      _address = test == TestKind.player ? "" : settings.hostAddress;
    }
    // The server on this computer, if there's no other one to join
    final own = Session.server.active ? Session.server._address : settings.hostAddress;
    server ??= own.isEmpty ? "127.0.0.1" : own;
    port ??= Session.server.active ? Session.server._port : settings.gamePort;
    try {
      final executable = target.executable(kGameExecutable);
      if (!await executable.exists()) {
        throw "${target.version} is not at ${target.directory} any more. Add its folder again.";
      }

      if (role == Role.server && _address.isNotEmpty) {
        final addresses = await ownAddresses();
        if (run != _run) return;
        if (!addresses.containsKey(_address)) {
          throw "This computer doesn't have the address $_address. Choose another one on the Host page.";
        }
      }

      _set(SessionState.preparing, "Getting the game server ready");
      final dll = await prepareGameServerDll(onProgress: (received, total, {required update}) {
        if (run == _run) _downloading(update ? "Downloading a game server update" : "Downloading the game server", received, total);
      });
      if (run != _run) return;

      _set(SessionState.preparing, "Starting the backend");
      await Backend.instance.start(server: server, port: port!);
      if (run != _run) return;
      // The game asks for its stations a while after it signed in, so this doesn't hold it up
      if (role == Role.player && !settings.remoteBackend) unawaited(CarRadio.instance.update());

      _set(SessionState.preparing,
          Platform.isLinux && !ProtonBroker.instance.running ? "Starting Proton. The first time takes a few minutes" : "Starting the game");
      await ProtonBroker.instance.ensureStarted(mounts: [target.directory, dll.parent.path, toolsDirectory.path]);
      if (run != _run) return;
      if (role == Role.server && await serverListening(_port!, _address)) {
        throw "Another program is using port $_port. Close it, or change the port on the Host page.";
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
          headless: settings.hostHeadless || testing != null || noGraphics != null,
          test: testing,
          verbose: settings.developerMode,
          address: _address,
          port: _port);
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
      await game.inject(File(path.join(toolsDirectory.path, settings.signInDllFile)));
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
    var noDirectX12 = false;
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
        case Signal.noDirectX12:
          noDirectX12 = true;
        case Signal.closing:
          stop(reason: "");
        case Signal.matchOver when role == Role.server && testing == null && Settings.instance.hostRestart:
          unawaited(_restart(run));
        default:
      }
    }

    game.stdout.listen(onLine);
    game.stderr.listen(onLine);
    unawaited(game.exitCode.then((code) {
      if (run != _run) return;
      log("[${role.name.toUpperCase()}] The game exited with code $code");
      final reason = exitReason(code, loaded: injected, noDirectX12: noDirectX12);
      stop(reason: reason, failure: reason.isNotEmpty);
    }));
  }

  Future<void> _onSignedIn(ProtonProcess game, int run, File dll) async {
    try {
      await game.inject(dll);
      if (run != _run) return;
      if (role == Role.player) {
        _set(SessionState.running, "Playing");
        if (testing == null) Library.instance.countPlay(build!);
        return;
      }
      _set(SessionState.signingIn, "Loading the map");
      while (run == _run && !await serverListening(_port!, _address)) {
        await Future.delayed(const Duration(seconds: 2));
      }
      if (run != _run) return;
      _set(SessionState.running, "Ready for players on ${_address.isEmpty ? "port $_port" : "$_address:$_port"}");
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

/// This computer's IPv4 addresses, with the names of their network interfaces
Future<Map<String, String>> ownAddresses() async => {
      for (final interface in await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: true, includeLinkLocal: true))
        for (final address in interface.addresses) address.address: interface.name
    };

/// Whether something on this computer has the game server's UDP port open, on [address] or on any
Future<bool> serverListening(int port, [String address = ""]) async {
  try {
    final socket = await RawDatagramSocket.bind(address.isEmpty ? InternetAddress.anyIPv4 : address, port, reuseAddress: false);
    // The port is only free again once the stream ends, and the game may want it right away
    final closed = socket.drain<void>();
    socket.close();
    await closed;
    return false;
  } on SocketException {
    return true;
  }
}
