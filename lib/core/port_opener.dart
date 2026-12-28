import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'log.dart';
import 'notifier.dart';

/// NAT-PMP and PCP share this one
const int _pmpPort = 5351;
const int _udp = 17;
const String _description = "Project FISH Launcher";

/// Not 0, which would mean for ever: if the launcher crashes, the router closes the port by itself
const Duration _lease = Duration(hours: 1);

/// How this computer reaches the router
typedef Route = ({InternetAddress router, InternetAddress self});

/// A port that the router sends on to this computer
class PortMapping {
  final String protocol;
  final InternetAddress? publicAddress;

  /// Usually the one we asked for, but NAT-PMP and PCP may choose another
  final int publicPort;

  /// How long the router keeps it open. Null if it does until it's closed.
  final Duration? lease;
  final Future<void> Function() close;

  const PortMapping(this.protocol, this.publicAddress, this.publicPort, this.lease, this.close);

  /// Whether the address is one that the internet can't reach: the router is behind another one,
  /// or the provider shares an address between customers
  bool get unreachable => publicAddress != null && !isPublic(publicAddress!);
}

const String _unreachable = "Players on the internet can't reach your router: there is another router in front of it, "
    "or your internet provider shares your address with other customers. Forwarding the port doesn't help with that.";

bool isPublic(InternetAddress address) {
  final [a, b, _, _] = address.rawAddress;
  return !(a == 0 ||
      a == 10 ||
      a == 127 ||
      a == 100 && b >= 64 && b < 128 ||
      a == 169 && b == 254 ||
      a == 172 && b >= 16 && b < 32 ||
      a == 192 && b == 168);
}

/// Asks the router to let players in while the game server runs
class PortOpener extends ChangeNotifier {
  static final PortOpener instance = PortOpener._();

  PortOpener._();

  String message = "";

  /// Whether the port is open. Null while that isn't known.
  bool? open;

  /// What friends type to join, once the port is open
  String? address;

  int? _wanted;
  String _address = "";
  PortMapping? _mapping;
  Timer? _renewal;
  void Function()? _stopListening;
  Future<void> _work = Future.value();

  /// Opens [port], or closes the one that is open if it's null. [address] is the only one the server listens on, or "".
  Future<void> want(int? port, [String address = ""]) {
    if (port == _wanted) return _work;
    _wanted = port;
    _address = address;
    return _work = _work.then((_) => _apply(port));
  }

  void _set(String text, {bool? open, String? address}) {
    message = text;
    this.open = open;
    this.address = address;
    if (text.isNotEmpty) log("[PORT] $text");
    notifyListeners();
  }

  Future<void> _apply(int? port) async {
    _renewal?.cancel();
    _stopListening?.call();
    _stopListening = null;
    final old = _mapping;
    _mapping = null;
    if (old != null) {
      try {
        await old.close().timeout(const Duration(seconds: 3));
        log("[PORT] Closed it again");
      } catch (error) {
        log("[PORT] The router didn't close it: $error");
      }
    }
    if (port != _wanted) return;
    if (port == null) return _set("");
    _set("Asking your router to open port $port");
    await _open(port);
  }

  Future<void> _open(int port) async {
    PortMapping? mapping;
    Object? problem;
    try {
      mapping = await openPort(port, _address);
    } catch (error) {
      problem = error;
    }
    _stopListening?.call();
    _stopListening = null;
    if (mapping != null) _mapping = mapping; // Even if it isn't wanted any more: then the next step closes it
    if (port != _wanted) return;

    if (mapping == null) {
      _set("$problem", open: false);
    } else if (mapping.unreachable) {
      _set(_unreachable, open: false);
    } else {
      final public = mapping.publicAddress?.address;
      _set("Port ${mapping.publicPort} is open in your router (${mapping.protocol})",
          open: true, address: public == null ? null : "$public:${mapping.publicPort}");
    }
    // The router forgets it when it restarts, so this also happens if it says that it doesn't end
    final again = mapping == null ? const Duration(minutes: 5) : (mapping.lease ?? _lease) ~/ 2;
    void retry() => _work = _work.then((_) async {
          if (port == _wanted) await _open(port);
        });
    _renewal = Timer(again, retry);
    if (mapping != null) return;
    try {
      final route = await findRoute();
      if (route == null) return;
      final stop = await _awaitAnnouncement(route, () {
        _renewal?.cancel();
        retry();
      });
      if (port != _wanted) return stop();
      _stopListening = stop;
    } catch (error) {
      log("[PORT] Cannot wait for the router to announce itself: $error");
    }
  }
}

