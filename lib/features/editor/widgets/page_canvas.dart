import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/tokens.dart';
import '../../../core/theme/typography.dart';
import '../../../data/models/page_template.dart';
import '../draft/book_draft.dart';
import '../draft/draft_controller.dart';

double _rad(double deg) => deg * math.pi / 180;

/// Renders one page (or the cover) at any size from its mm template.
/// When [interactive], slots are tappable and the selected photo can be
/// panned/zoomed in place.
class PageCanvas extends StatelessWidget {
  const PageCanvas({
    super.key,
    required this.template,
    required this.draft,
    this.interactive = false,
    this.selectedSlotId,
    this.onSlotTap,
    this.onTextTap,
    this.onTextSelect,
    this.onPlacementChanged,
    this.onCoverElementChanged,
    this.onCoverElementTap,
    this.onCoverNameChanged,
    this.onTextBoxChanged,
    this.margin = 0,
    this.pageShadow,
  });

  /// Room (px) around the page for text handles that reach past its edge.
  /// The movable texts are drawn in this larger area so their handles stay
  /// touchable; the page itself is clipped as usual.
  final double margin;

  /// Shadow under the page when [margin] > 0.
  final List<BoxShadow>? pageShadow;

  final PageTemplate template;
  final BookDraft draft;
  final bool interactive;
  final String? selectedSlotId;
  final void Function(PhotoSlot slot)? onSlotTap;
  final void Function(TextSlot slot)? onTextTap;

  /// Selects a movable text (shows its handles). Without it, handles show always.
  final void Function(TextSlot slot)? onTextSelect;
  final void Function(String slotId, Placement p)? onPlacementChanged;
  final void Function(CoverElement e)? onCoverElementChanged;
  final VoidCallback? onCoverElementTap;
  final ValueChanged<NamePos>? onCoverNameChanged;
  final void Function(String slotId, TextBox box)? onTextBoxChanged;

