import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import 'backend.dart';
import 'files.dart';
import 'linux_os.dart';
import 'log.dart';
import 'notifier.dart';

const Set<String> _audio = {".mp3", ".flac", ".ogg", ".opus", ".m4a", ".aac", ".wav", ".wma", ".aiff"};

/// The languages the game asks for. They all get the same music.
const List<String> _languages = ["en", "ar", "de", "es", "es-419", "fr", "it", "ja", "ko", "pl", "pt-br", "ru", "tr"];

/// Sound goes from one ffmpeg to the next as 48000 samples per second, two channels of 16 bits
const int _bytesPerSecond = 48000 * 2 * 2;

/// A station in the game's cars, made from the player's own songs
class Station {
  final String title;
  final List<File> songs;

  const Station(this.title, this.songs);

  /// The game only takes letters. The same name always gets the same ones.
  String get id =>
      String.fromCharCodes(sha256.convert(utf8.encode(title)).bytes.take(18).map((byte) => (byte >= 128 ? 0x61 : 0x41) + byte % 26));
}

/// How far the launcher is with turning songs into stations
class RadioProgress {
  final String station;
  final String song;

  /// Which song of the station this is, starting at 1
  final int number;
  final int songs;

  /// From 0 to 1, over every station that is being made
  final double fraction;

  const RadioProgress(this.station, this.song, this.number, this.songs, this.fraction);

  /// Rounded down, so that it only says 100 when everything is done
  int get percent => (fraction * 100).floor();
}

/// How long a song is, from what ffmpeg says about it. Null for lines about something else.
double? songLength(String line) {
  final time = RegExp(r"^\[info\]\s+Duration: (\d+):(\d+):([\d.]+)").firstMatch(line);
  return time == null ? null : int.parse(time[1]!) * 3600 + int.parse(time[2]!) * 60 + double.parse(time[3]!);
}

/// Every folder with songs in [folder] is a station, and songs right in it are one too
Future<List<Station>> findStations(Directory folder) async {
  if (!await folder.exists()) return const [];
  Future<List<File>> songs(Directory from) async => [
        await for (final entry in from.list())
          if (entry is File && _audio.contains(path.extension(entry.path).toLowerCase())) entry
      ]..sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));

  final result = [Station("My radio", await songs(folder))];
  final folders = [await for (final entry in folder.list()) if (entry is Directory) entry]
    ..sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
  for (final entry in folders) {
    result.add(Station(path.basename(entry.path), await songs(entry)));
  }
  return [for (final station in result) if (station.songs.isNotEmpty) station];
}

/// Turns the player's songs into the streams that the game plays in its cars. The backend serves them.
class CarRadio extends ChangeNotifier {
  static final CarRadio instance = CarRadio._();

  CarRadio._();

  /// Where the player puts the songs
  Directory get folder => Directory(path.join(dataDirectory.path, "radio"));
  Directory get _served => Directory(path.join(Backend.instance.directory.path, "radio"));

  /// The stations the game gets
  List<String> ready = const [];
  String message = "";
  bool failed = false;
  bool working = false;

  /// Null while no songs are being turned into a station
  RadioProgress? progress;

  void _set(String text, {bool failure = false}) {
    message = text;
    failed = failure;
    if (text.isNotEmpty) log("[RADIO] $text");
    notifyListeners();
  }

  /// Makes the streams for new and changed stations, and takes away the ones that are gone
  Future<void> update() async {
    if (working) return;
    working = true;
    try {
      _set("");
      await _update();
    } catch (error) {
      _set("$error", failure: true);
    } finally {
      working = false;
      progress = null;
      notifyListeners();
    }
  }