/// Opens [port] for UDP with the first of PCP, NAT-PMP and UPnP that the router knows
Future<PortMapping> openPort(int port, [String address = ""]) async {
  final route = await findRoute();
  if (route == null) throw "This computer isn't connected to a router, so the launcher can't open the port.";
  if (address.isNotEmpty && address != route.self.address) {
    throw "The server only listens on $address, but your router reaches this computer at ${route.self.address}. "
        "Choose that one or every address.";
  }
  final problems = <String>[];
  for (final attempt in [_openWithPcp, _openWithNatPmp, _openWithUpnp]) {
    try {
      final mapping = await attempt(route, port);
      if (mapping != null) return mapping;
    } catch (error) {
      if (error == _unreachable) rethrow;
      problems.add("$error");
      log("[PORT] $error");
    }
  }
  throw problems.isEmpty
      ? "Your router didn't answer. Its UPnP may be off, or this computer's firewall holds back the answer. "
          "Allow UDP from ${route.router.address} in the firewall, or forward UDP port $port to this computer in the router."
      : "Your router didn't open the port: ${problems.join(", ")}. Forward UDP port $port to this computer in its settings.";
}

/// The way to the internet, past VPNs without a router of their own
Future<Route?> findRoute() async {
  try {
    if (Platform.isWindows) {
      return parseWindowsRoute((await Process.run("route", ["print", "-4", "0.0.0.0"])).stdout as String);
    }
    final found = parseLinuxRoute(await File("/proc/net/route").readAsString());
    if (found == null) return null;
    for (final interface in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      if (interface.name == found.interface) return (router: found.router, self: interface.addresses.first);
    }
  } catch (error) {
    log("[PORT] Cannot find the router: $error");
  }
  return null;
}

/// Reads /proc/net/route, where addresses are numbers in the processor's byte order
({String interface, InternetAddress router})? parseLinuxRoute(String table) {
  ({String interface, InternetAddress router})? best;
  var lowest = 1 << 32;
  for (final line in const LineSplitter().convert(table).skip(1)) {
    final fields = line.trim().split(RegExp(r"\s+"));
    if (fields.length < 8 || fields[1] != "00000000" || fields[7] != "00000000" || fields[2] == "00000000") continue;
    final metric = int.parse(fields[6]);
    if (metric >= lowest) continue;
    lowest = metric;
    final number = ByteData(4)..setUint32(0, int.parse(fields[2], radix: 16), Endian.little);
    best = (interface: fields[0], router: InternetAddress.fromRawAddress(number.buffer.asUint8List()));
  }
  return best;
}

/// Reads "route print", whose words are in the system's language but whose rows aren't
Route? parseWindowsRoute(String table) {
  Route? best;
  var lowest = 1 << 32;
  final row = RegExp(r"^\s*0\.0\.0\.0\s+0\.0\.0\.0\s+([\d.]+)\s+([\d.]+)\s+(\d+)\s*$", multiLine: true);
  for (final match in row.allMatches(table)) {
    final metric = int.parse(match[3]!);
    if (metric >= lowest) continue;
    lowest = metric;
    best = (router: InternetAddress(match[1]!), self: InternetAddress(match[2]!));
  }
  return best;
}

