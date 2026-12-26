import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/tokens.dart';
import 'admin_broadcast_page.dart' show igReason;
import 'admin_shell.dart';
import 'data/admin_repository.dart';
import 'data/ig_repository.dart';

/// Automatic follow-up for customers who asked about the price and went quiet.
class AdminFollowupPage extends ConsumerStatefulWidget {
  const AdminFollowupPage({super.key});
  @override
  ConsumerState<AdminFollowupPage> createState() => _AdminFollowupPageState();
}

class _AdminFollowupPageState extends ConsumerState<AdminFollowupPage> {
  final _a = TextEditingController();
  final _b = TextEditingController();
  final _friends = TextEditingController();
  final _ask = TextEditingController();
  bool _friendsOn = false;
  bool _askOn = false;
  String _mode = 'ab';
  bool _loaded = false;
  bool _busy = false;
  String? _message;
  bool _failed = false;

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    _friends.dispose();
    _ask.dispose();
    super.dispose();
  }

  bool _valid(String t) => t.trim().isNotEmpty && igBytes(t) <= igMaxBytes;

  Future<void> _save({required bool enabled}) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await ref.read(igRepositoryProvider).saveFollowup(
            enabled: enabled,
            mode: _mode,
            a: _a.text,
            b: _b.text,
            friendsOn: _friendsOn,
            friends: _friends.text,
            askOn: _askOn,
            ask: _ask.text,
          );
      _failed = false;
      _message = 'انحفظ.';
    } on AdminFailure catch (e) {
      _failed = true;
      _message = e.message;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    ref.invalidate(igFollowupProvider);
  }

  Future<void> _setAd(String id, String product) async {
    String? error;
    try {
      await ref.read(igRepositoryProvider).setAdProduct(id, product);
    } on AdminFailure catch (e) {
      error = e.message;
    }
    if (!mounted) return;
    if (error != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
    ref.invalidate(igAdSourcesProvider);
    ref.invalidate(igFollowupNextProvider);
  }

  /// Whether this customer's text is switched on.
  bool _on(String? product) => switch (product) { 'kids' => true, 'friends' => _friendsOn, _ => _askOn };

  static String _variant(String v) =>
      switch (v) { 'a' => 'كتاب نسيم: رسالة أ', 'b' => 'كتاب نسيم: رسالة ب', 'f' => 'كتاب الصديقات', _ => 'سؤال: أي كتاب؟' };

  Future<void> _turnOn(int waiting) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('تشغيل المتابعة التلقائية؟'),
        content: Text('سترسل اللوحة الرسائل وحدها، مرة واحدة لكل زبون، بين 10 صباحاً و10 مساءً. '
            'ستصل إلى $waiting زبون من القائمة الحالية.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(c).pop(false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.of(c).pop(true), child: const Text('تشغيل')),
        ],
      ),
    );
    if (ok == true && mounted) await _save(enabled: true);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final settings = ref.watch(igFollowupProvider);
    final s = settings.value;
    if (s != null && !_loaded) {
      _loaded = true;
      _a.text = s.a;
      _b.text = s.b;
      _mode = s.mode;
      _friends.text = s.friends;
      _ask.text = s.ask;
      _friendsOn = s.friendsOn;
      _askOn = s.askOn;
    }
    if (s == null) {
      return Center(
        child: settings.hasError
            ? TextButton(
                onPressed: () => ref.invalidate(igFollowupProvider),
                child: const Text('تعذّر التحميل. إعادة المحاولة'),
              )
            : const CircularProgressIndicator(),
      );
    }
    final next = ref.watch(igFollowupNextProvider).value ?? const <IgFollowupNext>[];
    final stats = ref.watch(igFollowupStatsProvider).value ?? const <IgFollowupStat>[];
    final ads = ref.watch(igAdSourcesProvider).value ?? const <IgAdSource>[];
    final reached = next.where((x) => _on(x.product)).length;
    final valid = [_a, _b, _friends, _ask].every((c) => _valid(c.text));

    Widget text(TextEditingController c, String label) => Padding(
          padding: const EdgeInsets.only(bottom: NSpace.md),
          child: TextField(
            controller: c,
            enabled: !_busy,
            minLines: 4,
            maxLines: 10,
            decoration: InputDecoration(
              labelText: label,
              errorText: _valid(c.text) ? null : 'النص فارغ أو أطول من الحد المسموح.',
            ),
            onChanged: (_) => setState(() => _message = null),
          ),
        );

    return ListView(padding: const EdgeInsets.all(NSpace.md), children: [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              IconButton(
                tooltip: 'رجوع إلى الرسائل',
                onPressed: () => context.go(AdminRoutes.messages),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              Expanded(child: Text('المتابعة التلقائية', style: t.headlineSmall)),
            ]),
            Text(
              'رسالة واحدة لكل زبون سأل عن السعر وسكت بعد ردكم، قبل انتهاء مهلة 24 ساعة. '
              'لا تصل لمن أرسل رقمه أو حجز أو أوقف الرسائل أو ينتظر ردكم.',
              style: t.bodyMedium,
            ),
            const SizedBox(height: NSpace.md),
            Card(
              color: s.enabled ? NColors.sageSoft : NColors.surface,
              child: SwitchListTile(
                value: s.enabled,
                onChanged: _busy || (!s.enabled && !valid)
                    ? null
                    : (v) => v ? _turnOn(reached) : _save(enabled: false),
                title: Text(s.enabled ? 'تعمل الآن' : 'متوقفة'),
                subtitle: s.pauseReason == null ? null : Text('توقفت وحدها: ${igReason(s.pauseReason)}'),
              ),
            ),
            const SizedBox(height: NSpace.md),
            Text('من سأل عن كتاب نسيم', style: t.titleMedium),
            const SizedBox(height: NSpace.sm),
            Wrap(spacing: NSpace.sm, runSpacing: NSpace.sm, children: [
              for (final (v, label) in const [('ab', 'بالتناوب للمقارنة'), ('a', 'رسالة أ فقط'), ('b', 'رسالة ب فقط')])
                ChoiceChip(
                  label: Text(label),
                  selected: _mode == v,
                  onSelected: _busy ? null : (_) => setState(() => _mode = v),
                ),
            ]),
            const SizedBox(height: NSpace.md),
            text(_a, 'رسالة أ'),
            text(_b, 'رسالة ب'),
            Text('من سأل عن كتاب الصديقات', style: t.titleMedium),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _friendsOn,
              onChanged: _busy ? null : (v) => setState(() => _friendsOn = v),
              title: const Text('أرسل لهم رسالة كتاب الصديقات'),
            ),
            text(_friends, 'رسالة كتاب الصديقات'),
            Text('من لا نعرف أي كتاب يقصد', style: t.titleMedium),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _askOn,
              onChanged: _busy ? null : (v) => setState(() => _askOn = v),
              title: const Text('اسألهم أي كتاب يقصدون'),
            ),
            text(_ask, 'رسالة السؤال'),
            Text('المفاتيح والنصوص تُطبَّق بعد الحفظ.', style: t.bodySmall),
            const SizedBox(height: NSpace.sm),
            Row(children: [
              FilledButton(
                onPressed: _busy || !valid ? null : () => _save(enabled: s.enabled),
                child: Text(_busy ? 'جارٍ الحفظ' : 'حفظ التعديلات'),
              ),
              const SizedBox(width: NSpace.md),
              if (_message != null)
                Expanded(
                  child: Text(_message!, style: t.bodyMedium?.copyWith(color: _failed ? NColors.danger : NColors.sageDark)),
                ),
            ]),
            const SizedBox(height: NSpace.xl),
            Text('النتائج', style: t.titleMedium),
            const SizedBox(height: NSpace.sm),
            if (stats.isEmpty) Text('لم تُرسل أي متابعة بعد.', style: t.bodyMedium),
            for (final x in stats)
              Card(
                color: NColors.surface,
                child: ListTile(
                  title: Text(_variant(x.variant)),
                  subtitle: Text('أُرسلت ${x.sent}  •  ردّوا ${x.replied}  •  أرسلوا رقمهم ${x.phones}'
                      '${x.failed > 0 ? '  •  فشلت ${x.failed}' : ''}'),
                ),
              ),
            const SizedBox(height: NSpace.xl),
            Text('الإعلانات', style: t.titleMedium),
            Text('حدّد كتاب كل إعلان جديد حتى تصل زبائنه الرسالة الصحيحة.', style: t.bodySmall),
            const SizedBox(height: NSpace.sm),
            if (ads.isEmpty) Text('لم يصل زبون من إعلان بعد.', style: t.bodyMedium),
            for (final ad in ads)
              Padding(
                padding: const EdgeInsets.only(bottom: NSpace.sm),
                child: Wrap(
                    spacing: NSpace.sm,
                    runSpacing: NSpace.sm,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('${ad.id}  (${ad.contacts})', style: t.bodyMedium),
                      for (final e in igProducts.entries)
                        ChoiceChip(
                          label: Text(e.value),
                          selected: ad.product == e.key,
                          onSelected: (_) => _setAd(ad.id, e.key),
                        ),
                    ]),
              ),
            const SizedBox(height: NSpace.xl),
            Text('القادمون (${next.length})', style: t.titleMedium),
            const SizedBox(height: NSpace.sm),
            if (next.isEmpty) Text('لا يوجد زبون تنطبق عليه الشروط الآن.', style: t.bodyMedium),
            for (final x in next)
              ListTile(
                dense: true,
                title: Text(x.name, overflow: TextOverflow.ellipsis),
                subtitle: Text('${igProductName(x.product)}  •  '
                    '${_on(x.product) ? 'الموعد ${shortDate(x.dueAt)}' : 'لن تُرسل له رسالة'}'),
                onTap: () => context.go(AdminRoutes.message(x.id)),
              ),
          ]),
        ),
      ),
    ]);
  }
}
