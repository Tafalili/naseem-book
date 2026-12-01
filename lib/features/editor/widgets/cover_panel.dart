import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/money.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/theme/typography.dart';
import '../../../data/models/public_settings.dart';
import '../../../data/repositories/catalog_repository.dart';
import '../draft/book_draft.dart';
import '../draft/draft_controller.dart';

class CoverPanel extends ConsumerStatefulWidget {
  const CoverPanel({super.key});

  @override
  ConsumerState<CoverPanel> createState() => _CoverPanelState();
}

class _CoverPanelState extends ConsumerState<CoverPanel> {
  late final TextEditingController _name;
  late final TextEditingController _notes;

  static const _fonts = NFonts.choices;
  static const _colors = <int>[0xFF2B2622, 0xFF4F7A6C, 0xFFBF9A5A, 0xFF6D8FB3, 0xFFC97B84];

  @override
  void initState() {
    super.initState();
    final c = ref.read(draftProvider).draft!.cover;
    _name = TextEditingController(text: c.childName);
    _notes = TextEditingController(text: c.designerNotes);
  }

  @override
  void dispose() {
    _name.dispose();
    _notes.dispose();
    super.dispose();
  }

  CoverDesign get _c => ref.read(draftProvider).draft!.cover;
  void _update(CoverDesign c) => ref.read(draftProvider.notifier).updateCover(c);

