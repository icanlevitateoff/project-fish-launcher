import 'dart:io';

import 'package:fish_launcher/core/catalog.dart';
import 'package:fish_launcher/core/files.dart';
import 'package:fish_launcher/core/settings.dart';
import 'package:flutter_test/flutter_test.dart';

/// As nginx sends it
const String page = '''
<html>
<head><title>Index of /</title></head>
<body>
<h1>Index of /</h1><hr><pre><a href="../">../</a>
<a href="tmp/">tmp/</a>                                               29-Dec-2026 00:12                   -
<a href="30.00-CL-33760522.zip">30.00-CL-33760522.zip</a>                              29-Dec-2026 00:12         50000000000
<a href="30.00-CL-33962396-hq.zip">30.00-CL-33962396-hq.zip</a>                           29-Dec-2026 00:12         48900000000
<a href="30.00-CL-33962396.zip">30.00-CL-33962396.zip</a>                              29-Dec-2026 00:12         61600000000
<a href="13.40-CL-14113327.zip">13.40-CL-14113327.zip</a>                              29-Dec-2026 00:12         46100000000
<a href="3.55-CL-1.zip">3.55-CL-1.zip</a>                                      29-Dec-2026 00:12          6100000000
<a href="26.30-CL-28688692-hq.zip">26.30-CL-28688692-hq.zip</a>                           29-Dec-2026 00:12         34100000000
<a href="test.zip">test.zip</a>                                           29-Dec-2026 00:12                   3
<a href="30.00-CL-33962396.zip.sha256">30.00-CL-33962396.zip.sha256</a>                       29-Dec-2026 00:12                  88
</pre><hr></body>
</html>
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("the project's archive comes first, with what its list has", () async {
    HttpOverrides.global = null; // Otherwise tests can't use the network, not even this computer's
    final realData = dataDirectory;
    dataDirectory = Directory.systemTemp.createTempSync("catalog");
    var answer = page;
    final server = await HttpServer.bind("127.0.0.1", 0);
    server.listen((request) => request.response
      ..write(answer)
      ..close());
    addTearDown(() {
      Settings.instance
        ..set("archive_files", null)
        ..flush();
      dataDirectory.deleteSync(recursive: true);
      dataDirectory = realData;
    });

    final address = Uri.parse("http://127.0.0.1:${server.port}/");
    final catalog = Catalog(address);
    await catalog.load();
    Map<String, List<String>> names() =>
        {for (final entry in catalog.entries!) entry.version: [for (final source in entry.sources) source.name]};
    final before = names();
    expect(before.values.expand((names) => names), isNot(contains(kOwnArchive)));

    await catalog.refresh();
    expect(names()["30.00"], [kOwnArchive, "Epic Games"]);
    expect(names()["13.40"], [kOwnArchive, "Reboot", "Epic Games"]);
    expect(names()["3.55"], [kOwnArchive], reason: "only the archive has it");
    expect(names()["26.30"], before["26.30"], reason: "the game itself isn't there yet");
    final source = catalog.entries!.firstWhere((entry) => entry.version == "30.00").sources.first;
    expect(source.archive, address.resolve("30.00-CL-33962396.zip"));
    expect(source.hqArchive, address.resolve("30.00-CL-33962396-hq.zip"));
    expect((source.size, source.hqSize), (61600000000, 48900000000));
    expect(catalog.entries!.firstWhere((entry) => entry.version == "13.40").sources.first.hasHq, isFalse);

    // Without a list, it stays as it was
    final known = names();
    answer = "Down for maintenance";
    await catalog.refresh();
    expect(names(), known);
    await server.close(force: true);
    await catalog.refresh();
    expect(names(), known);
  });
}