  Future<void> _update() async {
    final stations = await findStations(folder);
    if (stations.isEmpty && !await _served.exists()) return;
    await _served.create(recursive: true);

    final done = <Station>[], problems = <String>[];
    // Changed ones are taken off the list until they're done
    for (final station in stations) {
      if (await _upToDate(station)) done.add(station);
    }
    await _publish(done);
    await for (final entry in _served.list()) {
      if (entry is Directory && !stations.any((station) => station.id == path.basename(entry.path))) {
        await entry.delete(recursive: true);
      }
    }

    final changed = [for (final station in stations) if (!done.contains(station)) station];
    // Bigger songs take longer, so they count for more in the progress
    final sizes = {
      for (final station in changed)
        for (final song in station.songs) song: await song.length() + 1
    };
    final total = sizes.values.fold(0, (sum, size) => sum + size);
    var before = 0; // The songs that were already handled
    for (final (index, station) in changed.indexed) {
      final ffmpeg = await _findFfmpeg();
      if (ffmpeg == null) throw "Install ffmpeg to use your own songs. The launcher needs it to turn them into a station.";
      _set("Making ${station.title} (${index + 1} of ${changed.length})");
      try {
        await _make(station, ffmpeg, (index, part) {
          final song = station.songs[index];
          final done = before + station.songs.take(index).fold(0, (sum, song) => sum + sizes[song]!) + sizes[song]! * part;
          final now = RadioProgress(station.title, path.basename(song.path), index + 1, station.songs.length, done / total);
          final last = progress;
          if (last?.station == now.station && last?.number == now.number && last?.percent == now.percent) return;
          progress = now;
          notifyListeners();
        });
        log("[RADIO] ${station.title} is ready");
        done.add(station);
        await _publish([for (final station in stations) if (done.contains(station)) station]);
      } catch (error) {
        log("[RADIO] ${station.title}: $error");
        problems.add(station.title);
      }
      before += station.songs.fold(0, (sum, song) => sum + sizes[song]!);
    }
    _set(problems.isEmpty ? "" : "None of the songs in ${problems.join(", ")} could be read. The logs say more.",
        failure: problems.isNotEmpty);
  }

  Future<void> _publish(List<Station> stations) async {
    await writeSafely(File(path.join(_served.path, "stations.json")),
        utf8.encode(jsonEncode([for (final station in stations) {"id": station.id, "title": station.title}])));
    ready = [for (final station in stations) station.title];
    notifyListeners();
  }

  /// Changes when a song is added, removed, renamed or edited
  Future<String> _stamp(Station station) async => [
        for (final song in station.songs)
          "${path.basename(song.path)} ${(await song.stat()).size} ${(await song.stat()).modified.millisecondsSinceEpoch}"
      ].join("\n");

  Future<bool> _upToDate(Station station) async {
    final stamp = File(path.join(_served.path, station.id, ".songs"));
    return await stamp.exists() && await stamp.readAsString() == await _stamp(station);
  }