  @override
  Widget build(BuildContext context) {
    if (margin <= 0) {
      return AspectRatio(
        aspectRatio: template.widthMm / template.heightMm,
        child: LayoutBuilder(builder: (context, c) => _page(c.maxWidth)),
      );
    }
    final m = margin, ratio = template.heightMm / template.widthMm;
    return LayoutBuilder(
      builder: (context, c) {
        var pw = c.maxWidth - 2 * m;
        if (c.maxHeight.isFinite) pw = math.min(pw, (c.maxHeight - 2 * m) / ratio);
        pw = math.max(pw, 10);
        final size = Size(pw, pw * ratio);
        final k = pw / template.widthMm;
        Widget page = SizedBox.fromSize(size: size, child: _page(pw));
        if (pageShadow != null) {
          page = DecoratedBox(decoration: BoxDecoration(boxShadow: pageShadow), child: page);
        }
        return SizedBox(
          width: pw + 2 * m,
          height: size.height + 2 * m,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(left: m, top: m, width: size.width, height: size.height, child: page),
              for (final t in template.textSlots)
                if (_isFree(t)) _free(t, k, size, m),
            ],
          ),
        );
      },
    );
  }

  Widget _page(double width) {
    final k = width / template.widthMm; // px per mm
    final size = Size(width, width * template.heightMm / template.widthMm);
    final bg = template.background;
    return ClipRect(
      child: Stack(
        children: [
          Positioned.fill(
            child: bg == null
                ? const ColoredBox(color: NColors.surface)
                : Image(image: bg, fit: BoxFit.fill, gaplessPlayback: true),
          ),
          for (final s in template.photoSlots)
            _positioned(
              k,
              s.x,
              s.y,
              s.w,
              s.h,
              s.rotation,
              _PhotoSlotView(
                slot: s,
                k: k,
                placement: draft.placements[s.id],
                photo: draft.placements[s.id] == null ? null : draft.photo(draft.placements[s.id]!.photoId),
                interactive: interactive,
                selected: selectedSlotId == s.id,
                onTap: onSlotTap == null ? null : () => onSlotTap!(s),
                onChanged: onPlacementChanged == null ? null : (p) => onPlacementChanged!(s.id, p),
              ),
            ),
          for (final t in template.textSlots)
            if (!_isFree(t))
              _positioned(k, t.x, t.y, t.w, t.h, t.rotation, _textSlot(t, k))
            else if (margin == 0)
              _free(t, k, size, 0),
          if (template.isCover && draft.cover.element != null)
            _CoverElementView(
              element: draft.cover.element!,
              photo: draft.photo(draft.cover.element!.photoId),
              size: size,
              interactive: interactive,
              onChanged: onCoverElementChanged,
              onTap: onCoverElementTap,
            ),
        ],
      ),
    );
  }

  bool _isFree(TextSlot t) =>
      (template.isCover && t.kind == TextKind.childName && draft.cover.childName.trim().isNotEmpty) ||
      (t.kind == TextKind.memory && (draft.texts[t.id] ?? '').isNotEmpty);

  /// The movable text for [t]; [origin] is where the page starts in the
  /// stack that holds it (the editor's [margin]).
  Widget _free(TextSlot t, double k, Size size, double origin) {
    if (t.kind == TextKind.childName) {
      return _FreeTextBox(
        slot: t,
        origin: origin,
        k: k,
        size: size,
        pos: (
          dx: draft.cover.namePos.dx,
          dy: draft.cover.namePos.dy,
          scale: draft.cover.namePos.scale,
          rot: draft.cover.namePos.rot,
        ),
        interactive: interactive && onCoverNameChanged != null,
        selected: selectedSlotId == t.id,
        onSelect: onTextSelect == null ? null : () => onTextSelect!(t),
        onChanged: onCoverNameChanged == null
            ? null
            : (p) => onCoverNameChanged!(NamePos(dx: p.dx, dy: p.dy, scale: p.scale, rot: p.rot)),
        builder: (scale) => FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            draft.cover.childName.trim(),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: draft.cover.font,
              fontSize: t.fontSizeMm * k * scale,
              height: 1.25,
              color: Color(draft.cover.color),
            ),
          ),
        ),
      );
    }
    return _FreeTextBox(
      slot: t,
      origin: origin,
      k: k,
      size: size,
      pos: (
        dx: draft.textBox(t.id).dx,
        dy: draft.textBox(t.id).dy,
        scale: draft.textBox(t.id).scale,
        rot: draft.textBox(t.id).rot,
      ),
      interactive: interactive && onTextBoxChanged != null,
      selected: selectedSlotId == t.id,
      onSelect: onTextSelect == null ? null : () => onTextSelect!(t),
      onTap: interactive && onTextTap != null ? () => onTextTap!(t) : null,
      onChanged: onTextBoxChanged == null
          ? null
          : (p) => onTextBoxChanged!(
              t.id,
              draft.textBox(t.id).copyWith(dx: p.dx, dy: p.dy, scale: p.scale, rot: p.rot),
            ),
      builder: (scale) => memoryText(t, k, draft.texts[t.id]!, draft.textBox(t.id).font, scale),
    );
  }

  Widget _positioned(double k, double x, double y, double w, double h, double rot, Widget child) =>
      Positioned(
        left: x * k,
        top: y * k,
        width: w * k,
        height: h * k,
        child: rot == 0 ? child : Transform.rotate(angle: _rad(rot), child: child),
      );

  Widget _textSlot(TextSlot t, double k) {
    final cover = draft.cover;
    if (t.kind == TextKind.childName) {
      final onCover = template.isCover;
      final name = onCover && cover.plain ? CoverDesign.plainName : cover.childName.trim();
      if (name.isEmpty) {
        return onCover && interactive
            ? _Hint(label: 'اسم طفلك هنا', k: k, onTap: null)
            : const SizedBox.shrink();
      }
      return FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          name,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: onCover ? cover.font : NFonts.naskh,
            fontSize: t.fontSizeMm * k,
            height: 1.25,
            color: onCover ? Color(cover.color) : NColors.ink,
          ),
        ),
      );
    }
    final text = draft.texts[t.id];
    final tap = interactive && onTextTap != null ? () => onTextTap!(t) : null;
    if (text == null || text.isEmpty) {
      return interactive
          ? _Hint(label: 'نص مطبوع (اختياري)', k: k, onTap: tap, icon: Icons.edit_note_rounded)
          : const SizedBox.shrink();
    }
    return GestureDetector(onTap: tap, child: memoryText(t, k, text, null, 1));
  }
}

