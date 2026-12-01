import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import '../../core/theme/tokens.dart';
import '../editor/draft/image_tools.dart';
import 'data/admin_repository.dart';

/// «كتاب جديد»: name, price, cover image and all page images in one go.
/// Creates the book hidden from the store; frames and text lines are then
/// drawn in the template editor. Returns the new book's slug.
Future<String?> showNewBookDialog(BuildContext context) =>
    showDialog<String>(context: context, barrierDismissible: false, builder: (_) => const _NewBookDialog());

class _NewBookDialog extends ConsumerStatefulWidget {
  const _NewBookDialog();
  @override
  ConsumerState<_NewBookDialog> createState() => _NewBookDialogState();
}

class _NewBookDialogState extends ConsumerState<_NewBookDialog> {
  final _title = TextEditingController();
  final _price = TextEditingController();
  final _tagline = TextEditingController();
  final _slug = TextEditingController(text: 'book-${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}');
  bool _coverCustom = true;
  web.File? _cover;
  List<web.File> _pages = [];
  bool _busy = false;
  String? _progress, _error;

  @override
  void dispose() {
    _title.dispose();
    _price.dispose();
    _tagline.dispose();
    _slug.dispose();
    super.dispose();
  }

  /// Natural order: p2 before p10.
  static int _natural(String a, String b) {
    final re = RegExp(r'(\d+)|(\D+)');
    final x = re.allMatches(a.toLowerCase()).toList(), y = re.allMatches(b.toLowerCase()).toList();
    for (var i = 0; i < x.length && i < y.length; i++) {
      final p = x[i].group(0)!, q = y[i].group(0)!;
      final np = int.tryParse(p), nq = int.tryParse(q);
      final c = np != null && nq != null ? np.compareTo(nq) : p.compareTo(q);
      if (c != 0) return c;
    }
    return x.length.compareTo(y.length);
  }

  Future<void> _pickCover() async {
    final f = await pickFiles(accept: 'image/jpeg,image/png');
    if (f.isNotEmpty) setState(() => _cover = f.first);
  }

  Future<void> _pickPages() async {
    final f = await pickFiles(accept: 'image/jpeg,image/png', multiple: true);
    if (f.isNotEmpty) setState(() => _pages = [...f]..sort((a, b) => _natural(a.name, b.name)));
  }

  Future<NewBookPage> _prepare(web.File f) async {
    // Light copy for the customer's editor; the original goes to printing.
    final light = await compressPhoto(f, maxSide: 1800, maxBytes: 900000, previewSide: 400);
    return (preview: await blobBytes(light.full), print: await blobBytes(f), printType: f.type);
  }

