import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format/money.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../data/models/page_template.dart';
import '../../data/models/product.dart';
import '../../data/models/public_settings.dart';
import '../../data/repositories/catalog_repository.dart';
import '../../shared/widgets/layout.dart';
import 'draft/book_draft.dart';
import 'draft/draft_controller.dart';
import 'widgets/cover_panel.dart';
import 'widgets/page_canvas.dart';
import 'widgets/photo_tray.dart';
import '../../core/theme/lazy_fonts.dart';

/// Room around the editor page for text handles that reach past its edge.
const double _handleRoom = 22;

class EditorPage extends ConsumerStatefulWidget {
  const EditorPage({super.key, required this.book});
  final String book; // book id: the product slug, or slug~suffix for another child
  String get slug => slugOfBook(book);

  @override
  ConsumerState<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends ConsumerState<EditorPage> {
  int _index = 0; // 0 = cover
  String? _selected;

  @override
  void initState() {
    super.initState();
    LazyFonts.ensure();
    ref.read(draftProvider.notifier).load(widget.book);
  }

  void _go(int i, int count) => setState(() {
        _index = i.clamp(0, count - 1);
        _selected = null;
      });

  @override
  Widget build(BuildContext context) {
    final templates = ref.watch(templatesProvider(widget.slug));
    final product = ref.watch(productBySlugProvider(widget.slug)).value;
    final draft = ref.watch(draftProvider.select((s) => s.draft));

    return Scaffold(
      body: SafeArea(
        child: templates.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => LoadError(onRetry: () => ref.invalidate(templatesProvider(widget.slug))),
          data: (pages) {
            if (draft == null || draft.bookId != widget.book || pages.isEmpty || product == null) {
              return const Center(child: CircularProgressIndicator());
            }
            // books without cover options start at page 1
            if (!product.coverCustom) pages = pages.where((p) => !p.isCover).toList();
            final namePrice = namePriceOf(ref, product);
            // Before designing: with the child's name (paid) or without.
            if (product.coverCustom && draft.cover.nameChoice == null) {
              return _NameChoice(
                price: namePrice,
                onBack: () => context.go(Routes.product(widget.slug)),
                onPick: (named) => ref.read(draftProvider.notifier).setNamed(named),
              );
            }
            return _EditorBody(
              namePrice: namePrice,
              textPrice: settingsPrice(ref, product),
              productTitle: product.title,
              slug: widget.slug,
              book: widget.book,
              pages: pages,
              draft: draft,
              index: _index.clamp(0, pages.length - 1),
              selected: _selected,
              onIndex: (i) => _go(i, pages.length),
              onSelect: (id) => setState(() => _selected = id),
            );
          },
        ),
      ),
    );
  }
}

class _EditorBody extends ConsumerWidget {
  const _EditorBody({
    required this.namePrice,
    required this.textPrice,
    required this.productTitle,
    required this.slug,
    required this.book,
    required this.pages,
    required this.draft,
    required this.index,
    required this.selected,
    required this.onIndex,
    required this.onSelect,
  });

  final String slug, book;
  final int namePrice;
  final int textPrice;
  final String productTitle;
  final List<PageTemplate> pages;
  final BookDraft draft;
  final int index;
  final String? selected;
  final ValueChanged<int> onIndex;
  final ValueChanged<String?> onSelect;

  PageTemplate get page => pages[index];

  List<String> get _allSlotIds => [for (final p in pages) ...p.photoSlots.map((s) => s.id)];

  /// Where a tray photo goes: the selected slot, else the first empty slot on this page.
  String? _targetSlot() {
    if (selected != null && page.photoSlots.any((s) => s.id == selected)) return selected;
    for (final s in page.photoSlots) {
      if (!draft.placements.containsKey(s.id)) return s.id;
    }
    return null;
  }

