import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import '../../core/theme/tokens.dart';
import 'admin_shell.dart';
import 'data/admin_repository.dart';
import 'data/ig_repository.dart';

enum _Show { all, waiting, open, optedOut }

/// Instagram inbox: conversations on one side, the open one on the other.
class AdminMessagesPage extends ConsumerStatefulWidget {
  const AdminMessagesPage({super.key, this.contactId});
  final String? contactId;

  @override
  ConsumerState<AdminMessagesPage> createState() => _AdminMessagesPageState();
}

class _AdminMessagesPageState extends ConsumerState<AdminMessagesPage> {
  _Show _show = _Show.all;
  String _query = '';
  String _searched = ''; // the query sent to the server, after a pause in typing
  int _limit = igInboxStep;
  List<IgContact>? _last; // kept on screen while more is loading
  Timer? _typing;

  @override
  void dispose() {
    _typing?.cancel();
    super.dispose();
  }

  void _onQuery(String v) {
    setState(() => _query = v);
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 500), () {
      if (mounted) setState(() => _searched = v.trim());
    });
  }

  /// The customer wrote last and can still be answered.
  static bool _waiting(IgContact c) => !c.lastIsMine && c.windowLeft != null;

  bool _matches(IgContact c) {
    final inTab = switch (_show) {
      _Show.all => true,
      _Show.waiting => _waiting(c),
      _Show.open => c.windowLeft != null && !c.optedOut,
      _Show.optedOut => c.optedOut,
    };
    if (!inTab) return false;
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return [c.title, c.username, c.lastBody, c.whatsapp, ...c.tags].any((v) => (v ?? '').toLowerCase().contains(q));
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final id = widget.contactId;
    final inbox = ref.watch(igInboxProvider(_limit));
    if (inbox.hasValue) _last = inbox.requireValue;
    final loaded = _last;

    if (loaded == null) {
      return inbox.hasError
          ? Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('تعذّر تحميل الرسائل.'),
                TextButton(
                    onPressed: () => ref.invalidate(igInboxProvider(_limit)), child: const Text('إعادة المحاولة')),
              ]),
            )
          : const Center(child: CircularProgressIndicator());
    }

    final found = _searched.isEmpty ? null : ref.watch(igSearchProvider(_searched));
    final known = {for (final c in loaded) c.id};
    final all = [...loaded, ...?found?.value?.where((c) => !known.contains(c.id))];
    var selected = all.where((c) => c.id == id).firstOrNull;
    // Opened from a link or an old search: load that conversation alone.
    final single = id != null && selected == null ? ref.watch(igContactProvider(id)) : null;
    selected ??= single?.value;

    final thread = selected == null
        ? Center(
            child: single?.isLoading ?? false
                ? const CircularProgressIndicator()
                : Text(id == null ? 'اختر محادثة لعرضها.' : 'المحادثة غير موجودة.'))
        : _Thread(key: ValueKey(selected.id), contact: selected, showBack: !wide);
    final list = _list(all, id, loaded: loaded.length, loading: inbox.isLoading, searching: found?.isLoading ?? false);
    if (!wide) return id == null ? list : thread;
    return Row(children: [
      SizedBox(width: 360, child: list),
      const VerticalDivider(width: 1, color: NColors.line),
      Expanded(child: thread),
    ]);
  }

  Widget _list(List<IgContact> all, String? selectedId,
      {required int loaded, required bool loading, required bool searching}) {
    final t = Theme.of(context).textTheme;
    final rows = all.where(_matches).toList();
    final open = all.where((c) => c.windowLeft != null && !c.optedOut).length;
    final out = all.where((c) => c.optedOut).length;
    final more = loaded >= _limit;

    Widget chip(_Show s, String label, int n, {bool plus = false}) => ChoiceChip(
          label: Text('$label ($n${plus ? '+' : ''})'),
          selected: _show == s,
          onSelected: (_) => setState(() => _show = s),
        );

    return ListView(
      padding: const EdgeInsets.all(NSpace.md),
      children: [
        Row(children: [
          Expanded(child: Text('رسائل إنستغرام', style: t.headlineSmall)),
          IconButton(
            tooltip: 'تحديث',
            onPressed: () => ref.invalidate(igInboxProvider(_limit)),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ]),
        const SizedBox(height: NSpace.sm),
        Row(children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () => context.go(AdminRoutes.broadcast),
              child: const Text('إرسال جماعي'),
            ),
          ),
          const SizedBox(width: NSpace.sm),
          Expanded(
            child: OutlinedButton(
              onPressed: () => context.go(AdminRoutes.followup),
              child: const Text('متابعة تلقائية'),
            ),
          ),
        ]),
        const SizedBox(height: NSpace.sm),
        TextField(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search_rounded),
            hintText: 'بحث بالاسم أو الوسم أو نص آخر رسالة',
          ),
          onChanged: _onQuery,
        ),
        const SizedBox(height: NSpace.md),
        Wrap(spacing: NSpace.sm, runSpacing: NSpace.sm, children: [
          chip(_Show.all, 'الكل', all.length, plus: more),
          chip(_Show.waiting, 'ينتظرون ردك', all.where(_waiting).length),
          chip(_Show.open, 'ضمن 24 ساعة', open),
          chip(_Show.optedOut, 'أوقفوا الرسائل', out),
        ]),
        const SizedBox(height: NSpace.md),
        if (searching) const LinearProgressIndicator(),
        if (rows.isEmpty && !searching)
          Padding(
            padding: const EdgeInsets.all(NSpace.xl),
            child: Text(
              all.isEmpty ? 'لا توجد رسائل بعد. ستظهر هنا الرسائل الجديدة بعد ربط إنستغرام.' : 'لا توجد محادثات هنا.',
              textAlign: TextAlign.center,
              style: t.bodyLarge,
            ),
          ),
        for (final c in rows) _ContactTile(contact: c, selected: c.id == selectedId),
        if (more && _query.trim().isEmpty && _show == _Show.all)
          Padding(
            padding: const EdgeInsets.all(NSpace.md),
            child: _limit < igInboxMax
                ? OutlinedButton(
                    onPressed: loading ? null : () => setState(() => _limit += igInboxStep),
                    child: Text(loading ? 'جارٍ التحميل' : 'عرض محادثات أقدم'),
                  )
                : Text('هذه أحدث $igInboxMax محادثة. الأقدم منها يظهر بالبحث.',
                    textAlign: TextAlign.center, style: t.bodySmall),
          ),
      ],
    );
  }
}

