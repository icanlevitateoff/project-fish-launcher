import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/instance.dart';
import '../core/settings.dart';
import 'theme.dart';

/// Shown instead of the launcher when another one runs that has no window to bring to the front
class AlreadyOpen extends StatelessWidget {
  const AlreadyOpen({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
      title: "Project FISH Launcher",
      debugShowCheckedModeBanner: false,
      theme: buildTheme(light: Settings.instance.lightMode, contrast: Settings.instance.highContrast),
      home: Scaffold(
          body: Center(
              child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Builder(
                      builder: (context) =>
                          Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [
                            Text(kAlreadyOpen, style: Theme.of(context).textTheme.titleLarge),
                            const Text("It may be hosting a server in a terminal. Stop that one first."),
                            const SizedBox(height: 4),
                            FilledButton(autofocus: true, onPressed: () => exit(1), child: const Text("Close"))
                          ]))))));
}