  Future<void> _assign(BuildContext context, WidgetRef ref, String photoId) async {
    final target = _targetSlot();
    if (target == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('اختاري إطاراً في الصفحة أولاً، أو انتقلي لصفحة فيها إطار فارغ')));
      return;
    }
    final replacing = target == selected;
    await ref.read(draftProvider.notifier).place(target, photoId);
    // Filling an empty frame keeps the next tap going to the next empty one;
    // replacing keeps the frame selected for adjustment.
    if (!replacing) onSelect(null);
  }

  Future<void> _onSlotTap(BuildContext context, WidgetRef ref, PhotoSlot s) async {
    if (draft.placements.containsKey(s.id)) {
      onSelect(selected == s.id ? null : s.id);
      return;
    }
    onSelect(s.id);
    final ids = await ref.read(draftProvider.notifier).importPhotos(multiple: false);
    if (ids.isNotEmpty) await ref.read(draftProvider.notifier).place(s.id, ids.first);
  }

  Future<void> _editText(BuildContext context, WidgetRef ref, TextSlot t) async {
    final price = textPrice;
    final c = TextEditingController(text: draft.texts[t.id] ?? '');
    var box = draft.textBox(t.id);
    final result = await showDialog<(String, TextBox)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('نص مطبوع'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'اختياري تماماً. إن تركتِه فارغاً تبقى الأسطر لتكتبي عليها بخط يدك.'
                    '${price > 0 ? '\nالنص المطبوع إضافة بسعر ${formatIqd(price)} للكتاب.' : ''}',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: NSpace.md),
                  TextField(
                    controller: c,
                    autofocus: true,
                    maxLines: t.lines,
                    maxLength: t.lines * 70,
                    style: TextStyle(fontFamily: box.font ?? NFonts.naskh, fontSize: 18),
                    decoration: const InputDecoration(hintText: 'اكتبي هنا...'),
                  ),
                  Text('الخط', style: Theme.of(ctx).textTheme.labelLarge),
                  const SizedBox(height: NSpace.xs),
                  Wrap(spacing: NSpace.sm, runSpacing: NSpace.sm, children: [
                    for (final (family, label) in NFonts.choices)
                      ChoiceChip(
                        selected: (box.font ?? NFonts.naskh) == family,
                        onSelected: (_) => setD(() => box = box.copyWith(font: family)),
                        label: Text(label, style: TextStyle(fontFamily: family, fontSize: 17)),
                      ),
                  ]),
                  const SizedBox(height: NSpace.md),
                  Text('الحجم', style: Theme.of(ctx).textTheme.labelLarge),
                  Row(children: [
                    const Icon(Icons.text_decrease_rounded, size: 20, color: NColors.inkMuted),
                    Expanded(
                      child: Slider(
                        min: TextBox.minScale,
                        max: TextBox.maxScale,
                        value: box.scale.clamp(TextBox.minScale, TextBox.maxScale),
                        onChanged: (v) => setD(() => box = box.copyWith(scale: v)),
                      ),
                    ),
                    const Icon(Icons.text_increase_rounded, size: 20, color: NColors.inkMuted),
                  ]),
                  Text('الاتجاه', style: Theme.of(ctx).textTheme.labelLarge),
                  Row(children: [
                    const Icon(Icons.rotate_left_rounded, size: 20, color: NColors.inkMuted),
                    Expanded(
                      child: Slider(
                        min: -math.pi,
                        max: math.pi,
                        value: box.rot.clamp(-math.pi, math.pi),
                        onChanged: (v) => setD(() => box = box.copyWith(rot: v)),
                      ),
                    ),
                    const Icon(Icons.rotate_right_rounded, size: 20, color: NColors.inkMuted),
                  ]),
                  Text('بعد الحفظ اسحبي النص لأي مكان، ومن النقاط بالزوايا كبّريه، ومن علامة ↻ تحت دوّريه.',
                      style: Theme.of(ctx).textTheme.bodySmall),
                  if (box.scale != 1 || box.rot != 0 || box.dx != 0 || box.dy != 0)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        onPressed: () => setD(() => box = box.resetPlacement()),
                        icon: const Icon(Icons.restart_alt_rounded, size: 18),
                        label: const Text('إرجاع النص لمكانه وحجمه الأصلي'),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, ('', box)), child: const Text('مسح')),
            FilledButton(onPressed: () => Navigator.pop(ctx, (c.text, box)), child: const Text('حفظ')),
          ],
        ),
      ),
    );
    if (result != null) {
      final n = ref.read(draftProvider.notifier);
      await n.setText(t.id, result.$1);
      await n.updateTextBox(t.id, result.$2);
      // Show the handles right away so the text can be moved.
      if (result.$1.trim().isNotEmpty) onSelect(t.id);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final filled = _allSlotIds.where(draft.placements.containsKey).length;
    final total = _allSlotIds.length;

    final canvas = PageCanvas(
      template: page,
      draft: draft,
      // a book without a name keeps the plain cover, locked
      interactive: !(page.isCover && draft.cover.plain),
      selectedSlotId: selected,
      onSlotTap: (s) => _onSlotTap(context, ref, s),
      onTextTap: (t) => _editText(context, ref, t),
      onTextSelect: (t) => onSelect(t.id),
      onPlacementChanged: (id, p) => ref.read(draftProvider.notifier).updatePlacement(id, p),
      onCoverElementChanged: (e) =>
          ref.read(draftProvider.notifier).updateCover(draft.cover.copyWith(element: e)),
      onCoverNameChanged: (np) =>
          ref.read(draftProvider.notifier).updateCover(draft.cover.copyWith(namePos: np)),
      onTextBoxChanged: (id, box) => ref.read(draftProvider.notifier).updateTextBox(id, box),
      margin: _handleRoom,
      pageShadow: wide ? NShadow.lifted : NShadow.soft,
    );

    final panel = page.isCover
        ? (draft.cover.plain ? _PlainCoverPanel(price: namePrice) : const CoverPanel())
        : _PagePanel(
            page: page,
            draft: draft,
            selected: selected,
            onPick: (id) => _assign(context, ref, id),
            onAutoFill: () async {
              final n = await ref.read(draftProvider.notifier).autoFill(_allSlotIds);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(n == 0 ? 'لا توجد صور غير مستخدمة أو إطارات فارغة' : 'وُزّعت $n صورة على الإطارات الفارغة')));
              }
            },
            onClear: (id) {
              ref.read(draftProvider.notifier).clearSlot(id);
              onSelect(null);
            },
            onRotate: (id) {
              final p = draft.placements[id];
              if (p != null) {
                ref.read(draftProvider.notifier).updatePlacement(id, p.copyWith(rot: p.rot + 1, dx: 0, dy: 0));
              }
            },
            onZoom: (id, z) {
              final p = draft.placements[id];
              if (p != null) {
                ref.read(draftProvider.notifier).updatePlacement(id, p.copyWith(scale: z));
              }
            },
            onReset: (id) {
              final p = draft.placements[id];
              if (p != null) {
                ref.read(draftProvider.notifier).updatePlacement(id, p.copyWith(scale: 1, dx: 0, dy: 0));
              }
            },
          );

    final topBar = _TopBar(
      title: productTitle,
      filled: filled,
      total: total,
      onBack: () => context.go(Routes.product(slug)),
      onPreview: () => context.go(Routes.preview(book)),
    );

    final nav = _PageNav(
      index: index,
      count: pages.length,
      title: page.isCover ? 'الغلاف' : 'صفحة ${page.pageNumber} · ${page.title}',
      onIndex: onIndex,
    );

    if (wide) {
      return Column(
        children: [
          topBar,
          const Divider(height: 1, color: NColors.line),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 132,
                  child: _Thumbnails(pages: pages, draft: draft, index: index, onIndex: onIndex),
                ),
                const VerticalDivider(width: 1, color: NColors.line),
                Expanded(
                  child: Column(
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.all(NSpace.lg),
                          child: Center(child: canvas),
                        ),
                      ),
                      nav,
                    ],
                  ),
                ),
                const VerticalDivider(width: 1, color: NColors.line),
                SizedBox(
                  width: 360,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(NSpace.lg),
                    child: panel,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        topBar,
        SizedBox(
          height: 86,
          child: _Thumbnails(
              pages: pages, draft: draft, index: index, onIndex: onIndex, horizontal: true),
        ),
        const Divider(height: 1, color: NColors.line),
        Expanded(
          child: SingleChildScrollView(
            // The canvas brings its own margin (room for the text handles).
            padding: const EdgeInsets.only(bottom: NSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520 + 2 * _handleRoom),
                    child: canvas,
                  ),
                ),
                const SizedBox(height: NSpace.sm),
                Padding(padding: const EdgeInsets.symmetric(horizontal: NSpace.md), child: panel),
              ],
            ),
          ),
        ),
        nav,
      ],
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.filled,
    required this.total,
    required this.onBack,
    required this.onPreview,
    this.title = 'كتاب نسيم',
  });
  final String title;
  final int filled, total;
  final VoidCallback onBack, onPreview;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final mobile = isMobile(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: NSpace.sm, vertical: NSpace.sm),
      child: Row(
        children: [
          IconButton(
            tooltip: 'رجوع',
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          Expanded(
            child: Text(title.startsWith('كتاب') ? 'تصميم $title' : 'تصميم كتاب $title',
                style: (mobile ? t.titleMedium : t.titleLarge), overflow: TextOverflow.ellipsis),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: const BoxDecoration(
              color: NColors.sageSoft,
              borderRadius: BorderRadius.all(NRadius.pill),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.photo_outlined, size: 16, color: NColors.sageDark),
              const SizedBox(width: 6),
              Text('$filled / $total', style: t.labelLarge?.copyWith(color: NColors.sageDark)),
            ]),
          ),
          const SizedBox(width: NSpace.sm),
          if (!mobile) ...[
            const Icon(Icons.cloud_done_outlined, size: 18, color: NColors.inkMuted),
            const SizedBox(width: 4),
            Text('محفوظ على جهازك', style: t.labelSmall),
            const SizedBox(width: NSpace.md),
          ],
          FilledButton.icon(
            onPressed: onPreview,
            icon: const Icon(Icons.menu_book_outlined, size: 18),
            label: const Text('معاينة'),
          ),
          const SizedBox(width: NSpace.sm),
        ],
      ),
    );
  }
}

