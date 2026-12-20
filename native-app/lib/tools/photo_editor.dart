import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/imaging.dart';
import '../core/io.dart';
import '../core/widgets.dart';
import '../engine/photo_engine.dart';
import '../theme.dart';

/// Photo Editor: crop, straighten, light and colour, filters, hiding faces and number plates,
/// drawing and text. Every step runs on the GPU; the photo never leaves the device.
class PhotoEditorTool extends StatefulWidget {
  const PhotoEditorTool({super.key});
  @override
  State<PhotoEditorTool> createState() => _PhotoEditorToolState();
}

enum _Tool {
  crop('Crop', Icons.crop_rounded),
  adjust('Adjust', Icons.tune_rounded),
  filters('Filters', Icons.auto_awesome_rounded),
  retouch('Hide', Icons.blur_on_rounded),
  draw('Draw', Icons.brush_rounded),
  text('Text', Icons.title_rounded),
  save('Save', Icons.save_alt_rounded);

  const _Tool(this.label, this.icon);
  final String label;
  final IconData icon;
}

class _Snap {
  _Snap(this.base, this.adjust);
  final ui.Image base;
  final PhotoAdjust adjust;
}

const _aspects = <String, double?>{'Free': null, 'Original': 0, '1:1': 1, '4:3': 4 / 3, '3:2': 3 / 2, '16:9': 16 / 9, '4:5': 4 / 5, '9:16': 9 / 16};
const _drawColors = [Color(0xFFFF3B30), Color(0xFFFFCC00), Color(0xFF34C759), Color(0xFF0A84FF), Color(0xFFFFFFFF), Color(0xFF000000)];
const _maxEdge = 8192;
const _maxPixels = 40e6;

class _PhotoEditorToolState extends State<PhotoEditorTool> with ToolRunner {
  String name = 'photo';
  ui.Image? base, proxy, preview, original, straightened;
  PhotoAdjust adjust = PhotoAdjust();
  final history = <_Snap>[], future = <_Snap>[];
  _Tool tool = _Tool.adjust;
  bool comparing = false, loading = false;
  String? note;

  // Crop
  Rect crop = const Rect.fromLTWH(0, 0, 1, 1);
  String aspect = 'Free';
  double straighten = 0;
  String? _cropDrag;
  Offset? _dragStart;
  Rect? _cropAtStart;

  // Hide (retouch)
  RedactMode redact = RedactMode.blur;
  double strength = 50;
  Rect? _box;

  // Draw
  DrawKind drawKind = DrawKind.pen;
  Color drawColor = _drawColors.first;
  double drawSize = 8;
  List<Offset>? _stroke;

  // Text
  final textCtl = TextEditingController(text: 'Hello');
  double textSize = 60;
  Color textColor = const Color(0xFFFFFFFF);
  bool textBox = false;

  // Save
  ImgFormat format = ImgFormat.jpeg;
  int quality = 90;
  double scale = 1;