  Future<void> _addPhoto() async {
    final ids = await ref.read(draftProvider.notifier).importPhotos(multiple: false);
    if (ids.isNotEmpty) _update(_c.copyWith(element: CoverElement(photoId: ids.first)));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cover = ref.watch(draftProvider.select((s) => s.draft!.cover));
    final settings = ref.watch(publicSettingsProvider).value;
    final designerPrice = settings?.priceOf(Addon.designerCover) ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('الغلاف', style: t.titleLarge),
        const SizedBox(height: NSpace.md),
        SegmentedButton<CoverMode>(
          segments: const [
            ButtonSegment(value: CoverMode.manual, label: Text('أصمّمه بنفسي'), icon: Icon(Icons.brush_outlined)),
            ButtonSegment(value: CoverMode.designer, label: Text('اتركه لذوقكم'), icon: Icon(Icons.auto_awesome_outlined)),
          ],
          selected: {cover.mode},
          onSelectionChanged: (s) => _update(cover.copyWith(mode: s.first)),
        ),
        const SizedBox(height: NSpace.lg),
        TextField(
          controller: _name,
          maxLength: 20,
          decoration: const InputDecoration(labelText: 'اسم الطفل على الغلاف', hintText: 'مثال: نسيم'),
          onChanged: (v) => _update(_c.copyWith(childName: v)),
        ),
        if (cover.mode == CoverMode.manual) ...[
          const SizedBox(height: NSpace.sm),
          Text('الخط', style: t.labelLarge),
          const SizedBox(height: NSpace.xs),
          Wrap(
            spacing: NSpace.sm,
            runSpacing: NSpace.sm,
            children: [
              for (final (family, label) in _fonts)
                ChoiceChip(
                  selected: cover.font == family,
                  onSelected: (_) => _update(cover.copyWith(font: family)),
                  label: Text(
                    cover.childName.trim().isEmpty ? label : cover.childName.trim(),
                    style: TextStyle(fontFamily: family, fontSize: 18),
                  ),
                ),
            ],
          ),
          const SizedBox(height: NSpace.md),
          Text('لون الاسم', style: t.labelLarge),
          const SizedBox(height: NSpace.xs),
          Wrap(
            spacing: NSpace.sm,
            children: [
              for (final c in _colors)
                GestureDetector(
                  onTap: () => _update(cover.copyWith(color: c)),
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: Color(c),
                      shape: BoxShape.circle,
                      border: Border.all(
                          color: cover.color == c ? NColors.ink : NColors.line,
                          width: cover.color == c ? 3 : 1),
                    ),
                  ),
                ),
            ],
          ),
          if (cover.childName.trim().isNotEmpty) ...[
            const SizedBox(height: NSpace.md),
            Text('حجم الاسم ومكانه', style: t.labelLarge),
            Text('اضغطي على الاسم بالغلاف، اسحبيه لتحريكه، ومن النقاط بالزوايا كبّريه، ومن علامة ↻ دوّريه. أو استعملي الشريطين.', style: t.bodySmall),
            Row(children: [
              const Icon(Icons.text_decrease_rounded, size: 20, color: NColors.inkMuted),
              Expanded(
                child: Slider(
                  min: NamePos.minScale,
                  max: NamePos.maxScale,
                  value: cover.namePos.scale.clamp(NamePos.minScale, NamePos.maxScale),
                  onChanged: (v) => _update(cover.copyWith(namePos: cover.namePos.copyWith(scale: v))),
                ),
              ),
              const Icon(Icons.text_increase_rounded, size: 20, color: NColors.inkMuted),
            ]),
            Row(children: [
              const Icon(Icons.rotate_left_rounded, size: 20, color: NColors.inkMuted),
              Expanded(
                child: Slider(
                  min: -math.pi,
                  max: math.pi,
                  value: cover.namePos.rot.clamp(-math.pi, math.pi),
                  onChanged: (v) => _update(cover.copyWith(namePos: cover.namePos.copyWith(rot: v))),
                ),
              ),
              const Icon(Icons.rotate_right_rounded, size: 20, color: NColors.inkMuted),
            ]),
            if (!cover.namePos.isDefault)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: () => _update(cover.copyWith(namePos: const NamePos())),
                  icon: const Icon(Icons.restart_alt_rounded, size: 18),
                  label: const Text('إرجاع الاسم لمكانه الأصلي'),
                ),
              ),
          ],
          const SizedBox(height: NSpace.lg),
          Text('صورة أو ملصق على الغلاف (اختياري)', style: t.labelLarge),
          Text('تقدرين تصممين اسم طفلك بأي تطبيق على خلفية بيضاء، تضيفينه هنا، وبعدين تشيلين الخلفية حتى يبقى الاسم بس.',
              style: t.bodySmall),
          const SizedBox(height: NSpace.xs),
          if (cover.element == null)
            OutlinedButton.icon(
              onPressed: _addPhoto,
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: const Text('أضيفي صورة على الغلاف'),
            )
          else ...[
            Text('اسحبي الصورة لتحريكها، وكبّريها أو دوّريها بإصبعين (أو بعجلة الفأرة).',
                style: t.bodySmall),
            Row(children: [
              const Icon(Icons.photo_size_select_small_rounded, size: 20, color: NColors.inkMuted),
              Expanded(
                child: Slider(
                  min: .12,
                  max: 1,
                  value: cover.element!.width.clamp(.12, 1.0),
                  onChanged: (v) => _update(cover.copyWith(element: cover.element!.copyWith(width: v))),
                ),
              ),
              const Icon(Icons.photo_size_select_large_rounded, size: 20, color: NColors.inkMuted),
            ]),
            if (cover.element!.rotation != 0)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: () => _update(cover.copyWith(element: cover.element!.copyWith(rotation: 0))),
                  icon: const Icon(Icons.rotate_left_rounded, size: 18),
                  label: const Text('إلغاء التدوير'),
                ),
              ),
            const SizedBox(height: NSpace.sm),
            _CutOutBox(element: cover.element!),
            const SizedBox(height: NSpace.xs),
            Wrap(spacing: NSpace.sm, children: [
              OutlinedButton(onPressed: _addPhoto, child: const Text('تغيير الصورة')),
              TextButton(
                onPressed: () => _update(cover.copyWith(clearElement: true)),
                child: const Text('إزالة'),
              ),
            ]),
          ],
          const SizedBox(height: NSpace.xs),
          Text('الملصقات الجاهزة تُضاف قريباً.', style: t.bodySmall),
        ] else ...[
          const SizedBox(height: NSpace.sm),
          Container(
            padding: const EdgeInsets.all(NSpace.md),
            decoration: const BoxDecoration(
              color: NColors.sageSoft,
              borderRadius: BorderRadius.all(NRadius.md),
            ),
            child: Text(
              'يصمم فريقنا غلافاً خاصاً باسم طفلك، ونرسل لكِ صورته قبل الطباعة.'
              '${designerPrice > 0 ? ' (+ ${formatIqd(designerPrice)})' : ''}',
              style: t.bodyMedium?.copyWith(color: NColors.sageDark),
            ),
          ),
          const SizedBox(height: NSpace.md),
          TextField(
            controller: _notes,
            maxLines: 3,
            maxLength: 300,
            decoration: const InputDecoration(
                labelText: 'ملاحظات للمصمم (اختياري)', hintText: 'ألوان تحبينها، فكرة معينة...'),
            onChanged: (v) => _update(_c.copyWith(designerNotes: v)),
          ),
        ],
      ],
    );
  }
}


