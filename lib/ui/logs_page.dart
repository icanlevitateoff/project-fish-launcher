import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/log.dart';
import 'common.dart';

class LogsPage extends StatelessWidget {
  const LogsPage({super.key});

  @override
  Widget build(BuildContext context) => PageFrame(
      title: "Logs",
      actions: [
        OutlinedButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: logLines.value.join("\n")));
              if (context.mounted) showNotice(context, "Copied the log");
            },
            child: const Text("Copy")),
        OutlinedButton(onPressed: () => launchUrl(Uri.directory(logFile.parent.path)), child: const Text("Open folder"))
      ],
      child: ValueListenableBuilder(
          valueListenable: logLines,
          builder: (context, lines, _) => lines.isEmpty
              ? const Text("Nothing yet. What the launcher and the game do shows up here.")
              : SelectionArea(
                  child: ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.only(bottom: 24),
                      itemCount: lines.length,
                      itemBuilder: (context, index) =>
                          Text(lines[lines.length - 1 - index], style: const TextStyle(fontFamily: "monospace", fontSize: 13, height: 1.5))))));
}
