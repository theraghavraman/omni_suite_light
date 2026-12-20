import 'package:material_ui/material_ui.dart';

import '../core/background.dart';

import '../core/io.dart';
import '../core/widgets.dart';
import '../engine/archive_engine.dart';

class CompressTool extends StatefulWidget {
  const CompressTool({super.key});
  @override
  State<CompressTool> createState() => _CompressToolState();
}

class _CompressToolState extends State<CompressTool> with ToolRunner {
  final files = <InputFile>[];
  String format = 'zip';
  int level = 6;
  final name = TextEditingController(text: 'archive');

  @override
  Widget build(BuildContext context) {
    return ToolPage(
      title: 'Compress Files',
      description: 'Pack files into a ZIP or TAR.GZ archive. Compression runs on a separate processor core.',
      children: [
        FilePickArea(files: files, hint: 'Any files', onPick: () async {
          try {
            final p = await pickInputs();
            setState(() => files.addAll(p));
          } catch (e) {
            showError(e);
          }
        }, onRemove: (i) => setState(() => files.removeAt(i))),
        SectionCard(
          title: 'Archive',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ChoiceRow<String>(label: 'Format', options: compressFormats, value: format, onChanged: (v) => setState(() => format = v)),
            if (format != 'tar')
              ChoiceRow<int>(label: 'Compression', options: const {1: 'Fastest', 6: 'Balanced', 9: 'Smallest'}, value: level, onChanged: (v) => setState(() => level = v)),
            TextField(controller: name, decoration: InputDecoration(labelText: 'File name', suffixText: '.$format')),
            const SizedBox(height: 14),
            RunBar(label: 'Compress', onRun: _go, busy: busy, progress: progress, enabled: files.isNotEmpty),
          ]),
        ),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took),
      ],
    );
  }

  Future<void> _go() => run((out) async {
        final items = <NamedBytes>[];
        for (final f in files) {
          setProgress('Reading ${f.name}');
          items.add(NamedBytes(f.name, await f.bytes()));
        }
        setProgress('Compressing ${items.length} files');
        final req = CompressRequest(items, format, level);
        final bytes = await inBackground(compressFiles, req);
        final base = name.text.trim().isEmpty ? 'archive' : name.text.trim();
        await out.add('$base.$format', bytes);
      });
}

class ExtractTool extends StatefulWidget {
  const ExtractTool({super.key});
  @override
  State<ExtractTool> createState() => _ExtractToolState();
}

class _ExtractToolState extends State<ExtractTool> with ToolRunner {
  final files = <InputFile>[];

  @override
  Widget build(BuildContext context) {
    return ToolPage(
      title: 'Extract Archive',
      description: 'Unpack ZIP, TAR, TAR.GZ, GZIP, BZIP2 and XZ files. Office files and EPUBs can be opened too, to see what is inside.',
      children: [
        FilePickArea(files: files, hint: 'ZIP, TAR, GZ, TGZ, BZ2, XZ, DOCX, XLSX, PPTX or EPUB', onPick: () async {
          try {
            final p = await pickInputs(extensions: extractExtensions);
            setState(() => files.addAll(p));
          } catch (e) {
            showError(e);
          }
        }, onRemove: (i) => setState(() => files.removeAt(i))),
        SectionCard(child: RunBar(label: 'Extract', onRun: _go, busy: busy, progress: progress, enabled: files.isNotEmpty)),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took),
      ],
    );
  }

  Future<void> _go() => run((out) async {
        for (final f in files) {
          setProgress('Extracting ${f.name}');
          final req = ExtractRequest(f.name, await f.bytes());
          final entries = await inBackground(extractArchive, req);
          final prefix = files.length > 1 ? '${f.stem}/' : '';
          for (final e in entries) {
            await out.add('$prefix${e.name}', e.bytes);
          }
        }
      });
}