/// Sends [request] to the router until it answers. Null if it doesn't.
Future<Uint8List?> _ask(Route route, Uint8List request, bool Function(Uint8List answer) isAnswer) async {
  final socket = await RawDatagramSocket.bind(route.self, 0);
  final answer = Completer<Uint8List?>();
  void finish([Uint8List? data]) {
    if (!answer.isCompleted) answer.complete(data);
  }

  socket.listen((event) {
    if (event != RawSocketEvent.read) return;
    final packet = socket.receive();
    if (packet != null && packet.address == route.router && isAnswer(packet.data)) finish(packet.data);
    // A router without it can say that nothing listens there
  }, onError: (_) => finish());
  try {
    for (final wait in const [250, 500, 1000]) {
      if (answer.isCompleted) break;
      socket.send(request, route.router, _pmpPort);
      await Future.any([answer.future, Future.delayed(Duration(milliseconds: wait))]);
    }
    finish();
    return await answer.future;
  } finally {
    socket.close();
  }
}

/// PCP, RFC 6887
Future<PortMapping?> _openWithPcp(Route route, int port) async {
  final random = Random.secure();
  final nonce = List.generate(12, (_) => random.nextInt(256));
  Future<Uint8List?> map(int publicPort, int seconds) =>
      _ask(route, pcpRequest(route.self, nonce, port, publicPort, seconds), (answer) => answer.length >= 4 && answer[1] >= 128);

  final answer = await map(port, _lease.inSeconds);
  // An older router answers with version 0, and then gets asked with NAT-PMP
  if (answer == null || answer[0] != 2 || answer.length < 60) return null;
  if (answer[3] != 0) throw "PCP error ${answer[3]}";
  final data = ByteData.sublistView(answer);
  return PortMapping("PCP", InternetAddress.fromRawAddress(answer.sublist(56, 60)), data.getUint16(42),
      Duration(seconds: data.getUint32(4)), () => map(0, 0));
}

Uint8List pcpRequest(InternetAddress self, List<int> nonce, int port, int publicPort, int seconds) {
  final data = ByteData(60)
    ..setUint8(0, 2)
    ..setUint8(1, 1)
    ..setUint32(4, seconds)
    ..setUint8(36, _udp)
    ..setUint16(40, port)
    ..setUint16(42, publicPort);
  // IPv4 addresses are written as IPv6 ones that start with ::ffff
  return data.buffer.asUint8List()
    ..setAll(18, [0xff, 0xff, ...self.rawAddress])
    ..setAll(24, nonce)
    ..setAll(54, [0xff, 0xff]);
}

/// NAT-PMP, RFC 6886
Future<PortMapping?> _openWithNatPmp(Route route, int port) async {
  final about = await _ask(route, Uint8List(2), (answer) => answer.length >= 4 && answer[1] == 128);
  if (about == null || about[0] != 0) return null;
  void check(Uint8List answer) {
    final result = ByteData.sublistView(answer).getUint16(2);
    if (result != 0) throw "NAT-PMP error $result";
  }

  check(about);
  Future<Uint8List?> map(int publicPort, int seconds) {
    final data = ByteData(12)
      ..setUint8(1, 1)
      ..setUint16(4, port)
      ..setUint16(6, publicPort)
      ..setUint32(8, seconds);
    return _ask(route, data.buffer.asUint8List(), (answer) => answer.length >= 4 && answer[1] == 129);
  }

  final answer = await map(port, _lease.inSeconds);
  if (answer == null) throw "NAT-PMP stopped answering";
  check(answer);
  final data = ByteData.sublistView(answer);
  return PortMapping("NAT-PMP", InternetAddress.fromRawAddress(about.sublist(8, 12)), data.getUint16(10),
      Duration(seconds: data.getUint32(12)), () => map(0, 0));
}

/// The part of a UPnP router that opens ports
typedef UpnpService = ({String type, Uri control});