/// A printed memory text inside its (possibly scaled) box. Mirrored in print_export.dart.
Widget memoryText(TextSlot t, double k, String text, String? font, double scale) => Text(
  text,
  maxLines: t.lines,
  overflow: TextOverflow.ellipsis,
  textAlign: TextAlign.start,
  style: TextStyle(
    fontFamily: font ?? NFonts.naskh,
    fontSize: t.fontSizeMm * k * scale,
    height: t.h / t.lines / t.fontSizeMm,
    color: NColors.ink,
  ),
);

class _Hint extends StatelessWidget {
  const _Hint({required this.label, required this.k, this.onTap, this.icon});
  final String label;
  final double k;
  final VoidCallback? onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final size = (k * 4.2).clamp(9.0, 15.0);
    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
        child: Container(
          decoration: BoxDecoration(
            color: NColors.surface.withValues(alpha: .55),
            borderRadius: const BorderRadius.all(Radius.circular(6)),
            border: Border.all(color: NColors.sage.withValues(alpha: .6)),
          ),
          alignment: Alignment.center,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) Icon(icon, size: size + 2, color: NColors.sageDark),
                  if (icon != null) const SizedBox(width: 4),
                  Text(
                    label,
                    style: TextStyle(fontSize: size, color: NColors.sageDark),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PhotoSlotView extends ConsumerStatefulWidget {
  const _PhotoSlotView({
    required this.slot,
    required this.k,
    required this.placement,
    required this.photo,
    required this.interactive,
    required this.selected,
    this.onTap,
    this.onChanged,
  });

  final PhotoSlot slot;
  final double k;
  final Placement? placement;
  final PhotoRef? photo;
  final bool interactive;
  final bool selected;
  final VoidCallback? onTap;
  final ValueChanged<Placement>? onChanged;

  @override
  ConsumerState<_PhotoSlotView> createState() => _PhotoSlotViewState();
}

class _PhotoSlotViewState extends ConsumerState<_PhotoSlotView> {
  Placement? _live; // during a gesture
  Placement? _start;
  Offset _startFocal = Offset.zero;

  Placement? get _p => _live ?? widget.placement;

  Size get _slotPx => Size(widget.slot.w * widget.k, widget.slot.h * widget.k);

  Placement _clamp(Placement p) {
    final photo = widget.photo;
    if (photo == null) return p;
    final s = _slotPx;
    final (pw, ph) = _dims(photo, p.rot);
    final base = math.max(s.width / pw, s.height / ph);
    final scale = p.scale.clamp(1.0, 4.0);
    final dw = pw * base * scale, dh = ph * base * scale;
    final mx = (dw - s.width) / 2 / s.width, my = (dh - s.height) / 2 / s.height;
    return p.copyWith(scale: scale, dx: p.dx.clamp(-mx, mx), dy: p.dy.clamp(-my, my));
  }

  /// Photo size as shown, after quarter turns.
  static (double, double) _dims(PhotoRef photo, int rot) => rot.isOdd
      ? (photo.height.toDouble(), photo.width.toDouble())
      : (photo.width.toDouble(), photo.height.toDouble());

  bool get _editable => widget.interactive && widget.selected && widget.placement != null;

  void _commit() {
    if (_live != null) widget.onChanged?.call(_live!);
    _live = null;
    _start = null;
  }

  @override
  Widget build(BuildContext context) {
    final s = _slotPx;
    final r = widget.slot.radius * widget.k;
    final p = _p;
    Widget content;
    if (p == null || widget.photo == null) {
      content = widget.interactive ? _empty(s) : const SizedBox.expand();
    } else {
      final bytes = ref.watch(photoPreviewProvider(p.photoId)).value;
      final (pw, ph) = _dims(widget.photo!, p.rot);
      final base = math.max(s.width / pw, s.height / ph);
      final dw = pw * base * p.scale, dh = ph * base * p.scale;
      content = Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: (s.width - dw) / 2 + p.dx * s.width,
            top: (s.height - dh) / 2 + p.dy * s.height,
            width: dw,
            height: dh,
            child: bytes == null
                ? const ColoredBox(color: NColors.surfaceAlt)
                : RotatedBox(
                    quarterTurns: p.rot,
                    child: Image.memory(bytes, fit: BoxFit.fill, gaplessPlayback: true),
                  ),
          ),
        ],
      );
    }