/// How long is left to reply.
class _WindowLabel extends StatelessWidget {
  const _WindowLabel(this.contact);
  final IgContact contact;

  @override
  Widget build(BuildContext context) {
    final left = contact.windowLeft;
    final (text, color) = contact.optedOut
        ? ('أوقف الرسائل', NColors.danger)
        : left == null
            ? ('انتهت المهلة', NColors.inkMuted)
            : left.inHours >= 1
                ? ('باقي ${left.inHours} س', left.inHours < 4 ? NColors.warning : NColors.success)
                : ('باقي ${left.inMinutes} د', NColors.danger);
    return Text(text, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color));
  }
}

class _ContactTile extends StatelessWidget {
  const _ContactTile({required this.contact, required this.selected});
  final IgContact contact;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = contact;
    final body = (c.lastBody ?? '').trim();
    final preview = body.isNotEmpty ? body : (c.lastHasAttachment ? '📎 مرفق' : '');
    return Padding(
      padding: const EdgeInsets.only(bottom: NSpace.sm),
      child: Material(
        color: selected ? NColors.sageSoft : NColors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(NRadius.md),
          side: BorderSide(color: NColors.line),
        ),
        child: InkWell(
          borderRadius: const BorderRadius.all(NRadius.md),
          onTap: () => context.go(AdminRoutes.message(c.id)),
          child: Padding(
            padding: const EdgeInsets.all(NSpace.md),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(c.title, overflow: TextOverflow.ellipsis, style: t.titleSmall)),
                const SizedBox(width: NSpace.sm),
                _WindowLabel(c),
              ]),
              const SizedBox(height: 2),
              Text('${c.lastIsMine ? 'أنت: ' : ''}$preview',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyMedium),
              if (c.lastAt != null) Text(shortDate(c.lastAt!), style: t.bodySmall),
              if (c.tags.isNotEmpty)
                Text(c.tags.map((x) => '#$x').join('  '),
                    overflow: TextOverflow.ellipsis, style: t.labelSmall?.copyWith(color: NColors.sageDark)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Thread extends ConsumerWidget {
  const _Thread({super.key, required this.contact, required this.showBack});
  final IgContact contact;
  final bool showBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final c = contact;
    final messages = ref.watch(igThreadProvider(c.id));
    final hasUser = (c.username ?? '').isNotEmpty;
    final product = ref.watch(igProductProvider(c.id));

    return Column(children: [
      Container(
        color: NColors.surface,
        padding: const EdgeInsets.symmetric(horizontal: NSpace.md, vertical: NSpace.sm),
        child: Row(children: [
          if (showBack)
            IconButton(
              tooltip: 'رجوع',
              onPressed: () => context.go(AdminRoutes.messages),
              icon: const Icon(Icons.arrow_back_rounded),
            ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c.title, overflow: TextOverflow.ellipsis, style: t.titleMedium),
              _WindowLabel(c),
              if (product.hasValue)
                Text('يسأل عن: ${igProductName(product.value)}${c.adId == null ? '' : '  •  من إعلان'}',
                    overflow: TextOverflow.ellipsis, style: t.bodySmall),
            ]),
          ),
          IconButton(
            tooltip: 'بيانات الزبون',
            onPressed: () => showDialog<void>(context: context, builder: (_) => _ContactDialog(contact: c)),
            icon: const Icon(Icons.edit_note_rounded),
          ),
          if (hasUser)
            IconButton(
              tooltip: 'فتح في إنستغرام',
              onPressed: () => web.window.open('https://ig.me/m/${Uri.encodeComponent(c.username!)}', '_blank'),
              icon: const Icon(Icons.open_in_new_rounded),
            ),
        ]),
      ),
      const Divider(height: 1, color: NColors.line),
      Expanded(
        child: messages.when(
          skipError: messages.hasValue,
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(
            child: TextButton(
              onPressed: () => ref.invalidate(igThreadProvider(c.id)),
              child: const Text('تعذّر تحميل المحادثة. إعادة المحاولة'),
            ),
          ),
          data: (rows) => rows.isEmpty
              ? const Center(child: Text('لا توجد رسائل محفوظة.'))
              : ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.all(NSpace.md),
                  itemCount: rows.length,
                  itemBuilder: (_, i) => _Bubble(message: rows[i]),
                ),
        ),
      ),
      const Divider(height: 1, color: NColors.line),
      _Composer(contact: c),
    ]);
  }
}