Future<PortMapping?> _openWithUpnp(Route route, int port) async {
  final service = await _findUpnp(route);
  if (service == null) return null;
  Map<String, String> which() => {"NewRemoteHost": "", "NewExternalPort": "$port", "NewProtocol": "UDP"};
  Future<void> add(int seconds) => _call(service, "AddPortMapping", {
        ...which(),
        "NewInternalPort": "$port",
        "NewInternalClient": route.self.address,
        "NewEnabled": "1",
        "NewPortMappingDescription": _description,
        "NewLeaseDuration": "$seconds"
      });

  InternetAddress? public;
  try {
    final answer = await _call(service, "GetExternalIPAddress", const {});
    public = InternetAddress.tryParse(_tag(answer, "NewExternalIPAddress") ?? "");
    if (public?.type != InternetAddressType.IPv4) public = null;
  } catch (error) {
    log("[PORT] The router didn't tell its address: $error");
  }
  Duration? lease = _lease;
  try {
    try {
      await add(_lease.inSeconds);
    } on UpnpError catch (error) {
      // Many routers only know ports that stay open until they're closed
      if (error.code != 725 && error.code != 402 && error.code != 501) rethrow;
      await add(0);
      lease = null;
    }
  } on UpnpError catch (error) {
    if (public != null && !isPublic(public)) throw _unreachable;
    if (error.code == 718) throw "another device already uses port $port";
    rethrow;
  }
  return PortMapping("UPnP", public, port, lease,
      () => _call(service, "DeletePortMapping", which()));
}

final InternetAddress _group = InternetAddress("239.255.255.250");
const int _ssdpPort = 1900;

/// Where the router described itself the last time. It's asked first, because the search may not find it again.
Uri? _lastDescription;

Uri? _locationIn(Datagram packet) => Uri.tryParse(
    RegExp(r"^location:\s*(\S+)", caseSensitive: false, multiLine: true).firstMatch(utf8.decode(packet.data, allowMalformed: true))?[1] ?? "");

/// Anything on the network can send one, but only the router opens ports
bool _fromRouter(Datagram packet, Uri? location, Route route) =>
    packet.address == route.router && location?.host == route.router.address;

Future<UpnpService?> _describe(Uri location) async {
  try {
    final service = findUpnpService(await _http(location), location);
    if (service != null) _lastDescription = location;
    return service;
  } catch (error) {
    log("[PORT] Cannot read what the router says about UPnP: $error");
    return null;
  }
}

Future<UpnpService?> _findUpnp(Route route) async {
  final last = _lastDescription;
  if (last != null && last.host == route.router.address) {
    final service = await _describe(last);
    if (service != null) return service;
  }
  _lastDescription = null;

  final socket = await RawDatagramSocket.bind(route.self, 0);
  final found = Completer<UpnpService?>();
  final asked = <Uri>{}, others = <InternetAddress>{};
  socket.listen((event) async {
    if (event != RawSocketEvent.read) return;
    final packet = socket.receive();
    if (packet == null) return;
    final location = _locationIn(packet);
    if (!_fromRouter(packet, location, route)) {
      if (others.add(packet.address)) log("[PORT] ${packet.address.address} knows UPnP, but it isn't the router");
      return;
    }
    if (!asked.add(location!)) return;
    final service = await _describe(location);
    if (service != null && !found.isCompleted) found.complete(service);
  }, onError: (_) {});
  try {
    socket.multicastHops = 2;
    // A firewall can hold back answers to the first address, because they come from another one
    for (var i = 0; i < 3 && !found.isCompleted; i++) {
      for (final target in const ["device:InternetGatewayDevice:1", "device:InternetGatewayDevice:2", "service:WANIPConnection:1", "service:WANPPPConnection:1"]) {
        for (final address in [_group, route.router]) {
          socket.send(
              ascii.encode("M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\n"
                  "ST: urn:schemas-upnp-org:$target\r\n\r\n"),
              address,
              _ssdpPort);
        }
      }
      await Future.any([found.future, Future.delayed(const Duration(milliseconds: 1500))]);
    }
    if (!found.isCompleted) found.complete(null);
    return await found.future;
  } finally {
    socket.close();
  }
}