    Widget clipped = switch (widget.slot.shape) {
      SlotShape.ellipse => ClipOval(child: content),
      SlotShape.rounded => ClipRRect(borderRadius: BorderRadius.circular(r), child: content),
      SlotShape.rect => ClipRect(child: content),
    };

    if (widget.interactive) {
      clipped = Stack(
        fit: StackFit.expand,
        children: [
          clipped,
          IgnorePointer(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(widget.slot.shape == SlotShape.rect ? 0 : r),
                border: widget.selected ? Border.all(color: NColors.sage, width: 3) : null,
              ),
            ),
          ),
        ],
      );
    }

    if (!widget.interactive) return clipped;

    return Listener(
      onPointerSignal: (e) {
        if (!_editable || e is! PointerScrollEvent) return;
        final next = _clamp(
          widget.placement!.copyWith(scale: widget.placement!.scale * (e.scrollDelta.dy > 0 ? .93 : 1.07)),
        );
        widget.onChanged?.call(next);
      },
      child: MouseRegion(
        cursor: _editable ? SystemMouseCursors.move : SystemMouseCursors.click,
        child: Manipulator(
          enabled: _editable,
          onTap: widget.onTap,
          onStart: (d) {
            _start = widget.placement;
            _startFocal = d.focalPoint;
          },
          onUpdate: (d) {
            final st = _start;
            if (st == null) return;
            final delta = d.focalPoint - _startFocal;
            setState(
              () => _live = _clamp(
                st.copyWith(
                  scale: st.scale * d.scale,
                  dx: st.dx + delta.dx / s.width,
                  dy: st.dy + delta.dy / s.height,
                ),
              ),
            );
          },
          onEnd: () => setState(_commit),
          child: clipped,
        ),
      ),
    );
  }

  Widget _empty(Size s) {
    final icon = (math.min(s.width, s.height) * .22).clamp(14.0, 40.0);
    return Container(
      color: NColors.surface.withValues(alpha: widget.selected ? .75 : .55),
      alignment: Alignment.center,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add_a_photo_outlined, size: icon, color: NColors.sageDark),
            if (s.width > 90)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'أضيفي صورة',
                  style: TextStyle(fontSize: icon * .42, color: NColors.sageDark),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CoverElementView extends ConsumerStatefulWidget {
  const _CoverElementView({
    required this.element,
    required this.photo,
    required this.size,
    required this.interactive,
    this.onChanged,
    this.onTap,
  });

  final CoverElement element;
  final PhotoRef? photo;
  final Size size;
  final bool interactive;
  final ValueChanged<CoverElement>? onChanged;
  final VoidCallback? onTap;

  @override
  ConsumerState<_CoverElementView> createState() => _CoverElementViewState();
}

class _CoverElementViewState extends ConsumerState<_CoverElementView> {
  CoverElement? _live, _start;
  Offset _startFocal = Offset.zero;

  @override
  Widget build(BuildContext context) {
    final e = _live ?? widget.element;
    final photo = widget.photo;
    if (photo == null) return const SizedBox.shrink();
    final w = e.width * widget.size.width;
    final h = w * photo.height / photo.width;
    final bytes = ref.watch(photoPreviewProvider(e.photoId)).value;
    Widget img = bytes == null
        ? const ColoredBox(color: NColors.surfaceAlt)
        : Image.memory(bytes, fit: BoxFit.fill, gaplessPlayback: true);
    img = ClipRRect(borderRadius: BorderRadius.circular(w * .04), child: img);
    if (widget.interactive) {
      img = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border.all(
            color: _live != null ? NColors.sage : NColors.sage.withValues(alpha: .5),
            width: 2,
          ),
          borderRadius: BorderRadius.circular(w * .04),
        ),
        child: img,
      );
    }
    return Positioned(
      left: e.cx * widget.size.width - w / 2,
      top: e.cy * widget.size.height - h / 2,
      width: w,
      height: h,
      child: Transform.rotate(
        angle: e.rotation,
        child: !widget.interactive
            ? img
            : MouseRegion(
                cursor: SystemMouseCursors.move,
                child: Listener(
                  onPointerSignal: (ev) {
                    if (ev is! PointerScrollEvent) return;
                    final f = ev.scrollDelta.dy > 0 ? .95 : 1.05;
                    widget.onChanged?.call(
                      widget.element.copyWith(width: (widget.element.width * f).clamp(.12, 1.0)),
                    );
                  },
                  child: Manipulator(
                    onTap: widget.onTap,
                    onStart: (d) {
                      _start = widget.element;
                      _startFocal = d.focalPoint;
                    },
                    onUpdate: (d) {
                      final st = _start;
                      if (st == null) return;
                      final delta = d.focalPoint - _startFocal;
                      setState(
                        () => _live = st.copyWith(
                          cx: (st.cx + delta.dx / widget.size.width).clamp(0.0, 1.0),
                          cy: (st.cy + delta.dy / widget.size.height).clamp(0.0, 1.0),
                          width: (st.width * d.scale).clamp(.12, 1.0),
                          rotation: st.rotation + d.rotation,
                        ),
                      );
                    },
                    onEnd: () {
                      if (_live != null) widget.onChanged?.call(_live!);
                      setState(() {
                        _live = null;
                        _start = null;
                      });
                    },
                    child: img,
                  ),
                ),
              ),
      ),
    );
  }
}