  /// Calls [onProgress] with the song it's at, starting at 0, and how much of that song is done, from 0 to 1
  Future<void> _make(Station station, String ffmpeg, void Function(int song, double part) onProgress) async {
    final stamp = await _stamp(station);
    final target = Directory(path.join(_served.path, station.id));
    final temporary = Directory("${target.path}.new");
    if (await temporary.exists()) await temporary.delete(recursive: true);
    await temporary.create(recursive: true);

    // One ffmpeg writes the stream, and one after the other reads the songs into it
    final encoder = await Process.start(ffmpeg, [
      "-v", "error", "-f", "s16le", "-ar", "48000", "-ac", "2", "-i", "pipe:0", //
      "-c:a", "aac", "-b:a", "128k", "-f", "dash", "-seg_duration", "2", "-use_timeline", "0", "-use_template", "1",
      "-init_seg_name", r"init_$RepresentationID$.mp4", "-media_seg_name", r"segment_$RepresentationID$_$Number$.m4s",
      "ffmpeg.mpd"
    ], workingDirectory: temporary.path);
    unawaited(encoder.stdout.drain<void>());
    _lines(encoder).listen((line) => log("[RADIO] ffmpeg: $line"));
    // Without this, an encoder that stops early would be an unhandled error
    unawaited(encoder.stdin.done.catchError((_) {}));
    var bytes = 0;
    for (final (index, song) in station.songs.indexed) {
      onProgress(index, 0);
      double? length;
      var songBytes = 0;
      final decoder = await Process.start(
          ffmpeg, ["-nostdin", "-nostats", "-v", "level+info", "-i", song.path, "-vn", "-f", "s16le", "-ar", "48000", "-ac", "2", "pipe:1"]);
      _lines(decoder).listen((line) {
        length ??= songLength(line);
        if (_isError.hasMatch(line)) log("[RADIO] ${path.basename(song.path)}: $line");
      });
      await encoder.stdin.addStream(decoder.stdout.map((chunk) {
        bytes += chunk.length;
        songBytes += chunk.length;
        if ((length ?? 0) > 0) onProgress(index, (songBytes / _bytesPerSecond / length!).clamp(0, 1));
        return chunk;
      }));
    }
    await encoder.stdin.close();
    final code = await encoder.exitCode;
    if (bytes < _bytesPerSecond || code != 0) {
      await temporary.delete(recursive: true);
      throw "ffmpeg made $bytes bytes and ended with code $code";
    }

    final manifest = streamManifest(bytes / _bytesPerSecond);
    await File(path.join(temporary.path, "ffmpeg.mpd")).delete();
    await File(path.join(temporary.path, "main.mpd")).writeAsString(manifest);
    await File(path.join(temporary.path, "master.blurl")).writeAsBytes(streamInfo(station.id, manifest, bytes / _bytesPerSecond));
    await File(path.join(temporary.path, ".songs")).writeAsString(stamp);
    if (await target.exists()) await target.delete(recursive: true);
    await temporary.rename(target.path);
  }

  /// With "level+info", a line starts with where it's from, if ffmpeg says so, and then its level
  static final RegExp _isError = RegExp(r"^(\[[^\]]+ @ [^\]]+\] )*\[(error|fatal|panic)\]");

  Stream<String> _lines(Process process) =>
      process.stderr.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter());

  Future<String?> _findFfmpeg() async {
    if (!Platform.isWindows) return findLinuxTool("ffmpeg");
    final result = await Process.run("where", ["ffmpeg"]);
    return result.exitCode == 0 ? const LineSplitter().convert(result.stdout as String).first.trim() : null;
  }
}

/// What tells the game's player where the pieces of a stream are (MPEG-DASH)
String streamManifest(double seconds) => """
<?xml version="1.0" encoding="utf-8"?>
<MPD xmlns="urn:mpeg:dash:schema:mpd:2011" profiles="urn:mpeg:dash:profile:isoff-live:2011" type="static" mediaPresentationDuration="PT${seconds.toStringAsFixed(3)}S" minBufferTime="PT4S">
  <Period id="0" start="PT0S">
    <AdaptationSet id="0" contentType="audio" segmentAlignment="true" bitstreamSwitching="true">
      <Representation id="0" audioSamplingRate="48000" bandwidth="128000" mimeType="audio/mp4" codecs="mp4a.40.2">
        <SegmentTemplate duration="2000000" timescale="1000000" initialization="init_\$RepresentationID\$.mp4" media="segment_\$RepresentationID\$_\$Number\$.m4s" startNumber="1"></SegmentTemplate>
        <AudioChannelConfiguration schemeIdUri="urn:mpeg:dash:23003:3:audio_channel_configuration:2011" value="2"></AudioChannelConfiguration>
      </Representation>
    </AdaptationSet>
  </Period>
</MPD>
""";

/// The file the game asks for first: "blul", the length of the text, and the text itself compressed
Uint8List streamInfo(String id, String manifest, double seconds) {
  final text = utf8.encode(jsonEncode({
    "playlists": [
      for (final language in _languages)
        {
          "type": "main",
          "language": language,
          "url": "http://127.0.0.1:$kBackendPort/$id/main.mpd",
          "data": manifest,
          "duration": seconds
        }
    ],
    "type": "vod",
    "audioonly": true,
    "partysync": true
  }));
  final length = ByteData(4)..setUint32(0, text.length);
  return Uint8List.fromList([...ascii.encode("blul"), ...length.buffer.asUint8List(), ...zlib.encode(text)]);
}
