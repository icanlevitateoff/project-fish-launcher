import 'dart:async';
import 'dart:convert';
import 'dart:io';


import 'broker.dart';
import 'files.dart';
import 'log.dart';
import 'notifier.dart';

/// In the game, for players who didn't choose a name
const String kDefaultPlayerName = "ProjectFISH";

/// Every setting, saved as one JSON file
class Settings extends ChangeNotifier {
  static final Settings instance = Settings._();

  Settings._();

  Map<String, dynamic> _values = {};
  Timer? _save;

  File get _file => dataFile("settings.json");

  void load() {
    try {
      if (_file.existsSync()) _values = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
    } catch (error) {
      // Keep the damaged file for the user instead of overwriting it
      log("[SETTINGS] Cannot read ${_file.path}: $error");
      _file.renameSync("${_file.path}.broken");
    }
    _applyProton();
  }

  T get<T extends Object>(String key, T fallback) {
    final value = _values[key];
    return value is T ? value : fallback;
  }

  void set(String key, Object? value) {
    if (_values[key] == value && value is! List && value is! Map) return;
    _values[key] = value;
    _applyProton();
    notifyListeners();
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 300), flush);
  }

  void flush() {
    _save?.cancel();
    _file.parent.createSync(recursive: true);
    final temporary = File("${_file.path}.tmp")
      ..writeAsStringSync(const JsonEncoder.withIndent("  ").convert(_values), flush: true);
    temporary.renameSync(_file.path);
  }

  bool get lightMode => get("light_mode", false);
  bool get highContrast => get("high_contrast", false);

  /// Only the Konami code turns this on
  bool get wingdings => get("wingdings", false);

  String get playerName => get("player_name", kDefaultPlayerName);

  /// "server" also starts a game server here, "join" connects to someone else's
  bool get joinServer => get("play_mode", "local") == "join";
  String get serverAddress => get("server_address", "");
  String get playArguments => get("play_arguments", "");

  String get hostArguments => get("host_arguments", "");
  bool get hostHeadless => get("host_headless", true);
  bool get hostRestart => get("host_restart", true);
  /// The one address of this computer that the server listens on, or "" for all of them
  String get hostAddress => get("host_address", "").trim();
  bool get openPort => get("open_port", false);
  int get gamePort => _port("game_port", 7777);

  bool get remoteBackend => get("backend_mode", "local") == "remote";
  String get remoteBackendAddress => get("backend_address", "");
  int get xmppPort => _port("xmpp_port", 80);

  bool get developerMode => get("developer_mode", false);
  String get gameServerDll => get("game_server_dll", "");

  /// TEMPORARY experiment: which login-redirect DLL the game gets.
  /// "auth" is Project FISH's own (a Sinum fork), "tellurium" is plooshi/Tellurium.
  String get signInDll => get("sign_in_dll", "auth");
  String get signInDllFile => signInDll == "tellurium" ? "tellurium.dll" : "sinum.dll";

  int _port(String key, int fallback) {
    final value = int.tryParse(get(key, "$fallback"));
    return value == null || value < 1 || value > 65535 ? fallback : value;
  }

  void _applyProton() {
    ProtonSettings.umuRun = get("umu_run", kDefaultUmuRun);
    ProtonSettings.protonPath = get("proton_path", kDefaultProtonPath);
    ProtonSettings.prefixPath = get("prefix_path", "");
    ProtonSettings.extraEnvironment = ProtonSettings.parseEnvironment(get("environment", ""));
    ProtonSettings.developerMode = developerMode;
  }
}