/// Position of a free text box: centre offset (fractions of the page),
/// size multiplier and extra rotation in radians.
typedef BoxPos = ({double dx, double dy, double scale, double rot});

/// A text that starts in its template box and can be dragged, pinched
/// (size), twisted (rotation) or wheel-zoomed. Used for the cover name and
/// the printed memory texts.
///
/// Like Canva: a first tap selects it and shows four corner handles (drag to
/// resize), a rotate handle below and, when [onTap] is set, an edit button
/// above. Tapping the selected text (or the edit button) calls [onTap].
class _FreeTextBox extends StatefulWidget {
  const _FreeTextBox({
    required this.slot,
    required this.k,
    required this.size,
    required this.pos,
    required this.interactive,
    required this.builder,
    this.origin = 0,
    this.selected = false,
    this.onSelect,
    this.onChanged,
    this.onTap,
  });

  final TextSlot slot;
  final double k;
  final Size size;
  final BoxPos pos;
  final bool interactive;
  final double origin;
  final bool selected;
  final VoidCallback? onSelect;
  final Widget Function(double scale) builder;
  final ValueChanged<BoxPos>? onChanged;
  final VoidCallback? onTap;

  @override
  State<_FreeTextBox> createState() => _FreeTextBoxState();
}

class _FreeTextBoxState extends State<_FreeTextBox> {
  /// Room around the box for the handles (they sit outside the text).
  static const double _pad = 44;
  static const double _handle = 14, _hit = 36, _stem = 26;

  final _key = GlobalKey();
  BoxPos? _live, _start;
  Offset _startFocal = Offset.zero;
  Offset _center = Offset.zero;
  bool _wasSelected = false;

  BoxPos _clamp(BoxPos p) {
    final t = widget.slot, sz = widget.size, k = widget.k;
    final cx0 = (t.x + t.w / 2) * k / sz.width, cy0 = (t.y + t.h / 2) * k / sz.height;
    var r = p.rot % (2 * math.pi);
    if (r > math.pi) r -= 2 * math.pi;
    return (
      dx: p.dx.clamp(-cx0, 1 - cx0),
      dy: p.dy.clamp(-cy0, 1 - cy0),
      scale: p.scale.clamp(NamePos.minScale, NamePos.maxScale),
      rot: r,
    );
  }

  bool get _showHandles => widget.interactive && (widget.selected || widget.onSelect == null);

  void _begin(Offset focal) {
    _start = widget.pos;
    _startFocal = focal;
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    if (box != null) _center = box.localToGlobal(box.size.center(Offset.zero));
    _wasSelected = widget.selected || widget.onSelect == null;
    if (!_wasSelected) widget.onSelect?.call();
  }

  void _finish() {
    if (_live != null) widget.onChanged?.call(_live!);
    setState(() {
      _live = null;
      _start = null;
    });
  }

