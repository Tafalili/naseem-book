import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/tokens.dart';
import 'admin_shell.dart';
import 'data/admin_repository.dart';
import 'data/ig_repository.dart';

const _stopLine = 'لإيقاف الرسائل أرسل: إيقاف';

String _newId() {
  final r = Random.secure();
  final b = List.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// One message to the customers who wrote in the last 24 hours.
class AdminBroadcastPage extends ConsumerStatefulWidget {
  const AdminBroadcastPage({super.key});
  @override
  ConsumerState<AdminBroadcastPage> createState() => _AdminBroadcastPageState();
}

class _AdminBroadcastPageState extends ConsumerState<AdminBroadcastPage> {
  final _text = TextEditingController();
  final _selected = <String>{}; // nobody is chosen until the admin does it
  bool _blocked = false; // which list is shown
  String _query = '';
  String _searched = '';
  Timer? _typing;
  bool _withStop = true;
  bool _busy = false;
  String? _error;
  // Kept until the server answers, so pressing send again cannot send twice.
  ({String id, String body, List<String> to})? _attempt;

  @override
  void dispose() {
    _typing?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _onQuery(String v) {
    setState(() => _query = v.trim().toLowerCase());
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 500), () {
      if (mounted) setState(() => _searched = v.trim());
    });
  }

  String get _body {
    final v = _text.text.trim();
    return v.isEmpty || !_withStop ? v : '$v\n\n$_stopLine';
  }

  Future<void> _confirm(List<IgEligible> to) async {
    final body = _body;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('إرسال إلى ${to.length} زبون؟'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(NSpace.md),
                decoration: const BoxDecoration(color: NColors.sageSoft, borderRadius: BorderRadius.all(NRadius.md)),
                child: Text(body),
              ),
              const SizedBox(height: NSpace.md),
              Text(to.map((e) => e.title).join('، '), style: Theme.of(c).textTheme.bodySmall),
              const SizedBox(height: NSpace.md),
              const Text('تصل الرسالة من حساب إنستغرام مباشرة، ولا يمكن سحبها من هنا بعد إرسالها.'),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(c).pop(false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.of(c).pop(true), child: Text('إرسال إلى ${to.length}')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _attempt = (id: _newId(), body: body, to: [for (final e in to) e.id]);
    await _start();
  }

  Future<void> _start() async {
    final a = _attempt;
    if (a == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(igRepositoryProvider).startBroadcast(a.id, a.body, a.to);
      _attempt = null;
      _text.clear();
      _selected.clear();
    } on AdminFailure catch (e) {
      _error = e.message;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    ref.invalidate(igBroadcastsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final eligible = ref.watch(igEligibleProvider);
    final history = ref.watch(igBroadcastsProvider);
    final people = eligible.value ?? const <IgEligible>[];
    final to = people.where((e) => _selected.contains(e.id)).toList();
    final shown = _query.isEmpty
        ? people
        : people.where((e) => '${e.title} ${e.tags.join(' ')}'.toLowerCase().contains(_query)).toList();
    final total = ref.watch(igContactCountProvider).value;
    final running = (history.value ?? const <IgBroadcast>[]).any((b) => b.active);
    final used = igBytes(_body);
    final tooLong = used > igMaxBytes;
    final locked = _busy || _attempt != null;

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
              Expanded(child: Text('إرسال جماعي', style: t.headlineSmall)),
            ]),
            Text('أنت تختار المستلمين. إنستغرام يسمح بمراسلة من كتب لك خلال آخر 24 ساعة فقط.', style: t.bodyMedium),
            const SizedBox(height: NSpace.md),
            TextField(
              controller: _text,
              enabled: !locked,
              minLines: 4,
              maxLines: 10,
              decoration: const InputDecoration(labelText: 'نص الرسالة'),
              onChanged: (_) => setState(() => _error = null),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _withStop,
              onChanged: locked ? null : (v) => setState(() => _withStop = v ?? true),
              title: const Text('إضافة سطر الإيقاف في آخر الرسالة'),
              subtitle: const Text(_stopLine),
            ),
            if (tooLong)
              Text('النص أطول من الحد المسموح في إنستغرام. اختصره.', style: t.bodySmall?.copyWith(color: NColors.danger)),
            const SizedBox(height: NSpace.md),
            Text('المستلمون: ${to.length}', style: t.titleMedium),
            const SizedBox(height: NSpace.sm),
            TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded),
                hintText: 'ابحث عن زبون بالاسم أو الوسم',
              ),
              onChanged: _onQuery,
            ),
            const SizedBox(height: NSpace.sm),
            Wrap(spacing: NSpace.sm, runSpacing: NSpace.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
              ChoiceChip(
                label: Text('يمكن الإرسال لهم (${people.length})'),
                selected: !_blocked,
                onSelected: (_) => setState(() => _blocked = false),
              ),
              ChoiceChip(
                label: Text('خارج المهلة${total == null ? '' : ' (${max(0, total - people.length)})'}'),
                selected: _blocked,
                onSelected: (_) => setState(() => _blocked = true),
              ),
              if (!_blocked) ...[
                TextButton(
                  onPressed: locked ? null : () => setState(() => _selected.addAll(shown.map((e) => e.id))),
                  child: const Text('تحديد الكل'),
                ),
                TextButton(
                  onPressed: locked ? null : () => setState(_selected.clear),
                  child: const Text('إلغاء الكل'),
                ),
              ],
            ]),
            const SizedBox(height: NSpace.sm),
            if (_blocked)
              _BlockedList(query: _searched, open: {for (final e in people) e.id})
            else if (eligible.hasError && !eligible.hasValue)
              TextButton(
                onPressed: () => ref.invalidate(igEligibleProvider),
                child: const Text('تعذّر تحميل المستلمين. إعادة المحاولة'),
              )
            else if (eligible.isLoading && !eligible.hasValue)
              const LinearProgressIndicator()
            else if (shown.isEmpty)
              Text(people.isEmpty ? 'لا يوجد أحد ضمن المهلة الآن.' : 'لا نتائج هنا. جرّب قائمة خارج المهلة.',
                  style: t.bodyMedium)
            else
              SizedBox(
                height: 320,
                child: Material(
                  color: NColors.surface,
                  child: ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (_, i) {
                      final e = shown[i];
                      return CheckboxListTile(
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _selected.contains(e.id),
                        onChanged: locked
                            ? null
                            : (v) => setState(() => v == true ? _selected.add(e.id) : _selected.remove(e.id)),
                        title: Text(e.title, overflow: TextOverflow.ellipsis),
                        subtitle: Text([
                          'تنتهي المهلة ${shortDate(e.closesAt)}',
                          if (e.broadcastAt != null) 'وصلته رسالة جماعية ${shortDate(e.broadcastAt!)}',
                          ...e.tags.map((x) => '#$x'),
                        ].join('  •  ')),
                      );
                    },
                  ),
                ),
              ),
            const SizedBox(height: NSpace.md),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: NSpace.sm),
                child: Text(_error!, style: t.bodyMedium?.copyWith(color: NColors.danger)),
              ),
            if (running && !locked)
              Padding(
                padding: const EdgeInsets.only(bottom: NSpace.sm),
                child: Text('يوجد إرسال لم ينتهِ بعد.', style: t.bodySmall),
              ),
            if (_attempt != null && !_busy)
              Wrap(spacing: NSpace.sm, children: [
                FilledButton(onPressed: _start, child: const Text('إعادة المحاولة')),
                TextButton(onPressed: () => setState(() => _attempt = null), child: const Text('تعديل الرسالة')),
              ])
            else
              FilledButton.icon(
                onPressed: !_busy && !running && history.hasValue && !tooLong && used > 0 && to.isNotEmpty
                    ? () => _confirm(to)
                    : null,
                icon: const Icon(Icons.send_rounded),
                label: Text(_busy ? 'جارٍ البدء' : 'معاينة وإرسال'),
              ),
            const SizedBox(height: NSpace.xl),
            Text('السجل', style: t.titleMedium),
            const SizedBox(height: NSpace.sm),
            if (history.hasError && !history.hasValue)
              const Text('تعذّر تحميل السجل.')
            else if (history.hasValue && history.requireValue.isEmpty)
              Text('لم ترسل أي رسالة جماعية بعد.', style: t.bodyMedium),
            for (final b in history.value ?? const <IgBroadcast>[]) _HistoryCard(key: ValueKey(b.id), broadcast: b),
          ]),
        ),
      ),
    ]);
  }
}

