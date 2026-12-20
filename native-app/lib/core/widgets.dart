import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'io.dart';

/// Page frame shared by every tool: title, short description, content.
class ToolPage extends StatelessWidget {
  const ToolPage({super.key, required this.title, required this.description, required this.children, this.accent = OmniColors.accent});

  final String title;
  final String description;
  final List<Widget> children;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
              children: [
                Text(description, style: const TextStyle(color: OmniColors.ink2, fontSize: 15, height: 1.45)),
                const SizedBox(height: 18),
                for (final c in children) ...[c, const SizedBox(height: 16)],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SectionCard extends StatelessWidget {
  const SectionCard({super.key, this.title, required this.child, this.trailing});
  final String? title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null) ...[
              Row(children: [
                Expanded(child: Text(title!, style: Theme.of(context).textTheme.titleMedium)),
                ?trailing,
              ]),
              const SizedBox(height: 12),
            ],
            child,
          ],
        ),
      ),
    );
  }
}

/// The file chooser area with the chosen files listed underneath.
class FilePickArea extends StatelessWidget {
  const FilePickArea({
    super.key,
    required this.files,
    required this.onPick,
    required this.onRemove,
    required this.hint,
    this.multiple = true,
    this.reorderable = false,
    this.onReorder,
  });

  final List<InputFile> files;
  final VoidCallback onPick;
  final void Function(int index) onRemove;
  final String hint;
  final bool multiple;
  final bool reorderable;
  final void Function(int oldIndex, int newIndex)? onReorder;

  @override
  Widget build(BuildContext context) {
    final label = files.isEmpty ? (multiple ? 'Choose files' : 'Choose a file') : (multiple ? 'Add more files' : 'Choose another file');
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          key: const Key('pick-files'),
          onTap: onPick,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 16),
            decoration: BoxDecoration(
              color: OmniColors.accentSoft,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: OmniColors.accent.withValues(alpha: 0.35), width: 1.4),
            ),
            child: Column(children: [
              const Icon(Icons.upload_file_rounded, color: OmniColors.accent, size: 32),
              const SizedBox(height: 8),
              Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16, color: OmniColors.accentHover)),
              const SizedBox(height: 4),
              Text(hint, textAlign: TextAlign.center, style: const TextStyle(color: OmniColors.muted, fontSize: 13)),
            ]),
          ),
        ),
        if (files.isNotEmpty) ...[
          const SizedBox(height: 12),
          if (reorderable && files.length > 1)
            ReorderableListView(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              onReorderItem: (a, b) => onReorder?.call(a, b),
              children: [
                for (var i = 0; i < files.length; i++)
                  _FileRow(key: ValueKey('${files[i].name}#$i'), file: files[i], index: i, onRemove: () => onRemove(i), dragIndex: i),
              ],
            )
          else
            for (var i = 0; i < files.length; i++) _FileRow(file: files[i], index: i, onRemove: () => onRemove(i)),
        ],
      ]),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({super.key, required this.file, required this.index, required this.onRemove, this.dragIndex});
  final InputFile file;
  final int index;
  final VoidCallback onRemove;
  final int? dragIndex;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        if (dragIndex != null)
          ReorderableDragStartListener(index: dragIndex!, child: const Padding(padding: EdgeInsets.only(right: 8), child: Icon(Icons.drag_indicator, color: OmniColors.muted)))
        else
          const Padding(padding: EdgeInsets.only(right: 8), child: Icon(Icons.description_outlined, color: OmniColors.muted, size: 20)),
        Expanded(child: Text(file.name, overflow: TextOverflow.ellipsis)),
        if (file.size != null) Text(formatBytes(file.size!), style: const TextStyle(color: OmniColors.muted, fontSize: 13)),
        IconButton(tooltip: 'Remove', onPressed: onRemove, icon: const Icon(Icons.close_rounded, size: 18)),
      ]),
    );
  }
}

/// A row of selectable options shown as chips.
class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({super.key, required this.label, required this.options, required this.value, required this.onChanged});
  final String label;
  final Map<T, String> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w600, color: OmniColors.ink2)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in options.entries)
            ChoiceChip(
              label: Text(e.value),
              selected: e.key == value,
              showCheckmark: false,
              onSelected: (_) => onChanged(e.key),
            ),
        ]),
      ]),
    );
  }
}

class LabeledSlider extends StatelessWidget {
  const LabeledSlider({super.key, required this.label, required this.value, required this.min, required this.max, required this.onChanged, this.divisions, this.format});
  final String label;
  final double value, min, max;
  final int? divisions;
  final ValueChanged<double> onChanged;
  final String Function(double)? format;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(children: [
        SizedBox(width: 120, child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600, color: OmniColors.ink2))),
        Expanded(child: Slider(value: value, min: min, max: max, divisions: divisions, onChanged: onChanged)),
        SizedBox(width: 64, child: Text(format?.call(value) ?? value.round().toString(), textAlign: TextAlign.end)),
      ]),
    );
  }
}

/// Holds the run state of a tool: busy flag, progress text, error, outputs, time.
mixin ToolRunner<T extends StatefulWidget> on State<T> {
  bool busy = false;
  String? progress;
  String? error;
  List<OutputFile> outputs = [];
  Duration? took;

  void setProgress(String text) {
    if (mounted) setState(() => progress = text);
  }

  Future<void> run(Future<void> Function(OutputSession out) job) async {
    setState(() {
      busy = true;
      error = null;
      progress = 'Working…';
      outputs = [];
      took = null;
    });
    final watch = Stopwatch()..start();
    try {
      final session = await OutputSession.start();
      await job(session);
      outputs = session.files;
      took = watch.elapsed;
    } catch (e) {
      error = friendlyError(e);
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          progress = null;
        });
      }
    }
  }

  void showError(Object e) => setState(() => error = friendlyError(e));
}