  void _move(ScaleUpdateDetails d) {
    final st = _start;
    if (st == null) return;
    final sz = widget.size;
    final delta = d.focalPoint - _startFocal;
    setState(
      () => _live = _clamp((
        dx: st.dx + delta.dx / sz.width,
        dy: st.dy + delta.dy / sz.height,
        scale: st.scale * d.scale,
        rot: st.rot + d.rotation,
      )),
    );
  }

  void _resize(ScaleUpdateDetails d) {
    final st = _start;
    if (st == null) return;
    final d0 = (_startFocal - _center).distance;
    if (d0 < 4) return;
    final f = (d.focalPoint - _center).distance / d0;
    setState(() => _live = _clamp((dx: st.dx, dy: st.dy, scale: st.scale * f, rot: st.rot)));
  }

  void _rotate(ScaleUpdateDetails d) {
    final st = _start;
    if (st == null) return;
    final a0 = (_startFocal - _center).direction, a1 = (d.focalPoint - _center).direction;
    var r = st.rot + (a1 - a0);
    // Snap to straight angles (every 90°) within ~4°.
    final q = (r / (math.pi / 2)).roundToDouble() * (math.pi / 2);
    if ((r - q).abs() < .07) r = q;
    setState(() => _live = _clamp((dx: st.dx, dy: st.dy, scale: st.scale, rot: r)));
  }

  Widget _dot(Widget face, GestureScaleUpdateCallback onUpdate, MouseCursor cursor) {
    return SizedBox(
      width: _hit,
      height: _hit,
      child: MouseRegion(
        cursor: cursor,
        child: Manipulator(
          onStart: (d) => _begin(d.focalPoint),
          onUpdate: onUpdate,
          onEnd: _finish,
          child: Center(child: face),
        ),
      ),
    );
  }

  static Widget _circle({double size = _handle, Widget? icon}) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: Colors.white,
      shape: BoxShape.circle,
      border: Border.all(color: NColors.sage, width: 2),
      boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 3, offset: Offset(0, 1))],
    ),
    child: icon,
  );

  @override
  Widget build(BuildContext context) {
    final t = widget.slot, k = widget.k, sz = widget.size;
    final np = _live ?? widget.pos;
    final w = t.w * k * np.scale, h = t.h * k * np.scale;
    final cx = (t.x + t.w / 2) * k + np.dx * sz.width;
    final cy = (t.y + t.h / 2) * k + np.dy * sz.height;
    final handles = _showHandles;

    Widget box = widget.builder(np.scale);
    if (widget.interactive) {
      box = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.all(Radius.circular(handles ? 2 : 6)),
          border: Border.all(
            color: handles || _live != null ? NColors.sage : NColors.sage.withValues(alpha: .45),
            width: handles || _live != null ? 2 : 1,
          ),
        ),
        child: box,
      );
      box = Listener(
        onPointerSignal: (e) {
          if (e is! PointerScrollEvent) return;
          final p = widget.pos;
          widget.onChanged?.call(
            _clamp((dx: p.dx, dy: p.dy, scale: p.scale * (e.scrollDelta.dy > 0 ? .95 : 1.05), rot: p.rot)),
          );
        },
        child: MouseRegion(
          cursor: SystemMouseCursors.move,
          child: Manipulator(
            // First touch selects (in onStart); tapping it again edits it.
            onTap: () {
              if (_wasSelected) widget.onTap?.call();
            },
            onStart: (d) => _begin(d.focalPoint),
            onUpdate: _move,
            onEnd: _finish,
            child: box,
          ),
        ),
      );
    }

    final children = <Widget>[Positioned(left: _pad, top: _pad, width: w, height: h, child: box)];
    if (handles) {
      const half = _hit / 2;
      final ink = Container(width: 2, height: _stem - 8, color: NColors.sage);
      for (final c in [
        (Offset(_pad, _pad), SystemMouseCursors.resizeUpLeft),
        (Offset(_pad + w, _pad), SystemMouseCursors.resizeUpRight),
        (Offset(_pad, _pad + h), SystemMouseCursors.resizeDownLeft),
        (Offset(_pad + w, _pad + h), SystemMouseCursors.resizeDownRight),
      ]) {
        children.add(
          Positioned(left: c.$1.dx - half, top: c.$1.dy - half, child: _dot(_circle(), _resize, c.$2)),
        );
      }
      // Rotate handle under the box, joined by a short stem; edit button
      // above. Swapped when the box sits too low for the handle to fit.
      final flip = cy + h / 2 + _stem + 4 + half > sz.height + widget.origin;
      final rotTop = flip ? _pad - _stem - half - 4 : _pad + h + _stem - half + 4;
      final editTop = flip ? _pad + h + _stem - half : _pad - _stem - half;
      children.add(
        Positioned(
          left: _pad + w / 2 - 1,
          top: flip ? _pad - _stem + 4 : _pad + h + 4,
          child: IgnorePointer(child: ink),
        ),
      );
      children.add(
        Positioned(
          left: _pad + w / 2 - half,
          top: rotTop,
          child: _dot(
            _circle(size: 22, icon: const Icon(Icons.rotate_right, size: 15, color: NColors.sage)),
            _rotate,
            SystemMouseCursors.grab,
          ),
        ),
      );
      if (widget.onTap != null) {
        children.add(
          Positioned(
            left: _pad + w / 2 - half,
            top: editTop,
            child: SizedBox(
              width: _hit,
              height: _hit,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onTap,
                child: Center(
                  child: _circle(size: 22, icon: const Icon(Icons.edit, size: 13, color: NColors.sage)),
                ),
              ),
            ),
          ),
        );
      }
    }

    final angle = _rad(t.rotation) + np.rot;
    final body = SizedBox(
      key: _key,
      width: w + 2 * _pad,
      height: h + 2 * _pad,
      child: Stack(clipBehavior: Clip.none, children: children),
    );
    return Positioned(
      left: widget.origin + cx - w / 2 - _pad,
      top: widget.origin + cy - h / 2 - _pad,
      width: w + 2 * _pad,
      height: h + 2 * _pad,
      child: angle == 0 ? body : Transform.rotate(angle: angle, child: body),
    );
  }
}