/// Everyone else: visible and searchable, but Instagram does not allow writing to them now.
class _BlockedList extends ConsumerWidget {
  const _BlockedList({required this.query, required this.open});
  final String query;
  final Set<String> open;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final found = ref.watch(query.isEmpty ? igInboxProvider(igInboxStep) : igSearchProvider(query));
    final rows = (found.value ?? const <IgContact>[]).where((c) => !open.contains(c.id)).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(
        'إنستغرام يمنع مراسلتهم حتى يكتبوا لك من جديد، وعندها ينتقلون إلى القائمة الأولى. '
        '${query.isEmpty ? 'تظهر هنا الأحدث، والبحث يشمل الجميع.' : ''}',
        style: t.bodySmall,
      ),
      const SizedBox(height: NSpace.sm),
      if (found.isLoading && !found.hasValue) const LinearProgressIndicator(),
      if (found.hasError && !found.hasValue) const Text('تعذّر تحميل القائمة.'),
      if (found.hasValue && rows.isEmpty) const Text('لا نتائج.'),
      if (rows.isNotEmpty)
        SizedBox(
          height: 320,
          child: Material(
            color: NColors.surface,
            child: ListView.builder(
              itemCount: rows.length,
              itemBuilder: (_, i) {
                final c = rows[i];
                return ListTile(
                  dense: true,
                  leading: const Icon(Icons.lock_outline_rounded, color: NColors.inkMuted),
                  title: Text(c.title, overflow: TextOverflow.ellipsis),
                  subtitle: Text(c.optedOut
                      ? 'أوقف الرسائل'
                      : c.windowLeft != null
                          ? 'رفض إنستغرام الإرسال له'
                          : c.lastInboundAt == null
                              ? 'لم يكتب لك'
                              : 'آخر رسالة منه ${shortDate(c.lastInboundAt!)}'),
                  onTap: () => context.go(AdminRoutes.message(c.id)),
                );
              },
            ),
          ),
        ),
    ]);
  }
}

