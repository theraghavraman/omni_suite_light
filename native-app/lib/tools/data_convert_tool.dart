import 'package:material_ui/material_ui.dart';

import '../core/background.dart';

import '../core/io.dart';
import '../core/widgets.dart';
import '../engine/data_engine.dart' hide DataTable;
import '../theme.dart';

class DataConvertTool extends StatefulWidget {
  const DataConvertTool({super.key});
  @override
  State<DataConvertTool> createState() => _DataConvertToolState();
}

class _DataConvertToolState extends State<DataConvertTool> with ToolRunner {
  final files = <InputFile>[];
  String target = 'json';
  bool detectTypes = true;
  List<String> columns = [];
  List<List<String>> preview = [];
  int rows = 0;

  Future<void> pick() async {
    try {
      final picked = await pickInputs(extensions: readableFormats);
      setState(() => files.addAll(picked));
    } catch (e) {
      showError(e);
    }
  }

  Future<void> convert() => run((out) async {
        columns = [];
        preview = [];
        rows = 0;
        for (var i = 0; i < files.length; i++) {
          final f = files[i];
          setProgress('Converting ${f.name} (${i + 1} of ${files.length})');
          final req = ConvertRequest(
            bytes: await f.bytes(),
            inputExt: f.ext,
            outputExt: target,
            detectTypes: detectTypes,
            tableName: f.stem.replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_'),
          );
          // Parsing big files runs on another CPU core, so the screen stays smooth.
          final result = await inBackground(convertData, req);
          await out.add('${f.stem}.$target', result.bytes);
          if (i == 0) {
            columns = result.columns;
            preview = result.preview;
            rows = result.rowCount;
          }
        }
      });

  @override
  Widget build(BuildContext context) {
    return ToolPage(
      title: 'Universal Data Converter',
      description: 'Convert tables and records between CSV, TSV, JSON, JSON Lines, YAML, XML, Excel, Markdown, HTML and SQL. '
          'Nested JSON is flattened with dotted column names and rebuilt when you convert back.',
      children: [
        FilePickArea(
          files: files,
          onPick: pick,
          onRemove: (i) => setState(() => files.removeAt(i)),
          hint: 'CSV, TSV, JSON, JSONL, YAML, XML, XLSX, Markdown, TXT or LOG',
        ),
        SectionCard(
          title: 'Convert to',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ChoiceRow<String>(label: 'Output format', options: writableFormats, value: target, onChanged: (v) => setState(() => target = v)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Detect numbers and true/false'),
              subtitle: const Text('Off keeps every CSV value as text, for example codes with leading zeros.'),
              value: detectTypes,
              onChanged: (v) => setState(() => detectTypes = v),
            ),
            const SizedBox(height: 8),
            RunBar(label: 'Convert', onRun: convert, busy: busy, progress: progress, enabled: files.isNotEmpty),
          ]),
        ),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took, extra: _preview()),
      ],
    );
  }

  Widget? _preview() {
    if (columns.isEmpty) return null;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Preview of ${files.first.name}: $rows rows, ${columns.length} columns', style: const TextStyle(color: OmniColors.ink2, fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
      Container(
        decoration: BoxDecoration(border: Border.all(color: OmniColors.line), borderRadius: BorderRadius.circular(10)),
        constraints: const BoxConstraints(maxHeight: 320),
        child: SingleChildScrollView(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTableView(columns: columns, rows: preview),
          ),
        ),
      ),
    ]);
  }
}

class DataTableView extends StatelessWidget {
  const DataTableView({super.key, required this.columns, required this.rows});
  final List<String> columns;
  final List<List<String>> rows;

  @override
  Widget build(BuildContext context) {
    const cell = TextStyle(fontFamily: monoFont, fontSize: 12.5);
    return Table(
      defaultColumnWidth: const IntrinsicColumnWidth(),
      border: const TableBorder(horizontalInside: BorderSide(color: OmniColors.line)),
      children: [
        TableRow(
          decoration: const BoxDecoration(color: OmniColors.accentSoft),
          children: [for (final c in columns) Padding(padding: const EdgeInsets.all(8), child: Text(c, style: cell.copyWith(fontWeight: FontWeight.w600)))],
        ),
        for (final r in rows)
          TableRow(children: [
            for (final v in r)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 280), child: Text(v, style: cell, maxLines: 2, overflow: TextOverflow.ellipsis)),
              ),
          ]),
      ],
    );
  }
}