  @override
  void dispose() {
    textCtl.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- loading and history

  Future<void> _open() async {
    try {
      final picked = await pickInputs(extensions: imageInputExtensions, multiple: false);
      if (picked.isEmpty) return;
      setState(() {
        loading = true;
        error = null;
        note = null;
      });
      await PhotoGpu.ensureReady();
      final bytes = await picked.first.bytes();
      var image = await decodeImage(bytes);
      final k = math.min(1.0, math.min(_maxEdge / math.max(image.width, image.height), math.sqrt(_maxPixels / (image.width * image.height))));
      if (k < 1) {
        final w = (image.width * k).round(), h = (image.height * k).round();
        note = 'This photo is ${image.width} × ${image.height}; it was scaled to $w × $h to fit the graphics chip.';
        image = await decodeImage(bytes, width: w, height: h);
      }
      if (!mounted) return;
      setState(() {
        name = picked.first.stem;
        history.clear();
        future.clear();
        adjust = PhotoAdjust();
        tool = _Tool.adjust;
        outputs = [];
        _setBase(image);
        original = proxy!.clone();
        loading = false;
      });
    } catch (e) {
      setState(() => loading = false);
      showError(e);
    }
  }

  void _setBase(ui.Image image) {
    base = image;
    proxy = PhotoGpu.proxy(image);
    crop = const Rect.fromLTWH(0, 0, 1, 1);
    aspect = 'Free';
    straighten = 0;
    straightened = null;
    _refreshPreview();
  }

  void _refreshPreview() {
    if (proxy == null) return;
    preview = PhotoGpu.apply(proxy!, adjust);
  }

  void _push() {
    history.add(_Snap(base!, adjust.copy()));
    final limit = base!.width * base!.height > 12e6 ? 6 : 15;
    while (history.length > limit) {
      history.removeAt(0);
    }
    future.clear();
  }

  void _commit(ui.Image next) {
    _push();
    setState(() {
      _setBase(next);
      outputs = [];
    });
  }

  void _restore(_Snap s) {
    setState(() {
      _setBase(s.base);
      adjust = s.adjust.copy();
      _refreshPreview();
      outputs = [];
    });
  }

  void _undo() {
    if (history.isEmpty) return;
    future.add(_Snap(base!, adjust.copy()));
    _restore(history.removeLast());
  }

  void _redo() {
    if (future.isEmpty) return;
    history.add(_Snap(base!, adjust.copy()));
    _restore(future.removeLast());
  }

  /// Tools that draw on the pixels need the adjustments written in first.
  void _bakeAdjust() {
    if (base == null || adjust.isDefault) return;
    final baked = PhotoGpu.bake(base!, adjust);
    _push();
    adjust = PhotoAdjust();
    _setBase(baked);
  }

  void _applyCrop() {
    if (base == null) return;
    if (crop == const Rect.fromLTWH(0, 0, 1, 1) && straighten == 0) return;
    _commit(PhotoGpu.cropStraighten(base!, crop, straighten));
  }

  void _selectTool(_Tool next) {
    if (next == tool || base == null) {
      setState(() => tool = next);
      return;
    }
    setState(() {
      if (tool == _Tool.crop) _applyCrop();
      if (next == _Tool.crop || next == _Tool.retouch || next == _Tool.draw || next == _Tool.text) _bakeAdjust();
      tool = next;
      if (next == _Tool.crop) _updateStraightened();
    });
  }

  void _updateStraightened() {
    straightened = proxy == null ? null : (straighten == 0 ? proxy : PhotoGpu.cropStraighten(proxy!, const Rect.fromLTWH(0, 0, 1, 1), straighten));
  }

  // ---------------------------------------------------------------- pointer handling (positions are 0..1 of the shown photo)

  Offset _clamp01(Offset p) => Offset(p.dx.clamp(0.0, 1.0), p.dy.clamp(0.0, 1.0));

  void _panStart(Offset p, Size shown) {
    switch (tool) {
      case _Tool.crop:
        final grab = 24 / shown.shortestSide;
        final corners = {'tl': crop.topLeft, 'tr': crop.topRight, 'bl': crop.bottomLeft, 'br': crop.bottomRight};
        _cropDrag = null;
        for (final e in corners.entries) {
          if ((e.value - p).distance < grab) _cropDrag = e.key;
        }
        _cropDrag ??= crop.contains(p) ? 'move' : 'new';
        _dragStart = p;
        _cropAtStart = crop;
      case _Tool.retouch:
        _dragStart = _clamp01(p);
        _box = Rect.fromPoints(_dragStart!, _dragStart!);
      case _Tool.draw:
        _stroke = [_clamp01(p)];
      default:
        break;
    }
    setState(() {});
  }

  void _panUpdate(Offset p, Size shown) {
    switch (tool) {
      case _Tool.crop:
        _dragCrop(p, shown);
      case _Tool.retouch:
        if (_dragStart != null) _box = Rect.fromPoints(_dragStart!, _clamp01(p));
      case _Tool.draw:
        if (_stroke != null) {
          final q = _clamp01(p);
          if (drawKind == DrawKind.arrow || drawKind == DrawKind.box) {
            _stroke = [_stroke!.first, q];
          } else {
            _stroke!.add(q);
          }
        }
      default:
        break;
    }
    setState(() {});
  }

  void _panEnd() {
    final b = base;
    if (b == null) return;
    final w = b.width.toDouble(), h = b.height.toDouble();
    switch (tool) {
      case _Tool.retouch:
        final r = _box;
        _box = null;
        if (r != null && r.width * w >= 4 && r.height * h >= 4) {
          _commit(PhotoGpu.redact(b, Rect.fromLTRB(r.left * w, r.top * h, r.right * w, r.bottom * h), redact, strength: strength));
        }
      case _Tool.draw:
        final s = _stroke;
        _stroke = null;
        if (s != null && s.isNotEmpty) {
          _commit(PhotoGpu.drawMarks(b, [StrokeMark(drawKind, [for (final p in s) Offset(p.dx * w, p.dy * h)], drawColor, drawSize * math.max(w, h) / 1000)]));
        }
      default:
        break;
    }
    _cropDrag = null;
    setState(() {});
  }

  void _tap(Offset p) {
    final b = base;
    if (b == null || tool != _Tool.text || textCtl.text.trim().isEmpty) return;
    final w = b.width.toDouble(), h = b.height.toDouble();
    final size = textSize * math.max(w, h) / 1000;
    _commit(PhotoGpu.drawMarks(b, [
      TextMark(textCtl.text, Offset(p.dx * w, p.dy * h), size: size, color: textColor, background: textBox ? (textColor.computeLuminance() > 0.5 ? const Color(0xCC000000) : const Color(0xE6FFFFFF)) : null),
    ]));
  }

  /// Crop box ratio in 0..1 units, so the pixel ratio comes out as chosen.
  double? get _cropRatio {
    final r = _aspects[aspect];
    if (r == null || straightened == null) return null;
    final img = straightened!;
    final pixelRatio = r == 0 ? img.width / img.height : r;
    return pixelRatio * img.height / img.width;
  }

  void _dragCrop(Offset p, Size shown) {
    final start = _dragStart, from = _cropAtStart;
    if (start == null || from == null) return;
    final d = p - start;
    final min = 32 / shown.shortestSide;
    final ratio = _cropRatio;
    Rect next;
    if (_cropDrag == 'move') {
      final dx = d.dx.clamp(-from.left, 1 - from.right), dy = d.dy.clamp(-from.top, 1 - from.bottom);
      next = from.shift(Offset(dx, dy));
    } else {
      // Resize from the opposite corner (or from where a new box started).
      final anchor = switch (_cropDrag) {
        'tl' => from.bottomRight,
        'tr' => from.bottomLeft,
        'bl' => from.topRight,
        'br' => from.topLeft,
        _ => _clamp01(start),
      };
      final q = _clamp01(p);
      var w = (q.dx - anchor.dx).abs(), h = (q.dy - anchor.dy).abs();
      if (ratio != null) {
        if (w / ratio > h) {
          h = w / ratio;
        } else {
          w = h * ratio;
        }
      }
      final sx = q.dx >= anchor.dx ? 1 : -1, sy = q.dy >= anchor.dy ? 1 : -1;
      // Keep inside the frame, shrinking both sides together when the aspect is fixed.
      final maxW = sx > 0 ? 1 - anchor.dx : anchor.dx, maxH = sy > 0 ? 1 - anchor.dy : anchor.dy;
      final fit = math.min(1.0, math.min(maxW / math.max(w, 1e-6), maxH / math.max(h, 1e-6)));
      if (ratio != null) {
        w *= fit;
        h *= fit;
      } else {
        w = math.min(w, maxW);
        h = math.min(h, maxH);
      }
      w = math.max(w, min);
      h = math.max(h, ratio != null ? w / ratio : min);
      next = Rect.fromPoints(anchor, anchor + Offset(sx * w, sy * h));
      next = Rect.fromLTRB(next.left.clamp(0, 1), next.top.clamp(0, 1), next.right.clamp(0, 1), next.bottom.clamp(0, 1));
    }
    crop = next;
  }

  void _setAspect(String a) {
    setState(() {
      aspect = a;
      final r = _aspects[a];
      final img = straightened ?? proxy!;
      if (r == null) return;
      crop = r == 0 ? const Rect.fromLTWH(0, 0, 1, 1) : aspectCrop(img.width.toDouble(), img.height.toDouble(), r);
    });
  }

  // ---------------------------------------------------------------- saving

  Future<void> _save() => run((out) async {
        final b = base!;
        if (tool == _Tool.crop) _applyCrop();
        final w = math.max(1, (b.width * scale).round()), h = math.max(1, (b.height * scale).round());
        setProgress('Rendering $w × $h on the GPU…');
        final image = PhotoGpu.apply(base!, adjust, width: w, height: h);
        try {
          setProgress('Encoding ${format.label}…');
          final bytes = await encodeImage(image, format, quality: quality);
          await out.add('${name}_edited.${format.ext}', bytes);
        } finally {
          image.dispose();
        }
      });

  // ---------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width > 900;
    final mac = Theme.of(context).platform == TargetPlatform.macOS;
    final body = base == null
        ? _empty()
        : wide
            ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: _viewer()),
                const VerticalDivider(width: 1),
                SizedBox(width: 360, child: _panel()),
              ])
            : Column(children: [
                Expanded(flex: 5, child: _viewer()),
                const Divider(height: 1),
                Expanded(flex: 4, child: _panel()),
              ]);
    return CallbackShortcuts(
      bindings: {
        SingleActivator(LogicalKeyboardKey.keyZ, meta: mac, control: !mac): _undo,
        SingleActivator(LogicalKeyboardKey.keyZ, meta: mac, control: !mac, shift: true): _redo,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Photo Editor'),
            actions: [
              if (base != null) ...[
                IconButton(tooltip: 'Undo', onPressed: history.isEmpty ? null : _undo, icon: const Icon(Icons.undo_rounded)),
                IconButton(tooltip: 'Redo', onPressed: future.isEmpty ? null : _redo, icon: const Icon(Icons.redo_rounded)),
                Listener(
                  onPointerDown: (_) => setState(() => comparing = true),
                  onPointerUp: (_) => setState(() => comparing = false),
                  onPointerCancel: (_) => setState(() => comparing = false),
                  child: const IconButton(tooltip: 'Hold to see the original', onPressed: null, icon: Icon(Icons.compare_rounded)),
                ),
              ],
              IconButton(key: const ValueKey('photo-open'), tooltip: 'Open a photo', onPressed: loading ? null : _open, icon: const Icon(Icons.folder_open_rounded)),
              const SizedBox(width: 6),
            ],
          ),
          body: SafeArea(child: body),
        ),
      ),
    );
  }

  Widget _empty() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.photo_rounded, size: 56, color: OmniColors.accent),
              const SizedBox(height: 12),
              const Text('Crop, straighten, adjust light and colour, add filters, hide faces or number plates, draw and add text. '
                  'Editing runs on your graphics chip, and saved photos carry no location data.', textAlign: TextAlign.center, style: TextStyle(color: OmniColors.ink2, height: 1.45)),
              const SizedBox(height: 18),
              FilledButton.icon(key: const ValueKey('photo-open-big'), onPressed: loading ? null : _open, icon: const Icon(Icons.add_photo_alternate_rounded), label: Text(loading ? 'Opening…' : 'Open a photo')),
              if (error != null) ...[const SizedBox(height: 16), MessageBanner.error(error!)],
            ]),
          ),
        ),
      );

  ui.Image get _shown {
    if (comparing && original != null) return original!;
    if (tool == _Tool.crop) return straightened ?? proxy!;
    return preview ?? proxy!;
  }

  Widget _viewer() {
    final image = _shown;
    return Container(
      color: const Color(0xFF1B2530),
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(builder: (context, box) {
        final fitted = applyBoxFit(BoxFit.contain, Size(image.width.toDouble(), image.height.toDouble()), box.biggest).destination;
        final rect = Alignment.center.inscribe(fitted, Offset.zero & box.biggest);
        Offset norm(Offset local) => Offset(local.dx / rect.width, local.dy / rect.height);
        return Stack(children: [
          Positioned.fromRect(
            rect: rect,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (d) => _panStart(norm(d.localPosition), rect.size),
              onPanUpdate: (d) => _panUpdate(norm(d.localPosition), rect.size),
              onPanEnd: (_) => _panEnd(),
              onTapUp: (d) => _tap(norm(d.localPosition)),
              child: MouseRegion(
                cursor: tool == _Tool.text ? SystemMouseCursors.text : (tool == _Tool.save || tool == _Tool.adjust || tool == _Tool.filters ? MouseCursor.defer : SystemMouseCursors.precise),
                child: Stack(fit: StackFit.expand, children: [
                  RawImage(image: image, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
                  if (!comparing) CustomPaint(painter: _OverlayPainter(this)),
                ]),
              ),
            ),
          ),
        ]);
      }),
    );
  }

  Widget _panel() {
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 28), children: [
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final t in _Tool.values)
          ChoiceChip(
            key: ValueKey('photo-tool-${t.name}'),
            avatar: Icon(t.icon, size: 18),
            label: Text(t.label),
            selected: tool == t,
            onSelected: (_) => _selectTool(t),
          ),
      ]),
      const SizedBox(height: 14),
      Text('${base!.width} × ${base!.height} px', style: const TextStyle(color: OmniColors.ink2, fontSize: 13)),
      if (note != null) Padding(padding: const EdgeInsets.only(top: 8), child: MessageBanner.info(note!)),
      const SizedBox(height: 12),
      ...switch (tool) {
        _Tool.crop => _cropPanel(),
        _Tool.adjust => _adjustPanel(),
        _Tool.filters => _filtersPanel(),
        _Tool.retouch => _retouchPanel(),
        _Tool.draw => _drawPanel(),
        _Tool.text => _textPanel(),
        _Tool.save => _savePanel(),
      },
      if (error != null && tool != _Tool.save) ...[const SizedBox(height: 12), MessageBanner.error(error!)],
    ]);
  }

  List<Widget> _cropPanel() => [
        ChoiceRow<String>(label: 'Shape', options: {for (final a in _aspects.keys) a: a}, value: aspect, onChanged: _setAspect),
        LabeledSlider(
          label: 'Straighten',
          value: straighten,
          min: -45,
          max: 45,
          divisions: 180,
          format: (v) => '${v.toStringAsFixed(1)}°',
          onChanged: (v) => setState(() {
            straighten = v;
            _updateStraightened();
          }),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(onPressed: () => _commit(PhotoGpu.rotate90(base!, clockwise: false)), icon: const Icon(Icons.rotate_left_rounded), label: const Text('Rotate left')),
          OutlinedButton.icon(onPressed: () => _commit(PhotoGpu.rotate90(base!, clockwise: true)), icon: const Icon(Icons.rotate_right_rounded), label: const Text('Rotate right')),
          OutlinedButton.icon(onPressed: () => _commit(PhotoGpu.flip(base!, horizontal: true)), icon: const Icon(Icons.flip_rounded), label: const Text('Flip')),
          OutlinedButton.icon(
              onPressed: () => _commit(PhotoGpu.flip(base!, horizontal: false)),
              icon: const RotatedBox(quarterTurns: 1, child: Icon(Icons.flip_rounded)),
              label: const Text('Flip upside down')),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          FilledButton(key: const ValueKey('photo-apply-crop'), onPressed: () => setState(() {
                _applyCrop();
                _updateStraightened();
              }), child: const Text('Apply crop')),
          const SizedBox(width: 10),
          TextButton(
              onPressed: () => setState(() {
                    crop = const Rect.fromLTWH(0, 0, 1, 1);
                    aspect = 'Free';
                    straighten = 0;
                    _updateStraightened();
                  }),
              child: const Text('Reset')),
        ]),
        const SizedBox(height: 8),
        const Text('Drag a corner to resize the box, or drag inside it to move it.', style: TextStyle(color: OmniColors.ink2, fontSize: 13)),
      ];

  List<Widget> _adjustPanel() => [
        for (final s in adjustmentSpecs)
          LabeledSlider(
            label: s.label,
            value: adjust[s.id],
            min: s.min,
            max: s.max,
            divisions: (s.max - s.min).round(),
            format: (v) => v.round().toString(),
            onChanged: (v) => setState(() {
              adjust[s.id] = v.roundToDouble();
              adjust.filter = 'custom';
              _refreshPreview();
            }),
          ),
        TextButton(
            onPressed: adjust.isDefault
                ? null
                : () => setState(() {
                      _push();
                      adjust = PhotoAdjust();
                      _refreshPreview();
                    }),
            child: const Text('Reset all')),
      ];

  List<Widget> _filtersPanel() => [
        LayoutBuilder(builder: (context, box) {
          final cols = box.maxWidth > 300 ? 3 : 2;
          final tile = (box.maxWidth - (cols - 1) * 8) / cols;
          return Wrap(spacing: 8, runSpacing: 8, children: [
            for (final f in photoFilters)
              SizedBox(
                width: tile,
                child: _FilterTile(
                  key: ValueKey('photo-filter-${f.id}'),
                  filter: f,
                  source: proxy!,
                  selected: adjust.filter == f.id,
                  onTap: () => setState(() {
                    _push();
                    adjust = PhotoAdjust.fromFilter(f);
                    _refreshPreview();
                  }),
                ),
              ),
          ]);
        }),
        const SizedBox(height: 10),
        const Text('Fine-tune a filter in Adjust.', style: TextStyle(color: OmniColors.ink2, fontSize: 13)),
      ];

  List<Widget> _retouchPanel() => [
        ChoiceRow<RedactMode>(label: 'Effect', options: {for (final m in RedactMode.values) m: m.label}, value: redact, onChanged: (v) => setState(() => redact = v)),
        if (redact != RedactMode.black)
          LabeledSlider(label: 'Strength', value: strength, min: 0, max: 100, divisions: 100, format: (v) => v.round().toString(), onChanged: (v) => setState(() => strength = v)),
        const SizedBox(height: 6),
        const Text('Drag a box over a face, number plate or anything private. Black out is the safest: it cannot be undone by anyone who receives the photo.',
            style: TextStyle(color: OmniColors.ink2, fontSize: 13, height: 1.4)),
      ];

  List<Widget> _drawPanel() => [
        ChoiceRow<DrawKind>(label: 'Tool', options: {for (final k in DrawKind.values) k: k.label}, value: drawKind, onChanged: (v) => setState(() => drawKind = v)),
        _colorRow(drawColor, (c) => setState(() => drawColor = c)),
        LabeledSlider(label: 'Size', value: drawSize, min: 2, max: 60, divisions: 58, format: (v) => v.round().toString(), onChanged: (v) => setState(() => drawSize = v)),
        const Text('Draw on the photo with your finger, pen or mouse.', style: TextStyle(color: OmniColors.ink2, fontSize: 13)),
      ];

  List<Widget> _textPanel() => [
        TextField(key: const ValueKey('photo-text'), controller: textCtl, maxLines: 3, minLines: 1, decoration: const InputDecoration(labelText: 'Text')),
        const SizedBox(height: 10),
        _colorRow(textColor, (c) => setState(() => textColor = c)),
        LabeledSlider(label: 'Size', value: textSize, min: 16, max: 220, divisions: 204, format: (v) => v.round().toString(), onChanged: (v) => setState(() => textSize = v)),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Label background'), value: textBox, onChanged: (v) => setState(() => textBox = v)),
        const Text('Tap the photo where the text should go.', style: TextStyle(color: OmniColors.ink2, fontSize: 13)),
      ];

  List<Widget> _savePanel() {
    final formats = ImgFormat.usable.where((f) => f == ImgFormat.jpeg || f == ImgFormat.png || f == ImgFormat.webp || f == ImgFormat.heic).toList();
    final w = (base!.width * scale).round(), h = (base!.height * scale).round();
    return [
      ChoiceRow<ImgFormat>(label: 'Format', options: {for (final f in formats) f: f.label}, value: format, onChanged: (v) => setState(() => format = v)),
      if (format != ImgFormat.png)
        LabeledSlider(label: 'Quality', value: quality.toDouble(), min: 40, max: 100, divisions: 60, format: (v) => v.round().toString(), onChanged: (v) => setState(() => quality = v.round())),
      ChoiceRow<double>(label: 'Size', options: {1.0: 'Full size', 0.75: '75%', 0.5: '50%', 0.25: '25%'}, value: scale, onChanged: (v) => setState(() => scale = v)),
      Text('$w × $h px. Location and camera details are not kept.', style: const TextStyle(color: OmniColors.ink2, fontSize: 13)),
      const SizedBox(height: 12),
      RunBar(label: 'Save photo', onRun: _save, busy: busy, progress: progress),
      if (error != null) ...[const SizedBox(height: 12), MessageBanner.error(error!)],
      if (outputs.isNotEmpty) ...[const SizedBox(height: 12), ResultsPanel(outputs: outputs, took: took)],
    ];
  }

  Widget _colorRow(Color value, ValueChanged<Color> onChanged) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Wrap(spacing: 8, children: [
          for (final c in _drawColors)
            InkWell(
              onTap: () => onChanged(c),
              customBorder: const CircleBorder(),
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(color: c, shape: BoxShape.circle, border: Border.all(color: c == value ? OmniColors.accent : OmniColors.lineStrong, width: c == value ? 3 : 1)),
              ),
            ),
        ]),
      );
}

