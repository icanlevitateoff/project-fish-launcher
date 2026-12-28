import 'package:material_ui/material_ui.dart';

import '../core/sessions.dart';
import '../core/settings.dart';
import 'theme.dart';

/// A page with its title, and actions on the right of it
class PageFrame extends StatelessWidget {
  final String title;
  final List<Widget> actions;
  final Widget child;

  const PageFrame({super.key, required this.title, this.actions = const [], required this.child});

  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
            height: 48,
            child: Row(spacing: 10, children: [
              Expanded(child: Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.headlineLarge))),
              ...actions
            ])),
        const SizedBox(height: 20),
        Expanded(child: child)
      ]));
}

/// A group of settings under one heading
class Section extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const Section({super.key, required this.title, required this.children});

  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.only(bottom: 32),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 18, children: [
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        ...children
      ]));
}

class Labeled extends StatelessWidget {
  final String label;
  final String? help;
  final Widget child;

  const Labeled({super.key, required this.label, this.help, required this.child});

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: [
        Text(label, style: Theme.of(context).textTheme.titleMedium),
        child,
        if (help != null) Text(help!, style: Theme.of(context).textTheme.bodySmall)
      ]);
}

/// A text field that saves to a setting while typing
class SettingField extends StatelessWidget {
  final String label, name, fallback;
  final String? help, hint;
  final Widget? action;

  const SettingField(this.name, {super.key, required this.label, this.fallback = "", this.help, this.hint, this.action});

  // The key keeps a field's text from ending up in the one that takes its place
  @override
  Widget build(BuildContext context) => Labeled(
      label: label,
      help: help,
      child: Row(spacing: 10, children: [Expanded(child: _SettingInput(this, key: ValueKey(name))), ?action]));
}

class _SettingInput extends StatefulWidget {
  final SettingField field;

  const _SettingInput(this.field, {super.key});

  @override
  State<_SettingInput> createState() => _SettingInputState();
}

class _SettingInputState extends State<_SettingInput> {
  late final _text = TextEditingController(text: Settings.instance.get(widget.field.name, widget.field.fallback));

  @override
  void initState() {
    super.initState();
    Settings.instance.addListener(_refresh);
  }

  void _refresh() {
    final value = Settings.instance.get(widget.field.name, widget.field.fallback);
    if (value != _text.text) _text.text = value;
  }

  @override
  void dispose() {
    Settings.instance.removeListener(_refresh);
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
      label: widget.field.label,
      child: TextField(
          controller: _text,
          decoration: InputDecoration(hintText: widget.field.hint),
          onChanged: (value) => Settings.instance.set(widget.field.name, value)));
}

class SettingSwitch extends StatelessWidget {
  final String label, name;
  final bool fallback;
  final String? help, font;

  const SettingSwitch(this.name, {super.key, required this.label, this.fallback = false, this.help, this.font});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: Settings.instance,
      builder: (context, _) {
        final value = Settings.instance.get(name, fallback);
        return MergeSemantics(
            child: InkWell(
                canRequestFocus: false,
                onTap: () => Settings.instance.set(name, !value),
                child: Row(spacing: 16, children: [
                  Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(label, style: Theme.of(context).textTheme.titleMedium!.copyWith(fontFamily: font)),
                    if (help != null) Text(help!, style: Theme.of(context).textTheme.bodySmall!.copyWith(fontFamily: font))
                  ])),
                  Switch(value: value, onChanged: (value) => Settings.instance.set(name, value))
                ])));
      });
}

/// Two or three options side by side
class Choice<T> extends StatelessWidget {
  final Map<T, String> options;
  final T value;
  final ValueChanged<T> onChanged;

  const Choice({super.key, required this.options, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(spacing: 8, children: [
      for (final MapEntry(:key, value: label) in options.entries)
        Expanded(
            child: Semantics(
                inMutuallyExclusiveGroup: true,
                checked: key == value,
                child: OutlinedButton(
                    style: key == value
                        ? ButtonStyle(
                            backgroundColor: WidgetStatePropertyAll(p.highContrast ? p.accent : p.field),
                            foregroundColor: WidgetStatePropertyAll(p.highContrast ? p.onAccent : p.text),
                            side: WidgetStatePropertyAll(BorderSide(color: p.mark, width: 2)))
                        : null,
                    onPressed: () => onChanged(key),
                    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis))))
    ]);
  }
}

/// A coloured dot with words next to it, so the colour is never the only sign
class StatusLine extends StatelessWidget {
  final String text;
  final bool? good;

  const StatusLine(this.text, {super.key, this.good});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = good == null ? p.quiet : good! ? p.good : p.bad;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
      Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(good == null ? Icons.circle_outlined : good! ? Icons.check_circle : Icons.error, size: 18, color: color)),
      Expanded(child: Text(text, maxLines: 6, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall!.copyWith(color: good == false ? p.bad : null)))
    ]);
  }
}

class ProgressBar extends StatelessWidget {
  /// From 0 to 1, or null if it isn't known
  final double? value;

  const ProgressBar(this.value, {super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
        // In high contrast the empty part has the color of the background
        decoration: p.highContrast ? BoxDecoration(border: Border.all(color: p.line, width: p.stroke)) : null,
        child: LinearProgressIndicator(value: value, minHeight: 6, backgroundColor: p.field));
  }
}

/// What a game or server is doing, with a bar while it downloads something
class SessionStatus extends StatelessWidget {
  final Session session;
  final String prefix;

  const SessionStatus(this.session, {super.key, this.prefix = ""});

  @override
  Widget build(BuildContext context) {
    final text = "$prefix${session.message}";
    final progress = session.progress;
    if (progress == null) {
      return StatusLine(text, good: session.failed ? false : session.state == SessionState.running ? true : null);
    }
    // A screen reader would otherwise read out every percent
    return Semantics(
        label: text,
        excludeSemantics: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [
          StatusLine("$text: ${(progress * 100).round()}%"),
          ProgressBar(progress)
        ]));
  }
}

void showNotice(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating, width: 480));
