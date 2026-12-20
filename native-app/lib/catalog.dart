import 'package:material_ui/material_ui.dart';

import 'tools/archive_tools.dart';
import 'tools/data_convert_tool.dart';
import 'tools/image_tools.dart';
import 'tools/media_tools.dart';
import 'tools/ocr_tool.dart';
import 'tools/office_tools.dart';
import 'tools/pdf_tools.dart';
import 'tools/photo_editor.dart';
import 'tools/qr_tools.dart';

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
  Studio('office', 'Office Studio', 'Word, slides and sheets', Icons.description_rounded, const Color(0xFF0891B2), const Color(0xFF2563EB), [
    ToolEntry('doc-convert', 'Document Converter', 'Word, PDF, EPUB, Markdown, HTML, text', Icons.sync_alt_rounded, (_) => const DocumentConvertTool()),
    ToolEntry('word-pdf', 'Word to PDF', 'DOCX to a print-ready PDF', Icons.picture_as_pdf_outlined, (_) => const DocumentConvertTool(
          title: 'Word to PDF',
          description: 'Turn Word documents into PDF. Headings, lists, tables and pictures are kept.',
          inputs: ['docx'],
          hint: 'Word DOCX files',
          initialOutput: DocOutput.pdf,
        )),
    ToolEntry('pdf-word', 'PDF to Word', 'Editable DOCX from a PDF\'s text', Icons.edit_document, (_) => const DocumentConvertTool(
          title: 'PDF to Word',
          description: 'Make an editable Word file from the text of a PDF. Paragraphs are rebuilt from the lines on each page; scanned PDFs need Image to Text first.',
          inputs: ['pdf'],
          hint: 'PDF files with real text',
          initialOutput: DocOutput.docx,
        )),
    ToolEntry('md-docs', 'Markdown to Word & PDF', 'Headings, lists, tables and code', Icons.text_snippet_rounded, (_) => const DocumentConvertTool(
          title: 'Markdown to Word & PDF',
          description: 'Write in Markdown or plain text and get a formatted Word file, PDF or web page.',
          inputs: ['md', 'markdown', 'txt', 'text'],
          hint: 'Markdown or TXT files',
          initialOutput: DocOutput.docx,
        )),
    ToolEntry('slides', 'Slides to PDF & Outline', 'PPTX to PDF, outline or notes', Icons.slideshow_rounded, (_) => const SlidesTool()),
    ToolEntry('sheet-pdf', 'Spreadsheet to PDF', 'Excel, CSV and JSON tables', Icons.grid_on_rounded, (_) => const SpreadsheetPdfTool()),
    ToolEntry('replace', 'Find & Replace in Office Files', 'DOCX, PPTX and XLSX', Icons.find_replace_rounded, (_) => const FindReplaceTool()),
  ]),
  Studio('ebook', 'Ebook Studio', 'Read and make EPUB books', Icons.menu_book_rounded, const Color(0xFFDB2777), const Color(0xFF7C3AED), [
    ToolEntry('epub-pdf', 'EPUB to PDF', 'Chapters, pictures and tables kept', Icons.picture_as_pdf_rounded, (_) => const DocumentConvertTool(
          title: 'EPUB to PDF',
          description: 'Turn an EPUB book into a PDF you can print or read anywhere. You can also choose Word, Markdown or text.',
          inputs: ['epub'],
          hint: 'EPUB books',
          initialOutput: DocOutput.pdf,
        )),
    ToolEntry('make-epub', 'Create EPUB', 'From PDF, Word, Markdown or text', Icons.auto_stories_rounded, (_) => const DocumentConvertTool(
          title: 'Create EPUB',
          description: 'Make an EPUB 3 book with a clickable table of contents. Chapters start at each main heading.',
          inputs: ['pdf', 'docx', 'md', 'markdown', 'txt', 'html', 'htm'],
          hint: 'PDF, DOCX, Markdown, TXT or HTML',
          initialOutput: DocOutput.epub,
        )),
  ]),
  Studio('audio', 'Audio Studio', 'Convert, cut and speed up', Icons.graphic_eq_rounded, const Color(0xFFC026D3), const Color(0xFFF43F5E), [
    ToolEntry('audio', 'Audio Converter', 'MP3, M4A, WAV, FLAC, Opus, OGG', Icons.audiotrack_rounded, (_) => const AudioConvertTool()),
    ToolEntry('extract-audio', 'Extract Audio from Video', 'Save a video\'s sound', Icons.music_video_rounded, (_) => const AudioConvertTool(extractFromVideo: true)),
  ]),
  Studio('video', 'Video Studio', 'On the device\'s video chip', Icons.movie_rounded, const Color(0xFFDC2626), const Color(0xFFEA580C), [
    ToolEntry('video', 'Video Converter', 'MP4, MOV, MKV; shrink, cut, speed', Icons.video_settings_rounded, (_) => const VideoConvertTool()),
    ToolEntry('gif', 'Video to GIF', 'Animated GIF with a matched palette', Icons.gif_box_rounded, (_) => const VideoConvertTool(gif: true)),
  ]),
  Studio('image', 'Image Studio', 'Convert and resize', Icons.image_rounded, const Color(0xFF8B5CF6), const Color(0xFFEC4899), [
    ToolEntry('img-convert', 'Batch Image Converter', 'JPG, PNG, WebP, HEIC, BMP, TIFF, GIF', Icons.auto_awesome_motion_rounded, (_) => const ImageConvertTool()),
    ToolEntry('img-resize', 'Image Resize', 'By percent, width, height or box', Icons.photo_size_select_large_rounded, (_) => const ImageResizeTool()),
  ]),
  Studio('photo', 'Photo Studio', 'Edit on the graphics chip', Icons.photo_filter_rounded, const Color(0xFFDB2777), const Color(0xFFF59E0B), [
    ToolEntry('photo-editor', 'Photo Editor', 'Crop, light, filters, hide faces, draw, text', Icons.auto_fix_high_rounded, (_) => const PhotoEditorTool()),
  ]),
  Studio('qr', 'QR Studio', 'Make and read codes', Icons.qr_code_2_rounded, const Color(0xFF0F766E), const Color(0xFF22C55E), [
    ToolEntry('qr-make', 'QR Code Maker', 'Links, Wi-Fi, contacts; styled PNG and SVG', Icons.qr_code_rounded, (_) => const QrMakerTool()),
    ToolEntry('qr-scan', 'QR & Barcode Scanner', 'Read codes in photos and screenshots', Icons.qr_code_scanner_rounded, (_) => const QrScanTool()),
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
  'Translation & language',
  'Private RAG & local AI',
  'SQL tools & schema generator',
  'BI & visualization',
  'Diagram Forge',
  'Code translation',
];

Iterable<(Studio, ToolEntry)> get allTools sync* {
  for (final s in studios) {
    for (final t in s.tools) {
      yield (s, t);
    }
  }
}