class _FilterTile extends StatefulWidget {
  const _FilterTile({super.key, required this.filter, required this.source, required this.selected, required this.onTap});
  final PhotoFilter filter;
  final ui.Image source;
  final bool selected;
  final VoidCallback onTap;
  @override
  State<_FilterTile> createState() => _FilterTileState();
}

class _FilterTileState extends State<_FilterTile> {
  ui.Image? thumb;
  ui.Image? _from;

  @override
  void dispose() {
    thumb?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_from != widget.source) {
      thumb?.dispose();
      final s = widget.source;
      final k = 220 / math.max(s.width, s.height);
      thumb = PhotoGpu.apply(s, PhotoAdjust.fromFilter(widget.filter), width: math.max(1, (s.width * k).round()), height: math.max(1, (s.height * k).round()), force: true);
      _from = widget.source;
    }
    return InkWell(
      onTap: widget.onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: widget.selected ? OmniColors.accent : OmniColors.line, width: widget.selected ? 2.5 : 1)),
        child: Column(children: [
          AspectRatio(aspectRatio: 1, child: ClipRRect(borderRadius: BorderRadius.circular(7), child: RawImage(image: thumb, fit: BoxFit.cover))),
          const SizedBox(height: 4),
          Text(widget.filter.label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ]),
      ),
    );
  }
}