/// "Remove the white background" for the cover picture: one tap, then a
/// strength slider and an undo. Also warns when the picture is too small to
/// print sharp at its current size.
class _CutOutBox extends ConsumerStatefulWidget {
  const _CutOutBox({required this.element});
  final CoverElement element;

  @override
  ConsumerState<_CutOutBox> createState() => _CutOutBoxState();
}

class _CutOutBoxState extends ConsumerState<_CutOutBox> {
  bool _busy = false;
  double? _tol;
  String? _error;

  Future<void> _run(double tol) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await ref.read(draftProvider.notifier).cutOutCoverElement(tol);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _tol = null;
      if (!ok) _error = 'ما گدرنا نشيل الخلفية. تأكدي إن الخلفية بيضاء وجرّبي مرة ثانية.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final el = widget.element;
    final draft = ref.watch(draftProvider.select((s) => s.draft!));
    final photo = draft.photo(el.photoId);
    final hasSource = el.sourcePhotoId != null && draft.photo(el.sourcePhotoId!) != null;

    // Cover is ~20 cm wide: at 300 DPI that is ~2360 px for the full width.
    final needPx = el.width * 2360;
    final lowRes = photo != null && photo.width < needPx * .6;

    return Container(
      padding: const EdgeInsets.all(NSpace.md),
      decoration: const BoxDecoration(
        color: NColors.sageSoft,
        borderRadius: BorderRadius.all(NRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!el.isCutOut) ...[
            FilledButton.icon(
              onPressed: _busy ? null : () => _run(.12),
              icon: _busy
                  ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.auto_fix_high_rounded),
              label: Text(_busy ? 'نشيل الخلفية…' : 'إزالة الخلفية البيضاء'),
            ),
            const SizedBox(height: NSpace.xs),
            Text('للأسماء والرسومات المصممة على خلفية بيضاء. يصير بجهازك وبدون أجور.',
                style: t.bodySmall?.copyWith(color: NColors.sageDark)),
          ] else ...[
            Row(children: [
              const Icon(Icons.check_circle_rounded, size: 18, color: NColors.sageDark),
              const SizedBox(width: NSpace.xs),
              Expanded(
                child: Text('تمت إزالة الخلفية', style: t.labelLarge?.copyWith(color: NColors.sageDark)),
              ),
              if (_busy) const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            ]),
            const SizedBox(height: NSpace.xs),
            Text('إذا بقت بقايا رمادية حول الحروف زيدي الإزالة، وإذا انمسحت أطراف الحروف قلليها.',
                style: t.bodySmall?.copyWith(color: NColors.sageDark)),
            Row(children: [
              Text('أقل', style: t.bodySmall),
              Expanded(
                child: Slider(
                  min: 0,
                  max: 1,
                  divisions: 20,
                  value: _tol ?? el.cutTolerance.clamp(0.0, 1.0),
                  onChanged: _busy || !hasSource ? null : (v) => setState(() => _tol = v),
                  onChangeEnd: _busy || !hasSource ? null : _run,
                ),
              ),
              Text('أكثر', style: t.bodySmall),
            ]),
            if (hasSource)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: _busy ? null : () => ref.read(draftProvider.notifier).undoCoverCutOut(),
                  icon: const Icon(Icons.undo_rounded, size: 18),
                  label: const Text('إرجاع الخلفية'),
                ),
              ),
          ],
          if (_error != null) ...[
            const SizedBox(height: NSpace.xs),
            Text(_error!, style: t.bodySmall?.copyWith(color: NColors.danger)),
          ],
          if (lowRes) ...[
            const SizedBox(height: NSpace.xs),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.warning_amber_rounded, size: 18, color: NColors.warning),
              const SizedBox(width: NSpace.xs),
              Expanded(
                child: Text(
                    'الصورة صغيرة على هذا الحجم وممكن تطلع مو حادة بالطباعة. صغّريها أو استعملي صورة بدقة أعلى.',
                    style: t.bodySmall),
              ),
            ]),
          ],
        ],
      ),
    );
  }
}