class _PageNav extends StatelessWidget {
  const _PageNav({required this.index, required this.count, required this.title, required this.onIndex});
  final int index, count;
  final String title;
  final ValueChanged<int> onIndex;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: NColors.surface,
      padding: const EdgeInsets.symmetric(horizontal: NSpace.sm, vertical: 6),
      child: Row(
        children: [
          IconButton(
            tooltip: 'السابقة',
            onPressed: index > 0 ? () => onIndex(index - 1) : null,
            icon: const Icon(Icons.chevron_left_rounded),
          ),
          Expanded(
            child: Text(title,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall),
          ),
          IconButton(
            tooltip: 'التالية',
            onPressed: index < count - 1 ? () => onIndex(index + 1) : null,
            icon: const Icon(Icons.chevron_right_rounded),
          ),
        ],
      ),
    );
  }
}

class _Thumbnails extends StatelessWidget {
  const _Thumbnails({
    required this.pages,
    required this.draft,
    required this.index,
    required this.onIndex,
    this.horizontal = false,
  });
  final List<PageTemplate> pages;
  final BookDraft draft;
  final int index;
  final ValueChanged<int> onIndex;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return ListView.separated(
      scrollDirection: horizontal ? Axis.horizontal : Axis.vertical,
      padding: const EdgeInsets.all(NSpace.sm),
      itemCount: pages.length,
      separatorBuilder: (_, _) => const SizedBox(width: NSpace.sm, height: NSpace.sm),
      itemBuilder: (_, i) {
        final p = pages[i];
        final total = p.photoSlots.length;
        final filled = p.photoSlots.where((s) => draft.placements.containsKey(s.id)).length;
        final done = p.isCover ? (draft.cover.plain || draft.cover.childName.trim().isNotEmpty) : filled == total;
        final bg = p.background;
        return GestureDetector(
          onTap: () => onIndex(i),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  children: [
                    Container(
                      width: horizontal ? 44 : 96,
                      decoration: BoxDecoration(
                        border: Border.all(
                            color: i == index ? NColors.sage : NColors.line, width: i == index ? 3 : 1),
                        borderRadius: const BorderRadius.all(Radius.circular(4)),
                      ),
                      child: AspectRatio(
                        aspectRatio: p.widthMm / p.heightMm,
                        child: bg == null ? const SizedBox() : Image(image: bg, fit: BoxFit.cover),
                      ),
                    ),
                    if (total > 0 || p.isCover)
                      PositionedDirectional(
                        bottom: 2,
                        start: 2,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: done ? NColors.sage : const Color(0xCC3B3631),
                            borderRadius: const BorderRadius.all(NRadius.pill),
                          ),
                          child: done
                              ? const Icon(Icons.check, size: 10, color: Colors.white)
                              : Text(p.isCover ? '!' : '$filled/$total',
                                  style: const TextStyle(color: Colors.white, fontSize: 9)),
                        ),
                      ),
                  ],
                ),
                if (!horizontal) ...[
                  const SizedBox(height: 2),
                  Text(p.isCover ? 'الغلاف' : '${p.pageNumber}', style: t.labelSmall),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PagePanel extends StatelessWidget {
  const _PagePanel({
    required this.page,
    required this.draft,
    required this.selected,
    required this.onPick,
    required this.onAutoFill,
    required this.onClear,
    required this.onReset,
    required this.onZoom,
    required this.onRotate,
  });

  final PageTemplate page;
  final BookDraft draft;
  final String? selected;
  final ValueChanged<String> onPick;
  final VoidCallback onAutoFill;
  final ValueChanged<String> onClear, onReset;
  final void Function(String slotId, double zoom) onZoom;
  final ValueChanged<String> onRotate;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final sel = page.photoSlots.where((s) => s.id == selected).firstOrNull;
    final selFilled = sel != null && draft.placements.containsKey(sel.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(page.title, style: t.titleLarge),
        const SizedBox(height: NSpace.xs),
        Text(
          page.photoSlots.isEmpty
              ? 'لا توجد صور في هذه الصفحة. تُطبع كما هي، وتكتبين عليها بخط يدك.'
              : 'اضغطي على إطار لإضافة صورة. لضبطها اضغطي عليها مرة (يظهر حولها إطار أخضر)، ثم اسحبيها بإصبعك لتحريكها، وكبّريها بإصبعين أو من شريط التكبير.',
          style: t.bodySmall,
        ),
        if (selFilled) ...[
          const SizedBox(height: NSpace.md),
          Row(children: [
            const Icon(Icons.zoom_out_rounded, size: 20, color: NColors.inkMuted),
            Expanded(
              child: Slider(
                min: 1,
                max: 4,
                value: draft.placements[sel.id]!.scale.clamp(1.0, 4.0),
                onChanged: (z) => onZoom(sel.id, z),
              ),
            ),
            const Icon(Icons.zoom_in_rounded, size: 20, color: NColors.inkMuted),
          ]),
          Wrap(spacing: NSpace.sm, runSpacing: NSpace.sm, children: [
            OutlinedButton.icon(
              onPressed: () => onRotate(sel.id),
              icon: const Icon(Icons.rotate_90_degrees_cw_outlined, size: 18),
              label: const Text('تدوير الصورة'),
            ),
            OutlinedButton.icon(
              onPressed: () => onReset(sel.id),
              icon: const Icon(Icons.fit_screen_outlined, size: 18),
              label: const Text('ملاءمة الإطار'),
            ),
            TextButton.icon(
              onPressed: () => onClear(sel.id),
              icon: const Icon(Icons.delete_outline, size: 18),
              label: const Text('إزالة الصورة'),
            ),
          ]),
        ],
        const SizedBox(height: NSpace.lg),
        PhotoTray(onPick: onPick),
        if (draft.photos.isNotEmpty) ...[
          const SizedBox(height: NSpace.md),
          TextButton.icon(
            onPressed: onAutoFill,
            icon: const Icon(Icons.auto_fix_high_outlined),
            label: const Text('وزّعي الصور غير المستخدمة تلقائياً'),
          ),
        ],
      ],
    );
  }
}