/// Reply box. Enter adds a line; only the button sends.
class _Composer extends ConsumerStatefulWidget {
  const _Composer({required this.contact});
  final IgContact contact;
  @override
  ConsumerState<_Composer> createState() => _ComposerState();
}

class _ComposerState extends ConsumerState<_Composer> {
  final _text = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final id = widget.contact.id;
    final body = _text.text.trim();
    if (_sending || body.isEmpty) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    String? error;
    try {
      await ref.read(igRepositoryProvider).send(id, body);
    } on AdminFailure catch (e) {
      error = e.message;
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _error = error;
      if (error == null) _text.clear();
    });
    ref.invalidate(igThreadProvider(id));
    ref.invalidate(igInboxProvider);
    ref.invalidate(igContactProvider(id));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final open = widget.contact.windowLeft != null;
    final used = igBytes(_text.text);
    final tooLong = used > igMaxBytes;
    final note = _error ??
        (!open
            ? 'انتهت مهلة 24 ساعة. يمكن الرد بعد أن يراسلك الزبون من جديد.'
            : tooLong
                ? 'الرد أطول من الحد المسموح في إنستغرام. اختصره أو أرسله على دفعتين.'
                : widget.contact.optedOut
                    ? 'هذا الزبون أوقف الرسائل الجماعية. الرد هنا فردي.'
                    : null);

    return Container(
      color: NColors.surface,
      padding: const EdgeInsets.all(NSpace.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(bottom: NSpace.sm),
            child: Text(note,
                style: t.bodySmall?.copyWith(color: _error != null || tooLong ? NColors.danger : NColors.inkMuted)),
          ),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: TextField(
              controller: _text,
              enabled: open && !_sending,
              minLines: 1,
              maxLines: 5,
              keyboardType: TextInputType.multiline,
              decoration: const InputDecoration(hintText: 'اكتب ردك'),
              onChanged: (_) => setState(() => _error = null),
            ),
          ),
          const SizedBox(width: NSpace.sm),
          IconButton.filled(
            tooltip: 'إرسال',
            onPressed: open && !_sending && !tooLong && used > 0 ? _send : null,
            icon: _sending
                ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.send_rounded),
          ),
        ]),
      ]),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message});
  final IgMessage message;

  static String _kind(String type) => switch (type) {
        'image' => 'صورة',
        'video' || 'ig_reel' || 'reel' => 'فيديو',
        'audio' => 'رسالة صوتية',
        'share' || 'ig_post' => 'منشور',
        'story_mention' => 'إشارة في قصة',
        'story' => 'قصة',
        'template' => 'رسالة بأزرار',
        _ => 'مرفق',
      };

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final m = message;
    final body = (m.body ?? '').trim();
    return Align(
      alignment: m.mine ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 480),
        margin: const EdgeInsets.only(bottom: NSpace.sm),
        padding: const EdgeInsets.symmetric(horizontal: NSpace.md, vertical: NSpace.sm),
        decoration: BoxDecoration(
          color: m.mine ? NColors.sageSoft : NColors.surface,
          borderRadius: const BorderRadius.all(NRadius.md),
          border: Border.all(color: NColors.line),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          if (body.isNotEmpty) SelectableText(body, style: t.bodyMedium),
          for (final a in m.attachments)
            if ((a.url ?? '').startsWith('https://'))
              TextButton.icon(
                onPressed: () => web.window.open(a.url!, '_blank', 'noopener'),
                icon: const Icon(Icons.attach_file_rounded, size: 18),
                label: Text('فتح ${_kind(a.type)}'),
              )
            else
              Text('📎 ${_kind(a.type)}', style: t.bodyMedium),
          if (body.isEmpty && m.attachments.isEmpty)
            Text('رسالة غير مدعومة. افتحها من إنستغرام.', style: t.bodySmall),
          Text(shortDate(m.at), style: t.bodySmall),
        ]),
      ),
    );
  }
}