/// Routers also announce themselves now and then. Firewalls such as ufw let that in, even where they hold back the
/// answers to a search. Calls [onFound] after the first one, and returns what stops the listening.
Future<void Function()> _awaitAnnouncement(Route route, void Function() onFound) async {
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, _ssdpPort, reuseAddress: true, reusePort: !Platform.isWindows);
  try {
    socket.setRawOption(RawSocketOption(RawSocketOption.levelIPv4, Platform.isWindows ? 12 : 35, // IP_ADD_MEMBERSHIP
        Uint8List.fromList([..._group.rawAddress, ...route.self.rawAddress])));
  } catch (_) {
    socket.close();
    rethrow;
  }
  final asked = <Uri>{};
  var done = false;
  socket.listen((event) async {
    if (event != RawSocketEvent.read) return;
    final packet = socket.receive();
    if (packet == null) return;
    final location = _locationIn(packet);
    if (!_fromRouter(packet, location, route) || !asked.add(location!) || await _describe(location) == null || done) return;
    done = true;
    socket.close();
    onFound();
  }, onError: (_) {});
  return () {
    done = true;
    socket.close();
  };
}

String? _tag(String xml, String name) =>
    RegExp("<(?:\\w+:)?$name(?:\\s[^>]*)?>\\s*([^<]*?)\\s*</", caseSensitive: false).firstMatch(xml)?[1];

/// Finds the service that opens ports in the router's description of itself
UpnpService? findUpnpService(String description, Uri location) {
  final base = Uri.tryParse(_tag(description, "URLBase") ?? "");
  for (final service in RegExp(r"<service>(.*?)</service>", dotAll: true, caseSensitive: false).allMatches(description)) {
    final type = _tag(service[1]!, "serviceType"), control = _tag(service[1]!, "controlURL");
    if (type == null || control == null || !RegExp(r":WAN(IP|PPP)Connection:\d+$").hasMatch(type)) continue;
    final address = (base != null && base.hasScheme ? base : location).resolve(control.replaceAll("&amp;", "&"));
    // It gets our requests, so it has to be the router as well
    if (address.host == location.host) return (type: type, control: address);
  }
  return null;
}

class UpnpError implements Exception {
  final int code;
  final String text;

  const UpnpError(this.code, this.text);

  @override
  String toString() => "UPnP error $code${text.isEmpty ? "" : " ($text)"}";
}

Future<String> _call(UpnpService service, String action, Map<String, String> arguments) => _http(service.control,
    action: '"${service.type}#$action"',
    body: '<?xml version="1.0"?>\r\n'
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
        '<s:Body><u:$action xmlns:u="${service.type}">'
        '${[for (final MapEntry(:key, :value) in arguments.entries) "<$key>$value</$key>"].join()}'
        '</u:$action></s:Body></s:Envelope>\r\n');

Future<String> _http(Uri address, {String? action, String? body}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 3)
    ..findProxy = ((_) => "DIRECT");
  try {
    return await () async {
      final request = await client.openUrl(body == null ? "GET" : "POST", address);
      request.followRedirects = false;
      if (body != null) {
        final bytes = utf8.encode(body);
        request.headers
          ..set("SOAPAction", action!, preserveHeaderCase: true)
          ..set("Content-Type", 'text/xml; charset="utf-8"');
        request.contentLength = bytes.length; // Many routers don't understand a body in chunks
        request.add(bytes);
      }
      final response = await request.close();
      final text = await response.transform(const Utf8Decoder(allowMalformed: true)).join();
      if (response.statusCode == 200) return text;
      final code = int.tryParse(_tag(text, "errorCode") ?? "");
      throw UpnpError(code ?? response.statusCode, _tag(text, "errorDescription") ?? "");
    }()
        .timeout(const Duration(seconds: 5));
  } finally {
    client.close(force: true);
  }
}