int namePriceOf(WidgetRef ref, Product product) {
  final s = ref.watch(publicSettingsProvider).value;
  return s == null ? 0 : product.priceOf(Addon.childName, s);
}

int settingsPrice(WidgetRef ref, Product product) {
  final s = ref.watch(publicSettingsProvider).value;
  return s == null ? 0 : product.priceOf(Addon.printedText, s);
}


/// Asked once before designing: a book with the child's name on the cover
/// (paid) or without (the plain «نسيم» cover, locked).
class _NameChoice extends StatelessWidget {
  const _NameChoice({required this.price, required this.onPick, required this.onBack});
  final int price;
  final VoidCallback onBack;
  final ValueChanged<bool> onPick;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    Widget option({
      required IconData icon,
      required String title,
      required String body,
      required String badge,
      required bool named,
      bool primary = false,
    }) =>
        Material(
          color: primary ? NColors.sageSoft : NColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: const BorderRadius.all(NRadius.lg),
            side: BorderSide(color: primary ? NColors.sage : NColors.line, width: primary ? 2 : 1),
          ),
          child: InkWell(
            borderRadius: const BorderRadius.all(NRadius.lg),
            onTap: () => onPick(named),
            child: Padding(
              padding: const EdgeInsets.all(NSpace.lg),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(icon, size: 30, color: NColors.sageDark),
                const SizedBox(width: NSpace.md),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(title, style: t.titleMedium)),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: NSpace.sm, vertical: 2),
                        decoration: BoxDecoration(
                          color: primary ? NColors.sage : NColors.sageSoft,
                          borderRadius: const BorderRadius.all(NRadius.sm),
                        ),
                        child: Text(badge,
                            style: t.labelMedium?.copyWith(color: primary ? Colors.white : NColors.sageDark)),
                      ),
                    ]),
                    const SizedBox(height: NSpace.xs),
                    Text(body, style: t.bodyMedium?.copyWith(color: NColors.inkMuted)),
                  ]),
                ),
              ]),
            ),
          ),
        );

    return Column(children: [
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: IconButton(
          onPressed: onBack,
          icon: const Icon(Icons.arrow_forward_rounded),
        ),
      ),
      Expanded(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(NSpace.lg),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('قبل ما تبدين: الكتاب باسم طفلك؟', style: t.headlineSmall, textAlign: TextAlign.center),
                const SizedBox(height: NSpace.sm),
                Text('اختاري مرة وحدة، وتكدرين تغيرين رأيك بعدين من صفحة الغلاف.',
                    style: t.bodyMedium?.copyWith(color: NColors.inkMuted), textAlign: TextAlign.center),
                const SizedBox(height: NSpace.lg),
                option(
                  icon: Icons.edit_rounded,
                  title: 'باسم طفلك',
                  body: 'تكتبين اسم طفلك على الغلاف وتختارين الخط واللون، وتكدرين تضيفين اسم مصمم كصورة.',
                  badge: price > 0 ? '+ ${formatIqd(price)}' : 'مع الكتاب',
                  named: true,
                  primary: true,
                ),
                const SizedBox(height: NSpace.md),
                option(
                  icon: Icons.lock_outline_rounded,
                  title: 'بدون اسم',
                  body: 'الغلاف يبقى بتصميمه الأصلي باسم «${CoverDesign.plainName}» فقط، ومقفول ما يتغير.',
                  badge: 'بدون أجور',
                  named: false,
                ),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }
}