/// Crop box, the box being dragged for hiding, and the stroke being drawn.
class _OverlayPainter extends CustomPainter {
  _OverlayPainter(this.s);
  final _PhotoEditorToolState s;

  @override
  void paint(Canvas canvas, Size size) {
    Rect toView(Rect r) => Rect.fromLTRB(r.left * size.width, r.top * size.height, r.right * size.width, r.bottom * size.height);
    if (s.tool == _Tool.crop) {
      final r = toView(s.crop);
      final shade = Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRect(r);
      canvas.drawPath(shade, Paint()..color = const Color(0x99000000));
      final line = Paint()
        ..color = const Color(0xFFFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5;
      canvas.drawRect(r, line);
      final thin = Paint()
        ..color = const Color(0x88FFFFFF)
        ..strokeWidth = 0.8;
      for (var i = 1; i < 3; i++) {
        canvas.drawLine(Offset(r.left + r.width * i / 3, r.top), Offset(r.left + r.width * i / 3, r.bottom), thin);
        canvas.drawLine(Offset(r.left, r.top + r.height * i / 3), Offset(r.right, r.top + r.height * i / 3), thin);
      }
      final handle = Paint()..color = const Color(0xFFFFFFFF);
      for (final c in [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight]) {
        canvas.drawCircle(c, 7, handle);
      }
    }
    if (s.tool == _Tool.retouch && s._box != null) {
      final r = toView(s._box!);
      canvas.drawRect(r, Paint()..color = const Color(0x33FFFFFF));
      canvas.drawRect(
          r,
          Paint()
            ..color = const Color(0xFFFFFFFF)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2);
    }
    if (s.tool == _Tool.draw && s._stroke != null && s.base != null) {
      final k = size.width / s.base!.width;
      final widthPx = s.drawSize * math.max(s.base!.width, s.base!.height) / 1000 * k;
      StrokeMark(s.drawKind, [for (final p in s._stroke!) Offset(p.dx * size.width, p.dy * size.height)], s.drawColor, widthPx).paint(canvas);
    }
  }

  @override
  bool shouldRepaint(_OverlayPainter old) => true;
}