String friendlyError(Object e) {
  if (e is FormatException) return e.message;
  if (e is UnsupportedFileException) return e.message;
  if (e is PlatformException) return e.message ?? e.code;
  final s = e.toString();
  return s.startsWith('Exception: ') ? s.substring(11) : s;
}

class RunBar extends StatelessWidget {
  const RunBar({super.key, required this.label, required this.onRun, required this.busy, this.progress, this.enabled = true});
  final String label;
  final VoidCallback onRun;
  final bool busy;
  final String? progress;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      FilledButton.icon(
        key: const Key('run-tool'),
        onPressed: busy || !enabled ? null : onRun,
        icon: busy
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
            : const Icon(Icons.bolt_rounded),
        label: Text(label),
      ),
      const SizedBox(width: 14),
      if (busy && progress != null) Expanded(child: Text(progress!, style: const TextStyle(color: OmniColors.muted))),
    ]);
  }
}

class MessageBanner extends StatelessWidget {
  const MessageBanner.error(this.text, {super.key})
      : color = OmniColors.dangerSoft,
        fg = OmniColors.danger,
        icon = Icons.error_outline_rounded;
  const MessageBanner.info(this.text, {super.key})
      : color = OmniColors.warnSoft,
        fg = OmniColors.warn,
        icon = Icons.info_outline_rounded;

  final String text;
  final Color color, fg;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(12)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: fg, size: 20),
        const SizedBox(width: 10),
        Expanded(child: SelectableText(text, style: TextStyle(color: fg, height: 1.4))),
      ]),
    );
  }
}

/// Lists finished files with Save and Share.
class ResultsPanel extends StatefulWidget {
  const ResultsPanel({super.key, required this.outputs, this.took, this.extra});
  final List<OutputFile> outputs;
  final Duration? took;
  final Widget? extra;

  @override
  State<ResultsPanel> createState() => _ResultsPanelState();
}

class _ResultsPanelState extends State<ResultsPanel> {
  String? note;

  Future<void> _do(Future<String?> Function() action) async {
    try {
      final msg = await action();
      if (mounted && msg != null) setState(() => note = msg);
    } catch (e) {
      if (mounted) setState(() => note = friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final outs = widget.outputs;
    final total = outs.fold<int>(0, (a, f) => a + f.size);
    final took = widget.took;
    final summary = '${outs.length} file${outs.length == 1 ? '' : 's'}, ${formatBytes(total)}'
        '${took == null ? '' : ' · done in ${(took.inMilliseconds / 1000).toStringAsFixed(took.inMilliseconds < 10000 ? 2 : 1)} s'}';
    return SectionCard(
      title: 'Results',
      trailing: Text(summary, key: const Key('results-summary'), style: const TextStyle(color: OmniColors.ok, fontWeight: FontWeight.w600)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ?widget.extra,
        if (widget.extra != null) const SizedBox(height: 12),
        for (final f in outs.take(200))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(children: [
              const Icon(Icons.check_circle_rounded, color: OmniColors.ok, size: 18),
              const SizedBox(width: 8),
              Expanded(child: Text(f.name, overflow: TextOverflow.ellipsis)),
              Text(formatBytes(f.size), style: const TextStyle(color: OmniColors.muted, fontSize: 13)),
              IconButton(
                tooltip: 'Save',
                icon: const Icon(Icons.save_alt_rounded, size: 20),
                onPressed: () => _do(() async => await saveOutput(f) ? 'Saved ${f.name}.' : null),
              ),
            ]),
          ),
        if (outs.length > 200) Text('…and ${outs.length - 200} more files.', style: const TextStyle(color: OmniColors.muted)),
        const SizedBox(height: 10),
        Wrap(spacing: 10, runSpacing: 10, children: [
          if (outs.length > 1 || Platform.isMacOS)
            FilledButton.icon(
              onPressed: () => _do(() async {
                final where = await saveAllOutputs(outs);
                if (where == null) return null;
                return where.isEmpty ? null : 'Saved ${outs.length} file${outs.length == 1 ? '' : 's'} to $where.';
              }),
              icon: const Icon(Icons.folder_open_rounded),
              label: Text(Platform.isMacOS ? 'Save to folder' : 'Save all'),
            ),
          OutlinedButton.icon(
            onPressed: () => _do(() async {
              await shareOutputs(outs);
              return null;
            }),
            icon: const Icon(Icons.ios_share_rounded),
            label: const Text('Share'),
          ),
        ]),
        if (note != null) ...[const SizedBox(height: 10), Text(note!, style: const TextStyle(color: OmniColors.ink2))],
      ]),
    );
  }
}

/// Text output with a copy button.
class TextResult extends StatelessWidget {
  const TextResult({super.key, required this.text, this.maxLines = 18});
  final String text;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(color: OmniColors.inset, borderRadius: BorderRadius.circular(12), border: Border.all(color: OmniColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 360),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(14),
            child: SelectableText(text.isEmpty ? 'No text found.' : text, key: const Key('text-result'), style: const TextStyle(fontFamily: monoFont, fontSize: 13, height: 1.5)),
          ),
        ),
        const Divider(),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () => Clipboard.setData(ClipboardData(text: text)),
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: const Text('Copy text'),
          ),
        ),
      ]),
    );
  }
}
