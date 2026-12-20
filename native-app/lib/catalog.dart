import 'package:material_ui/material_ui.dart';

import 'tools/archive_tools.dart';
import 'tools/data_convert_tool.dart';
import 'tools/image_tools.dart';
import 'tools/ocr_tool.dart';
import 'tools/pdf_tools.dart';

class ToolEntry {
  const ToolEntry(this.id, this.name, this.blurb, this.icon, this.builder);
  final String id;
  final String name;
  final String blurb;
  final IconData icon;
  final WidgetBuilder builder;
}

class Studio {
  const Studio(this.id, this.name, this.blurb, this.icon, this.c1, this.c2, this.tools);
  final String id;
  final String name;
  final String blurb;
  final IconData icon;
  final Color c1, c2;
  final List<ToolEntry> tools;
}

// Studio colors follow the web app's studio palette (--sc / --sc2 pairs).
final studios = <Studio>[
  Studio('data', 'Data Studio', 'Tables and records', Icons.table_chart_rounded, const Color(0xFF2563EB), const Color(0xFF06B6D4), [
    ToolEntry('data-convert', 'Universal Data Converter', 'CSV, JSON, YAML, XML, Excel, SQL and more', Icons.swap_horiz_rounded, (_) => const DataConvertTool()),
  ]),
  Studio('pdf', 'PDF Studio', 'Pages, images and text', Icons.picture_as_pdf_rounded, const Color(0xFFE11D48), const Color(0xFFF97316), [
    ToolEntry('pdf-images', 'PDF to Images', 'JPG, PNG, WebP, HEIC or TIFF at any DPI', Icons.photo_library_rounded, (_) => const PdfToImagesTool()),
    ToolEntry('pdf-merge', 'Merge PDFs', 'Join files in the order you set', Icons.merge_rounded, (_) => const MergePdfTool()),
    ToolEntry('pdf-split', 'Split & Extract Pages', 'Single pages, ranges or a selection', Icons.call_split_rounded, (_) => const SplitPdfTool()),
    ToolEntry('pdf-rotate', 'Rotate PDF Pages', 'Fix sideways or upside-down pages', Icons.rotate_90_degrees_cw_rounded, (_) => const RotatePdfTool()),
    ToolEntry('pdf-text', 'PDF to Text', 'Copy out the text of a PDF', Icons.notes_rounded, (_) => const PdfToTextTool()),
    ToolEntry('images-pdf', 'Images to PDF', 'One image per page, A4, Letter or fitted', Icons.post_add_rounded, (_) => const ImagesToPdfTool()),
  ]),
  Studio('image', 'Image Studio', 'Convert and resize', Icons.image_rounded, const Color(0xFF8B5CF6), const Color(0xFFEC4899), [
    ToolEntry('img-convert', 'Batch Image Converter', 'JPG, PNG, WebP, HEIC, BMP, TIFF, GIF', Icons.auto_awesome_motion_rounded, (_) => const ImageConvertTool()),
    ToolEntry('img-resize', 'Image Resize', 'By percent, width, height or box', Icons.photo_size_select_large_rounded, (_) => const ImageResizeTool()),
  ]),
  Studio('ocr', 'Text Recognition', 'Read text in images', Icons.document_scanner_rounded, const Color(0xFF059669), const Color(0xFF84CC16), [
    ToolEntry('ocr', 'Image to Text (OCR)', 'English, Hindi and more, on-device AI', Icons.text_fields_rounded, (_) => const OcrTool()),
  ]),
  Studio('archive', 'Archive Studio', 'Compress and extract', Icons.folder_zip_rounded, const Color(0xFFF97316), const Color(0xFFFACC15), [
    ToolEntry('zip', 'Compress Files', 'ZIP or TAR.GZ', Icons.compress_rounded, (_) => const CompressTool()),
    ToolEntry('unzip', 'Extract Archive', 'ZIP, TAR, GZ, BZ2, XZ', Icons.unarchive_rounded, (_) => const ExtractTool()),
  ]),
];

/// Studios of the web app that are still being rebuilt natively.
const upcomingStudios = [
  'Office & Word documents',
  'Ebooks (EPUB)',
  'Audio tools',
  'Video tools',
  'Photo editor',
  'Translation & language',
  'Private RAG & local AI',
  'SQL tools & schema generator',
  'BI & visualization',
  'Diagram Forge',
  'QR codes',
  'Code translation',
];

Iterable<(Studio, ToolEntry)> get allTools sync* {
  for (final s in studios) {
    for (final t in s.tools) {
      yield (s, t);
    }
  }
}
