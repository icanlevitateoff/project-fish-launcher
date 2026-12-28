import 'dart:convert';
import 'dart:io';

import 'package:fish_launcher/core/backend.dart';
import 'package:fish_launcher/core/backend_ports.dart';
import 'package:fish_launcher/core/builds.dart';
import 'package:fish_launcher/core/downloads.dart';
import 'package:fish_launcher/core/linux_os.dart';
import 'package:fish_launcher/core/port_opener.dart';
import 'package:fish_launcher/core/radio.dart';
import 'package:fish_launcher/core/seasons.dart';
import 'package:fish_launcher/core/game_data.dart';
import 'package:fish_launcher/core/game_settings.dart';
import 'package:fish_launcher/core/sessions.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:fish_launcher/ui/konami.dart';

void main() {
  late Directory temporary;
  setUp(() => temporary = Directory.systemTemp.createTempSync("fish"));
  tearDown(() => temporary.deleteSync(recursive: true));

  void makeGame(String folder, String release, {int padding = 0}) {
    final file = File(path.join(temporary.path, folder, "FortniteGame", "Binaries", "Win64", kGameExecutable));
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync([...List.filled(padding, 0), for (final unit in release.codeUnits) ...[unit, 0], 0, 0]);
  }

  test("finds every game in a folder with its version", () {
    makeGame("a", "++Fortnite+Release-26.30-CL-28688692");
    makeGame("deep/er/b", "4.20.0-4008490+++Fortnite+Release-3.5");
    makeGame("Fortnite 7.40", "nothing");
    final versions = findBuilds(temporary.path).map((build) => build.version).toList()..sort(compareVersions);
    expect(versions, ["3.5", "7.40", "26.30"]);
  });

  test("finds a version that is split between two reads", () {
    makeGame("a", "++Fortnite+Release-10.40-CL-9380822", padding: (8 << 20) + 236);
    expect(findBuilds(temporary.path).single.version, "10.40");
  });

  test("sorts versions by number", () {
    expect(["10.40", "4.5", "4.10", "4.1"]..sort(compareVersions), ["4.1", "4.5", "4.10", "10.40"]);
  });

  test("typed arguments replace ours and keep their quotes", () {
    final arguments = gameArguments(role: Role.server, name: "Server", custom: '-epiclocale=fr -Title="a b" -NullRHI', headless: true);
    expect(arguments.where((argument) => argument.toLowerCase().startsWith("-epiclocale")), ["-epiclocale=fr"]);
    expect(arguments.where((argument) => argument.toLowerCase() == "-nullrhi"), ["-NullRHI"]);
    expect(arguments, contains('-Title="a b"'));
    expect(arguments, contains("-fishmp=server"));
    expect(argumentsToAllow(arguments), ["-nosplash", "-nosound", "-NullRHI"]);
  });

  test("the server gets its address and port, and the game accepts the address", () {
    final arguments = gameArguments(role: Role.server, name: "Server", custom: "", address: "192.168.1.20", port: 7778);
    expect(arguments, containsAll(["-multihome=192.168.1.20", "-port=7778"]));
    expect(argumentsToAllow(arguments), ["-nosplash", "-nosound", "-multihome"]);
    expect(gameArguments(role: Role.server, name: "Server", custom: "").join(" "), isNot(contains("-multihome")));
  });

  test("a port that is taken on one address", () async {
    final socket = await RawDatagramSocket.bind("127.0.0.1", 0);
    expect(await serverListening(socket.port, "127.0.0.1"), isTrue);
    expect(await serverListening(socket.port), Platform.isWindows ? anything : isTrue);
    final closed = socket.drain<void>();
    socket.close();
    await closed;
    expect(await serverListening(socket.port, "127.0.0.1"), isFalse);
    expect(await ownAddresses(), contains("127.0.0.1"));
  });

  test("reads what the game prints", () {
    expect(readSignal("LogOnline: [UOnlineAccountCommon::ContinueLoggingIn] Login: (Completed)"), Signal.signedIn);
    expect(readSignal("LogOnlineAccount: [UOnlineAccountCommon::ContinueLoggingIn] Login: Signing in to Epic services... (LoggingIn)"), Signal.signingIn);
    expect(readSignal("TeamsLeft: 1"), Signal.matchOver);
    expect(readSignal("TeamsLeft: 12"), isNull);
    expect(waitsAfterMatch("4.5"), isTrue);
    expect(waitsAfterMatch("25.30"), isTrue);
    expect(waitsAfterMatch("26.30"), isFalse);
    expect(readSignal("LogFortniteEarlyStartupPatcher: Display: HandleError: MissingRequiredShadersError"), Signal.noDirectX12);
    expect(readSignal("LogInit: hello"), isNull);
  });

  test("a crash that the game didn't write down still counts", () {
    expect(exitReason(0, loaded: true), isEmpty);
    expect(exitReason(0xC0000005, loaded: true), "The game crashed (code 0xC0000005). The logs may say more.");
    expect(exitReason(-1073741819, loaded: true), contains("0xC0000005"));
    expect(exitReason(-1, loaded: true), contains("closed unexpectedly (code -1)"));
    expect(exitReason(3, loaded: true), contains("closed unexpectedly (code 3)"));
    expect(exitReason(0, loaded: false), contains("before it finished loading (code 0)"));
    expect(exitReason(0, loaded: false, noDirectX12: true), contains("Start it again"));
  });

  test("changes only the ini values it should", () {
    const ini = "# note\n[GameServer]\nip=127.0.0.1\nport=7777\n\n[XMPP]\nport=80\n";
    final changed = setIniValues(ini, "GameServer", {"ip": "203.0.113.7", "port": "7000"});
    expect(changed, "# note\n[GameServer]\nip=203.0.113.7\nport=7000\n\n[XMPP]\nport=80\n");
    expect(setIniValues("[A]\nx=1", "B", {"y": "2"}), "[A]\nx=1\n\n[B]\ny=2");
  });

  test("the graphics test is only skipped when it has not run", () async {
    final file = File(path.join(temporary.path, "new", "GameUserSettings.ini"));
    await skipFirstBenchmark(file);
    expect(file.readAsStringSync(), contains("[/Script/FortniteGame.FortGameUserSettings]\nInitialBenchmarkState=1"));
    file.writeAsStringSync("[/Script/FortniteGame.FortGameUserSettings]\r\nA=1\r\nInitialBenchmarkState=-1\r\n[ScalabilityGroups]\r\nB=2\r\n");
    await skipFirstBenchmark(file);
    expect(file.readAsStringSync(), "[/Script/FortniteGame.FortGameUserSettings]\nA=1\nInitialBenchmarkState=1\n[ScalabilityGroups]\nB=2\n");
    const measured = "[/Script/FortniteGame.FortGameUserSettings]\r\nInitialBenchmarkState=2\r\n";
    file.writeAsStringSync(measured);
    await skipFirstBenchmark(file);
    expect(file.readAsStringSync(), measured);
  });

  test("old versions don't get the automatic 3D resolution", () async {
    final file = File(path.join(temporary.path, "GameUserSettings.ini"));
    await fixAutomaticResolution(file);
    expect(file.existsSync(), false);
    for (final (before, after) in [("0", "100.000000"), ("0.000000", "100.000000"), ("75.000000", "75.000000"), ("100.000000", "100.000000")]) {
      file.writeAsStringSync("[A]\r\nx=0\r\n[ScalabilityGroups]\r\nsg.ResolutionQuality=$before\r\nsg.ShadowQuality=0\r\n");
      await fixAutomaticResolution(file);
      expect(file.readAsLinesSync(), containsAllInOrder(["x=0", "sg.ResolutionQuality=$after", "sg.ShadowQuality=0"]));
    }
  });

  test("updating the backend keeps the player's files", () {
    final from = path.join(temporary.path, "from"), to = path.join(temporary.path, "to");
    void write(String root, String name, String text) =>
        (File(path.join(root, name))..parent.createSync(recursive: true)).writeAsStringSync(text);
    write(from, "package-lock.json", "1");
    write(from, "index.js", "new");
    write(from, "Config/config.ini", "default");
    write(to, "index.js", "old");
    write(to, "Config/config.ini", "mine");
    copyBackend(from, to);
    expect(File(path.join(to, "index.js")).readAsStringSync(), "new");
    expect(File(path.join(to, "Config/config.ini")).readAsStringSync(), "mine");
  });

  test("the Konami code works once per entry and only in full", () {
    var entered = 0;
    final code = KonamiCode(() => entered++);
    bool press(LogicalKeyboardKey key) =>
        code.onKey(KeyDownEvent(physicalKey: PhysicalKeyboardKey.keyA, logicalKey: key, timeStamp: Duration.zero));
    const up = LogicalKeyboardKey.arrowUp, down = LogicalKeyboardKey.arrowDown;
    const left = LogicalKeyboardKey.arrowLeft, right = LogicalKeyboardKey.arrowRight;
    const b = LogicalKeyboardKey.keyB, a = LogicalKeyboardKey.keyA;
    // One up too many at the start still counts
    final handled = [up, up, up, down, down, left, right, left, right, b, a].map(press).toList();
    expect(entered, 1);
    expect(handled, [...List.filled(9, false), true, true]);
    expect([b, a, up, up, down, down, left, right, left, b, a].map(press), everyElement(isFalse));
    expect(entered, 1);
  });

  test("versions with an anti-cheat that blocks us are recognized", () {
    expect(["21.20", "21.20.1", "21.50", "21.51", "22.00", "22.20", "Fortnite 22.20"].map(whyUnsupported), everyElement(kByfronReason));
    expect(["30.10", "31.00", "Fortnite 32.11", "40.00"].map(whyUnsupported), everyElement(kEasyAntiCheatReason));
    expect(["2.12", "21.00", "21.10", "22.30", "22.40", "26.30", "30.00", "My favourite"].map(whyUnsupported), everyElement(isNull));
  });

  test("only versions above 30.00 and those with Byfron are experimental", () {
    bool experimental(String version) => CatalogEntry(version, const []).experimental;
    expect(["1.8", "9.41", "26.30", "30.00"].any(experimental), isFalse);
    expect(["21.20", "22.20", "30.10", "31.00", "40.00"].every(experimental), isTrue);
  });

  test("versions can be sorted by number and by how often they were played", () {
    final builds = [
      for (final (version, plays) in [("10.40", 0), ("4.5", 2), ("26.30", 7), ("7.30", 0)])
        Build.fromJson(Build(directory: "/games/$version", version: version, plays: plays).toJson())
    ];
    List<String> sorted(BuildOrder order) => [for (final build in order.sort(builds)) build.version];
    expect(sorted(BuildOrder.oldest), ["4.5", "7.30", "10.40", "26.30"]);
    expect(sorted(BuildOrder.newest), ["26.30", "10.40", "7.30", "4.5"]);
    expect(sorted(BuildOrder.played), ["26.30", "4.5", "10.40", "7.30"]);
  });

  test("versions belong to a chapter and season", () {
    String? label(String version) => switch (seasonFor(version)) {
          null => null,
          final season => SeasonFilter(season.chapter, season.name).label
        };
    expect(label("1.7.2"), "Chapter 1, Pre-season");
    expect(label("1.8.0"), "Chapter 1, Season 1");
    expect(label("1.10.0"), "Chapter 1, Season 1");
    expect(label("1.11.0"), "Chapter 1, Season 2");
    expect(label("2.5.0"), "Chapter 1, Season 2");
    expect(label("10.40"), "Chapter 1, Season X");
    expect(label("26.30"), "Chapter 4, Season 4");
    expect(label("27.11 with mods"), "Chapter 4, Season OG");
    expect(label("99.00"), null);
    expect(label("My favourite"), null);
    expect(const SeasonFilter(1).matches("4.5"), true);
    expect(const SeasonFilter(1).matches("11.00"), false);
    expect(const SeasonFilter(null).matches("My favourite"), true);
    expect(chaptersOf(["26.30", "12.41", "Mine", "11.31", "11.00"]), {
      2: ["Season 1", "Season 2"],
      4: ["Season 4"],
      null: <String>[]
    });
  });

  test("every version to download has a season", () {
    final catalog = jsonDecode(File("assets/versions.json").readAsStringSync()) as List;
    expect([for (final entry in catalog) if (seasonFor(entry["version"]) == null) entry["version"]], isEmpty);
  });

  test("every season has its own folder name", () async {
    String folder(String version) => savedFolderName(seasonFor(version));
    expect(folder("1.7.2"), "Saved_c1preseason");
    expect(folder("10.40"), "Saved_c1sx");
    expect(folder("26.30"), "Saved_c4s4");
    expect(folder("27.11"), "Saved_c4sog");
    expect(folder("99.00"), "Saved_shared");
    final catalog = jsonDecode(File("assets/versions.json").readAsStringSync()) as List;
    final seasons = {for (final entry in catalog) folder(entry["version"]): seasonFor(entry["version"])};
    expect({for (final season in seasons.values) "${season!.chapter} ${season.name}"}, hasLength(seasons.length));
    expect((await seasonOfBuild(const Build(directory: "/games/26.30-CL-28688692", version: "Favourite")))?.name, "Season 4");
  });

  test("the game's folder switches between seasons and nothing gets lost", () async {
    final data = Directory(path.join(temporary.path, "FortniteGame"));
    // What the game sees
    final settings = gameSettingsFile(Directory(path.join(data.path, "Saved")));
    settings
      ..parent.createSync(recursive: true)
      ..writeAsStringSync("shared");

    await bringSharedSettings(useSavedFolder("Saved_c4s4", data: data));
    expect(settings.readAsStringSync(), "shared", reason: "a season begins with the old settings");
    settings.writeAsStringSync("mine for 26");
    await bringSharedSettings(useSavedFolder("Saved_c1sx", data: data));
    expect(settings.readAsStringSync(), "shared");
    settings.writeAsStringSync("mine for 10");
    for (final (folder, text) in [("Saved_c4s4", "mine for 26"), ("Saved_c4s4", "mine for 26"), ("Saved_c1sx", "mine for 10"), (kSharedFolder, "shared")]) {
      await bringSharedSettings(useSavedFolder(folder, data: data));
      expect(settings.readAsStringSync(), text);
    }

    // The prefix was made anew or an old launcher was used
    Link(path.join(data.path, "Saved")).deleteSync();
    settings
      ..parent.createSync(recursive: true)
      ..writeAsStringSync("another");
    useSavedFolder("Saved_c4s4", data: data);
    expect(settings.readAsStringSync(), "mine for 26");
    expect(gameSettingsFile(Directory(path.join(data.path, "Saved_shared_2"))).readAsStringSync(), "another");
  });

  test("a manifest is a name in the usual archive or a full address", () {
    String? address(String? manifest) => DownloadSource("Epic Games", manifest: manifest).manifestAddress;
    expect(address(null), null);
    expect(address("abc"), allOf(startsWith("https://"), endsWith("/abc.manifest")));
    expect(address("https://example.com/abc.manifest"), "https://example.com/abc.manifest");
  });

  test("a version gets its own folder, and picking that folder again continues in it", () {
    expect(downloadDirectory("27.11", "/games"), "/games/Fortnite 27.11");
    expect(downloadDirectory("27.11", "/games/Fortnite 27.11"), "/games/Fortnite 27.11");
    expect(downloadDirectory("7.30", "/games/Fortnite 27.11"), "/games/Fortnite 7.30");
  });

  test("every download has a version and an address", () {
    final entries = jsonDecode(File("assets/versions.json").readAsStringSync()) as List;
    expect(entries.length, greaterThan(150));
    expect(entries.map((entry) => entry["version"]).toSet().length, entries.length);
    for (final entry in entries) {
      final sources = CatalogEntry.fromJson(entry).sources;
      expect(sources, isNotEmpty);
      // FISH's order. The others can follow in any.
      const order = ["Reboot", "Epic Games"];
      final first = sources.map((source) => source.name).where(order.contains).toList();
      expect(first, order.where(first.contains));
      expect(sources.take(first.length).map((source) => source.name), first);
      expect(sources.map((source) => source.partialName).toSet(), hasLength(sources.length));
      for (final source in sources) {
        expect(source.archive?.scheme ?? Uri.parse(source.manifestAddress!).scheme, "https");
        expect(source.manifest != null && source.archive != null, isFalse);
        expect(source.size, greaterThan(1000000000));
        expect(source.hqArchive != null, source.archive != null && source.hasHq);
      }
    }
  });

  test("a graphics card is one that can render", () {
    final dev = Directory.systemTemp.createTempSync("fish-dev");
    addTearDown(() => dev.deleteSync(recursive: true));
    expect(hasGpu(dev), isFalse);
    File("${dev.path}/dri/card0").createSync(recursive: true);
    File("${dev.path}/nvidiactl").createSync();
    expect(hasGpu(dev), isFalse);
    final nvidia = File("${dev.path}/nvidia0")..createSync();
    expect(hasGpu(dev), isTrue);
    nvidia.deleteSync();
    File("${dev.path}/dri/renderD128").createSync();
    expect(hasGpu(dev), isTrue);
  });

  test("folders with songs are radio stations", () async {
    for (final file in ["b.mp3", "A.ogg", "cover.jpg", "Synths/one.flac", "Empty/notes.txt"]) {
      File("${temporary.path}/$file").createSync(recursive: true);
    }
    final stations = await findStations(temporary);
    expect([for (final station in stations) station.title], ["My radio", "Synths"]);
    expect([for (final song in stations.first.songs) path.basename(song.path)], ["A.ogg", "b.mp3"]);
    expect(stations.first.id, matches(RegExp(r"^[A-Za-z]{18}$")));
    expect(stations.first.id, isNot(stations.last.id));
    expect(await findStations(Directory("${temporary.path}/none")), isEmpty);
  });

  test("the router is the one with the lowest metric", () {
    const linux = "Iface\tDestination\tGateway \tFlags\tRefCnt\tUse\tMetric\tMask\t\tMTU\tWindow\tIRTT\n"
        "tun0\t00000000\t00000000\t0001\t0\t0\t50\t00000000\t0\t0\t0\n"
        "wlan0\t00000000\t0100A8C0\t0003\t0\t0\t600\t00000000\t0\t0\t0\n"
        "eth0\t00000000\tFE01A8C0\t0003\t0\t0\t100\t00000000\t0\t0\t0\n"
        "eth0\t0001A8C0\t00000000\t0001\t0\t0\t100\t00FFFFFF\t0\t0\t0\n";
    final route = parseLinuxRoute(linux)!;
    expect((route.interface, route.router.address), ("eth0", "192.168.1.254"));
    expect(parseLinuxRoute("Iface\tDestination\n"), isNull);

    const windows = "Aktive Routen:\r\n     Netzwerkziel    Netzwerkmaske          Gateway    Schnittstelle Metrik\r\n"
        "          0.0.0.0          0.0.0.0      192.168.1.1     192.168.1.20     35\r\n"
        "          0.0.0.0          0.0.0.0      192.168.1.1     192.168.1.30     25\r\n";
    expect(parseWindowsRoute(windows)!.self.address, "192.168.1.30");
  });

  test("addresses that players can't reach", () {
    for (final address in ["10.0.0.1", "192.168.0.1", "172.20.1.1", "100.64.0.1", "0.0.0.0"]) {
      expect(isPublic(InternetAddress(address)), isFalse, reason: address);
    }
    for (final address in ["8.8.8.8", "172.32.0.1", "100.128.0.1"]) {
      expect(isPublic(InternetAddress(address)), isTrue, reason: address);
    }
  });

  test("only the router itself can be told to open a port", () {
    String description(String control) => """
<root><URLBase>http://192.168.1.1:5000/</URLBase><service><serviceType>urn:schemas-upnp-org:service:Layer3Forwarding:1</serviceType>
<controlURL>/other</controlURL></service><service>
<serviceType>urn:schemas-upnp-org:service:WANIPConnection:1</serviceType><controlURL>$control</controlURL></service></root>""";
    final location = Uri.parse("http://192.168.1.1:5000/rootDesc.xml");
    final service = findUpnpService(description("/ctl/IPConn"), location)!;
    expect(service.type, "urn:schemas-upnp-org:service:WANIPConnection:1");
    expect("${service.control}", "http://192.168.1.1:5000/ctl/IPConn");
    expect(findUpnpService(description("http://192.168.1.9/ctl"), location), isNull);
  });

  test("a song's length comes from what ffmpeg says, not from the song's own text", () {
    expect(songLength("[info]   Duration: 01:02:03.50, start: 0.025057, bitrate: 64 kb/s"), 3723.5);
    expect(songLength("[info]     comment         : Duration: 01:00:00"), isNull);
    expect(songLength("[info]   Duration: N/A, bitrate: N/A"), isNull);
  });

  test("the game gets a stream's manifest inside a compressed file", () {
    final file = streamInfo("Station", streamManifest(12.5), 12.5);
    expect(ascii.decode(file.sublist(0, 4)), "blul");
    final text = zlib.decode(file.sublist(8));
    expect(ByteData.sublistView(file, 4, 8).getUint32(0), text.length);
    final playlist = (jsonDecode(utf8.decode(text))["playlists"] as List).first;
    expect(playlist["url"], "http://127.0.0.1:3551/Station/main.mpd");
    expect(playlist["data"], contains('mediaPresentationDuration="PT12.500S"'));
  });
}