/// Cover page of a book ordered without a name: locked, with a way back.
class _PlainCoverPanel extends ConsumerWidget {
  const _PlainCoverPanel({required this.price});
  final int price;

  Future<void> _unlock(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.warning_amber_rounded, color: NColors.warning, size: 32),
        title: const Text('تصميم الغلاف باسم طفلك'),
        content: Text(price > 0
            ? 'إلغاء القفل يخليكِ تكتبين اسم طفلك على الغلاف، ويُضاف ${formatIqd(price)} على سعر الكتاب. متأكدة؟'
            : 'إلغاء القفل يخليكِ تكتبين اسم طفلك على الغلاف. متأكدة؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('لا، يبقى بدون اسم')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('نعم، أريد الاسم')),
        ],
      ),
    );
    if (ok == true) await ref.read(draftProvider.notifier).setNamed(true);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('الغلاف', style: t.titleLarge),
      const SizedBox(height: NSpace.sm),
      Container(
        padding: const EdgeInsets.all(NSpace.md),
        decoration: const BoxDecoration(color: NColors.sageSoft, borderRadius: BorderRadius.all(NRadius.md)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.lock_rounded, color: NColors.sageDark),
          const SizedBox(width: NSpace.sm),
          Expanded(
            child: Text(
              'اخترتِ كتاب بدون اسم، فالغلاف يبقى باسم «${CoverDesign.plainName}» ومقفول. كمّلي تصميم الصفحات من الأسهم تحت.',
              style: t.bodyMedium?.copyWith(color: NColors.sageDark),
            ),
          ),
        ]),
      ),
      const SizedBox(height: NSpace.sm),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: () => _unlock(context, ref),
          icon: const Icon(Icons.lock_open_rounded, size: 18),
          label: Text(price > 0 ? 'إلغاء القفل وكتابة الاسم (+ ${formatIqd(price)})' : 'إلغاء القفل وكتابة الاسم'),
        ),
      ),
    ]);
  }
}