class _ContactDialog extends ConsumerStatefulWidget {
  const _ContactDialog({required this.contact});
  final IgContact contact;
  @override
  ConsumerState<_ContactDialog> createState() => _ContactDialogState();
}

class _ContactDialogState extends ConsumerState<_ContactDialog> {
  late final _tags = TextEditingController(text: widget.contact.tags.join('، '));
  late final _notes = TextEditingController(text: widget.contact.notes ?? '');
  late final _wa = TextEditingController(text: widget.contact.whatsapp ?? '');
  late bool _waOk = widget.contact.whatsappOptIn;
  late bool _out = widget.contact.optedOut;
  late String? _product = widget.contact.product;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _tags.dispose();
    _notes.dispose();
    _wa.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final wa = _wa.text.trim();
    if (_waOk && wa.isEmpty) {
      setState(() => _error = 'اكتب رقم الواتساب أولاً.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(igRepositoryProvider).saveContact(
            widget.contact.id,
            tags: _tags.text.split(RegExp('[,،]')).map((s) => s.trim()).where((s) => s.isNotEmpty).toSet().toList(),
            notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
            whatsapp: wa.isEmpty ? null : wa,
            whatsappOptIn: _waOk,
            optedOut: _out,
            product: _product,
          );
      ref.invalidate(igInboxProvider);
      ref.invalidate(igContactProvider(widget.contact.id));
      ref.invalidate(igProductProvider(widget.contact.id));
      if (mounted) Navigator.of(context).pop();
    } on AdminFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'تعذّر الحفظ. تحقق من الاتصال.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.contact.title),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Wrap(spacing: NSpace.sm, runSpacing: NSpace.sm, children: [
                for (final (v, label) in [(null, 'تحديد تلقائي'), for (final e in igProducts.entries) (e.key, e.value)])
                  ChoiceChip(
                    label: Text(label),
                    selected: _product == v,
                    onSelected: (_) => setState(() => _product = v),
                  ),
              ]),
            ),
            const SizedBox(height: NSpace.md),
            TextField(
              controller: _tags,
              decoration: const InputDecoration(labelText: 'الوسوم', helperText: 'افصل بينها بفاصلة'),
            ),
            const SizedBox(height: NSpace.md),
            TextField(controller: _notes, maxLines: 3, decoration: const InputDecoration(labelText: 'ملاحظات')),
            const SizedBox(height: NSpace.md),
            TextField(
              controller: _wa,
              keyboardType: TextInputType.phone,
              textDirection: TextDirection.ltr,
              decoration: const InputDecoration(labelText: 'رقم الواتساب'),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _waOk,
              onChanged: (v) => setState(() => _waOk = v ?? false),
              title: const Text('وافق على استلام العروض عبر الواتساب'),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _out,
              onChanged: (v) => setState(() => _out = v ?? false),
              title: const Text('لا يريد رسائل جماعية'),
            ),
            if (_error != null) Text(_error!, style: const TextStyle(color: NColors.danger)),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('إلغاء')),
        FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'جارٍ الحفظ…' : 'حفظ')),
      ],
    );
  }
}