  Future<void> _create() async {
    final title = _title.text.trim(), slug = _slug.text.trim().toLowerCase();
    final price = int.tryParse(_price.text.trim().replaceAll(',', ''));
    String? err;
    if (title.isEmpty) {
      err = 'اكتب اسم الكتاب.';
    } else if (!RegExp(r'^[a-z0-9][a-z0-9-]{1,40}$').hasMatch(slug)) {
      err = 'الرابط المختصر: حروف إنكليزية صغيرة وأرقام وشرطة فقط.';
    } else if (price == null || price < 0) {
      err = 'اكتب السعر بالأرقام.';
    } else if (_cover == null) {
      err = 'اختر صورة الغلاف.';
    } else if (_pages.isEmpty) {
      err = 'اختر صور الصفحات.';
    } else if ([_cover!, ..._pages].any((f) => f.size > 40 * 1024 * 1024)) {
      err = 'إحدى الصور أكبر من 40 ميغابايت.';
    }
    if (err != null) return setState(() => _error = err);

    setState(() {
      _busy = true;
      _error = null;
      _progress = 'نجهّز الصور…';
    });
    try {
      final cover = await _prepare(_cover!);
      final pages = <NewBookPage>[];
      for (final (i, f) in _pages.indexed) {
        setState(() => _progress = 'نجهّز الصفحة ${i + 1} من ${_pages.length}…');
        pages.add(await _prepare(f));
      }
      final res = await ref
          .read(adminRepositoryProvider)
          .createBook(
            slug: slug,
            title: title,
            price: price!,
            tagline: _tagline.text.trim().isEmpty ? null : _tagline.text.trim(),
            coverCustom: _coverCustom,
            cover: cover,
            pages: pages,
            onProgress: (d, t) {
              if (mounted) setState(() => _progress = 'نرفع ${d < t ? d + 1 : t} من $t…');
            },
          );
      if (mounted) Navigator.pop(context, res);
    } on AdminFailure catch (e) {
      setState(() => _error = e.message);
    } catch (_) {
      setState(() => _error = 'تعذّر قراءة إحدى الصور. استعمل JPG أو PNG.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return AlertDialog(
      title: const Text('كتاب جديد'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _title,
                enabled: !_busy,
                decoration: const InputDecoration(labelText: 'اسم الكتاب'),
              ),
              const SizedBox(height: NSpace.sm),
              TextField(
                controller: _tagline,
                enabled: !_busy,
                decoration: const InputDecoration(labelText: 'وصف قصير (اختياري)'),
              ),
              const SizedBox(height: NSpace.sm),
              TextField(
                controller: _price,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'السعر الأساسي', suffixText: 'د.ع'),
              ),
              const SizedBox(height: NSpace.sm),
              Directionality(
                textDirection: TextDirection.ltr,
                child: TextField(
                  controller: _slug,
                  enabled: !_busy,
                  decoration: const InputDecoration(labelText: 'الرابط المختصر (إنكليزي)', prefixText: '/p/'),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _coverCustom,
                onChanged: _busy ? null : (v) => setState(() => _coverCustom = v),
                title: const Text('الزبون يكتب اسم الطفل على الغلاف'),
                subtitle: const Text('إذا أطفأتها، الغلاف يُطبع كما هو بدون تخصيص.'),
              ),
              const Divider(),
              Text(
                'الصور بنفس قياس كتاب نسيم: الصفحة 18.6×27.6 سم، والغلاف 20×28.7 سم، بدقة 300.',
                style: t.bodySmall?.copyWith(color: NColors.inkMuted),
              ),
              const SizedBox(height: NSpace.sm),
              OutlinedButton.icon(
                onPressed: _busy ? null : _pickCover,
                icon: Icon(_cover == null ? Icons.image_outlined : Icons.check_circle_rounded),
                label: Text(_cover == null ? 'صورة الغلاف' : 'الغلاف: ${_cover!.name}'),
              ),
              const SizedBox(height: NSpace.sm),
              OutlinedButton.icon(
                onPressed: _busy ? null : _pickPages,
                icon: Icon(_pages.isEmpty ? Icons.collections_outlined : Icons.check_circle_rounded),
                label: Text(_pages.isEmpty ? 'صور الصفحات (كلها مرة وحدة)' : '${_pages.length} صفحة'),
              ),
              if (_pages.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: NSpace.xs),
                  child: Text(
                    'الترتيب حسب اسم الملف: ${_pages.take(3).map((f) => f.name).join('، ')}${_pages.length > 3 ? '…' : ''}',
                    style: t.bodySmall,
                  ),
                ),
              if (_progress != null && _busy) ...[
                const SizedBox(height: NSpace.md),
                const LinearProgressIndicator(),
                const SizedBox(height: NSpace.xs),
                Text(_progress!, style: t.bodySmall),
              ],
              if (_error != null) ...[
                const SizedBox(height: NSpace.sm),
                Text(_error!, style: t.bodySmall?.copyWith(color: NColors.danger)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('إلغاء')),
        FilledButton(onPressed: _busy ? null : _create, child: const Text('إنشاء الكتاب')),
      ],
    );
  }
}