/// Drag / pinch / rotate that wins over the page's scrolling as soon as a
/// finger touches it (otherwise on phones the scroll view takes every drag).
/// A short touch without movement still counts as a tap.
class Manipulator extends StatefulWidget {
  const Manipulator({
    super.key,
    required this.child,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    this.onTap,
    this.enabled = true,
  });

  final Widget child;
  final GestureScaleStartCallback onStart;
  final GestureScaleUpdateCallback onUpdate;
  final VoidCallback onEnd;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  State<Manipulator> createState() => _ManipulatorState();
}

class _ManipulatorState extends State<Manipulator> {
  Offset _origin = Offset.zero;
  double _travel = 0;
  bool _multi = false;
  DateTime _t0 = DateTime.now();

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return GestureDetector(behavior: HitTestBehavior.opaque, onTap: widget.onTap, child: widget.child);
    }
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        _EagerScaleRecognizer: GestureRecognizerFactoryWithHandlers<_EagerScaleRecognizer>(
          () => _EagerScaleRecognizer(debugOwner: this),
          (r) => r
            ..onStart = (d) {
              _origin = d.focalPoint;
              _travel = 0;
              _multi = d.pointerCount > 1;
              _t0 = DateTime.now();
              widget.onStart(d);
            }
            ..onUpdate = (d) {
              _travel = math.max(_travel, (d.focalPoint - _origin).distance);
              if (d.pointerCount > 1) _multi = true;
              widget.onUpdate(d);
            }
            ..onEnd = (_) {
              final tap =
                  !_multi &&
                  _travel < 8 &&
                  DateTime.now().difference(_t0) < const Duration(milliseconds: 350);
              widget.onEnd();
              if (tap) widget.onTap?.call();
            },
        ),
      },
      child: widget.child,
    );
  }
}

class _EagerScaleRecognizer extends ScaleGestureRecognizer {
  _EagerScaleRecognizer({super.debugOwner});

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

/// A read-only page scaled to fill its parent (cropping the few mm where the
/// cover's aspect differs from the page's).
class FittedPage extends StatelessWidget {
  const FittedPage({super.key, required this.template, required this.draft});
  final PageTemplate template;
  final BookDraft draft;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: template.widthMm * 4,
        height: template.heightMm * 4,
        child: PageCanvas(template: template, draft: draft),
      ),
    );
  }
}