String igReason(String? e) => switch (e) {
      null => '',
      'unknown' => 'لم يصل تأكيد. تحقّق من المحادثة',
      'not_eligible' => 'انتهت المهلة أو أوقف الرسائل',
      'window_closed' => 'انتهت المهلة',
      'stopped' => 'أوقفت الإرسال',
      'unavailable' => 'الحساب لا يستقبل الرسائل',
      'token' => 'رمز الربط مع إنستغرام غير صالح',
      'rate_limited' => 'تجاوزت حد الإرسال مؤقتاً',
      _ when e.startsWith('permission') => 'صلاحية التطبيق غير كافية (${e.replaceAll(RegExp('[^0-9]'), '')})',
      _ => 'رفض إنستغرام الرسالة (${e.replaceAll(RegExp('[^0-9]'), '')})',
    };

class _HistoryCard extends ConsumerStatefulWidget {
  const _HistoryCard({super.key, required this.broadcast});
  final IgBroadcast broadcast;
  @override
  ConsumerState<_HistoryCard> createState() => _HistoryCardState();
}

class _HistoryCardState extends ConsumerState<_HistoryCard> {
  bool _busy = false;
  String? _error;

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on AdminFailure catch (e) {
      _error = e.message;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    ref.invalidate(igBroadcastsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final b = widget.broadcast;
    final repo = ref.read(igRepositoryProvider);
    final label = switch (b.status) {
      'done' => 'اكتمل',
      'cancelled' => 'أُوقف',
      'paused' => 'متوقف: ${igReason(b.pauseReason)}',
      _ => 'جارٍ الإرسال',
    };
    final problems = b.recipients.where((r) => r.status == 'failed' || r.status == 'skipped').toList();

    return Card(
      color: NColors.surface,
      margin: const EdgeInsets.only(bottom: NSpace.sm),
      child: Padding(
        padding: const EdgeInsets.all(NSpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${shortDate(b.at)}  •  $label', style: t.titleSmall),
          const SizedBox(height: NSpace.xs),
          Text(b.body, maxLines: 3, overflow: TextOverflow.ellipsis, style: t.bodyMedium),
          const SizedBox(height: NSpace.sm),
          if (b.active && b.recipients.isNotEmpty)
            LinearProgressIndicator(
                value: 1 - (b.count('pending') + b.count('sending')) / b.recipients.length),
          Text(
            'أُرسلت ${b.count('sent')} من ${b.recipients.length}'
            '  •  فشلت ${b.count('failed')}  •  لم تُرسل ${b.count('skipped')}'
            '${b.active ? '  •  بالانتظار ${b.count('pending') + b.count('sending')}' : ''}',
            style: t.bodySmall,
          ),
          if (problems.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('من لم تصله الرسالة (${problems.length})', style: t.bodyMedium),
              children: [
                for (final r in problems)
                  ListTile(
                    dense: true,
                    title: Text(r.name),
                    subtitle: Text(igReason(r.error)),
                    onTap: () => context.go(AdminRoutes.message(r.id)),
                  ),
              ],
            ),
          if (_error != null) Text(_error!, style: t.bodySmall?.copyWith(color: NColors.danger)),
          if (b.active)
            Wrap(spacing: NSpace.sm, children: [
              if (b.status == 'paused')
                FilledButton(
                  onPressed: _busy ? null : () => _run(() => repo.resumeBroadcast(b.id)),
                  child: const Text('متابعة الإرسال'),
                ),
              OutlinedButton(
                onPressed: _busy ? null : () => _run(() => repo.stopBroadcast(b.id)),
                child: const Text('إيقاف الإرسال'),
              ),
            ]),
        ]),
      ),
    );
  }
}
