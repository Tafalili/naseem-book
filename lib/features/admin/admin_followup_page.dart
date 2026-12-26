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
  String _mode = 'ab';
  bool _loaded = false;
  bool _busy = false;
  String? _message;
  bool _failed = false;

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  bool _valid(String t) => t.trim().isNotEmpty && igBytes(t) <= igMaxBytes;

  Future<void> _save({required bool enabled}) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await ref.read(igRepositoryProvider).saveFollowup(enabled: enabled, mode: _mode, a: _a.text, b: _b.text);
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

  Future<void> _turnOn(int waiting) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('تشغيل المتابعة التلقائية؟'),
        content: Text('سترسل اللوحة الرسائل وحدها، مرة واحدة لكل زبون، بين 10 صباحاً و10 مساءً. '
            'في القائمة الآن $waiting زبون.'),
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
    final valid = _valid(_a.text) && _valid(_b.text);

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
                    : (v) => v ? _turnOn(next.length) : _save(enabled: false),
                title: Text(s.enabled ? 'تعمل الآن' : 'متوقفة'),
                subtitle: s.pauseReason == null ? null : Text('توقفت وحدها: ${igReason(s.pauseReason)}'),
              ),
            ),
            const SizedBox(height: NSpace.md),
            Text('أي رسالة تُرسل؟', style: t.titleMedium),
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
                  title: Text('رسالة ${x.variant == 'a' ? 'أ' : 'ب'}'),
                  subtitle: Text('أُرسلت ${x.sent}  •  ردّوا ${x.replied}  •  أرسلوا رقمهم ${x.phones}'
                      '${x.failed > 0 ? '  •  فشلت ${x.failed}' : ''}'),
                ),
              ),
            const SizedBox(height: NSpace.xl),
            Text('القادمون (${next.length})', style: t.titleMedium),
            const SizedBox(height: NSpace.sm),
            if (next.isEmpty) Text('لا يوجد زبون تنطبق عليه الشروط الآن.', style: t.bodyMedium),
            for (final x in next)
              ListTile(
                dense: true,
                title: Text(x.name, overflow: TextOverflow.ellipsis),
                subtitle: Text('الموعد ${shortDate(x.dueAt)}'),
                onTap: () => context.go(AdminRoutes.message(x.id)),
              ),
          ]),
        ),
      ),
    ]);
  }
}
