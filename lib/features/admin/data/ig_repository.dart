import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin_repository.dart';

/// Instagram only lets a business write to someone within 24 hours of their
/// last message. Same margin as the `ig_eligible_contacts` view.
const igWindow = Duration(hours: 23, minutes: 30);

/// Longest text Instagram accepts, in UTF-8 bytes (about 500 Arabic letters).
const igMaxBytes = 1000;
int igBytes(String text) => utf8.encode(text.trim()).length;

/// The two books advertised on Instagram.
const igProducts = {'kids': 'كتاب نسيم', 'friends': 'كتاب الصديقات'};
String igProductName(String? p) => igProducts[p] ?? 'غير معروف';

class IgContact {
  const IgContact({
    required this.id,
    required this.username,
    required this.displayName,
    required this.tags,
    required this.notes,
    required this.optedOut,
    required this.whatsapp,
    required this.whatsappOptIn,
    required this.adId,
    required this.product,
    required this.lastInboundAt,
    required this.lastBody,
    required this.lastIsMine,
    required this.lastAt,
    required this.lastHasAttachment,
  });

  final String id;
  final String? username, displayName, notes, whatsapp, adId, lastBody;

  /// Book chosen by hand, null when left to the automatic guess.
  final String? product;
  final List<String> tags;
  final bool optedOut, whatsappOptIn, lastIsMine, lastHasAttachment;
  final DateTime? lastInboundAt, lastAt;

  String get title {
    if ((displayName ?? '').isNotEmpty) return displayName!;
    if ((username ?? '').isNotEmpty) return '@$username';
    return 'مستخدم ${id.length > 6 ? id.substring(id.length - 6) : id}';
  }

  /// Time left to reply, or null when the window is closed.
  Duration? get windowLeft {
    final at = lastInboundAt;
    if (at == null) return null;
    final left = igWindow - DateTime.now().difference(at);
    return left > Duration.zero ? left : null;
  }

  static DateTime? _dt(Object? v) => v == null ? null : DateTime.parse(v as String).toLocal();

  factory IgContact.fromJson(Map<String, dynamic> j) => IgContact(
        id: j['igsid'] as String,
        username: j['username'] as String?,
        displayName: j['display_name'] as String?,
        tags: ((j['tags'] as List?) ?? const []).whereType<String>().toList(),
        notes: j['notes'] as String?,
        optedOut: j['opted_out'] == true,
        whatsapp: j['whatsapp'] as String?,
        whatsappOptIn: j['whatsapp_opt_in'] == true,
        adId: j['source_ad_id'] as String?,
        product: j['product'] as String?,
        lastInboundAt: _dt(j['last_inbound_at']),
        lastBody: j['last_body'] as String?,
        lastIsMine: j['last_direction'] == 'out',
        lastAt: _dt(j['last_at']),
        lastHasAttachment: j['last_has_attachment'] == true,
      );
}

class IgMessage {
  const IgMessage({required this.mine, required this.body, required this.attachments, required this.at});
  final bool mine;
  final String? body;
  final List<({String type, String? url})> attachments;
  final DateTime at;

  factory IgMessage.fromJson(Map<String, dynamic> j) => IgMessage(
        mine: j['direction'] == 'out',
        body: j['body'] as String?,
        attachments: [
          for (final a in ((j['attachments'] as List?) ?? const []).whereType<Map>())
            (type: '${a['type'] ?? 'file'}', url: a['url'] as String?),
        ],
        at: DateTime.parse(j['sent_at'] as String).toLocal(),
      );
}

/// Someone a broadcast may reach right now.
class IgEligible {
  const IgEligible(
      {required this.id, required this.title, required this.tags, required this.closesAt, required this.broadcastAt});
  final String id, title;
  final List<String> tags;
  final DateTime closesAt;
  final DateTime? broadcastAt;

  factory IgEligible.fromJson(Map<String, dynamic> j) => IgEligible(
        id: j['igsid'] as String,
        title: _igName(j),
        tags: ((j['tags'] as List?) ?? const []).whereType<String>().toList(),
        closesAt: DateTime.parse(j['window_closes_at'] as String).toLocal(),
        broadcastAt: IgContact._dt(j['last_broadcast_at']),
      );
}

String _igName(Map? j) {
  final name = '${j?['display_name'] ?? ''}', user = '${j?['username'] ?? ''}';
  if (name.isNotEmpty) return name;
  return user.isNotEmpty ? '@$user' : 'مستخدم إنستغرام';
}

class IgBroadcast {
  const IgBroadcast({
    required this.id,
    required this.body,
    required this.status,
    required this.pauseReason,
    required this.at,
    required this.recipients,
  });
  final String id, body, status;
  final String? pauseReason;
  final DateTime at;
  final List<({String id, String name, String status, String? error})> recipients;

  int count(String s) => recipients.where((r) => r.status == s).length;
  bool get active => status == 'sending' || status == 'queued' || status == 'paused';

  factory IgBroadcast.fromJson(Map<String, dynamic> j) => IgBroadcast(
        id: j['id'] as String,
        body: j['body'] as String,
        status: j['status'] as String,
        pauseReason: j['pause_reason'] as String?,
        at: DateTime.parse((j['queued_at'] ?? j['created_at']) as String).toLocal(),
        recipients: [
          for (final r in ((j['ig_broadcast_recipients'] as List?) ?? const []).whereType<Map>())
            (
              id: '${r['igsid']}',
              name: _igName(r['ig_contacts'] as Map?),
              status: '${r['status']}',
              error: r['error'] as String?,
            ),
        ],
      );
}

class IgFollowup {
  const IgFollowup({
    required this.enabled,
    required this.mode,
    required this.a,
    required this.b,
    required this.friendsOn,
    required this.friends,
    required this.askOn,
    required this.ask,
    required this.pauseReason,
  });
  final bool enabled, friendsOn, askOn;
  final String mode, a, b, friends, ask;
  final String? pauseReason;

  factory IgFollowup.fromJson(Map<String, dynamic> j) => IgFollowup(
        enabled: j['enabled'] == true,
        mode: j['mode'] as String,
        a: j['body_a'] as String,
        b: j['body_b'] as String,
        friendsOn: j['friends_on'] == true,
        friends: j['body_friends'] as String,
        askOn: j['ask_on'] == true,
        ask: j['body_ask'] as String,
        pauseReason: j['pause_reason'] as String?,
      );
}

typedef IgFollowupStat = ({String variant, int sent, int failed, int replied, int phones});
typedef IgFollowupNext = ({String id, String name, DateTime dueAt, String? product});
typedef IgAdSource = ({String id, String? product, int contacts});

class IgRepository {
  IgRepository(this._db);
  final SupabaseClient _db;

  Future<List<IgContact>> inbox(int limit) async {
    final rows = await _db.from('ig_inbox').select().order('last_at', ascending: false, nullsFirst: false).limit(limit);
    return rows.map(IgContact.fromJson).toList();
  }

  /// Searches every conversation, not only the loaded ones.
  Future<List<IgContact>> search(String query) async {
    final q = query.replaceAll(RegExp(r'[%*,()"\\]'), ' ').trim();
    if (q.isEmpty) return const [];
    final like = '"*$q*"';
    final rows = await _db
        .from('ig_inbox')
        .select()
        .or('username.ilike.$like,display_name.ilike.$like,last_body.ilike.$like,whatsapp.ilike.$like')
        .order('last_at', ascending: false, nullsFirst: false)
        .limit(100);
    return rows.map(IgContact.fromJson).toList();
  }

  Future<IgContact?> contact(String id) async {
    final row = await _db.from('ig_inbox').select().eq('igsid', id).maybeSingle();
    return row == null ? null : IgContact.fromJson(row);
  }

  /// The latest messages of a conversation, newest first.
  Future<List<IgMessage>> thread(String id) async {
    final rows = await _db
        .from('ig_messages')
        .select('direction,body,attachments,sent_at')
        .eq('igsid', id)
        .order('sent_at', ascending: false)
        .limit(200);
    return rows.map(IgMessage.fromJson).toList();
  }

  /// Sends one reply. Never retried here: a lost answer may still mean "sent".
  Future<void> send(String id, String text) async {
    try {
      await _db.functions.invoke('ig-send', body: {'igsid': id, 'text': text});
    } on FunctionException catch (e) {
      final d = e.details is Map ? e.details as Map : const {};
      throw AdminFailure(switch (d['error']) {
        'empty' => 'اكتب الرد أولاً.',
        'too_long' => 'الرد أطول من الحد المسموح في إنستغرام.',
        'window_closed' => 'انتهت مهلة 24 ساعة. يمكن الرد بعد أن يراسلك الزبون من جديد.',
        'forbidden' => 'لا تملك صلاحية الإرسال. سجّل الدخول من جديد.',
        'token' => 'رمز الربط مع إنستغرام غير صالح أو مفقود.',
        'permission' => 'إنستغرام رفض الإرسال: صلاحية التطبيق غير كافية (${d['code']}).',
        'unavailable' => 'هذا الحساب لا يستقبل الرسائل حالياً.',
        'rate_limited' => 'محاولات كثيرة. انتظر قليلاً ثم حاول مجدداً.',
        'rejected' => 'إنستغرام رفض الرسالة (${d['code']}).',
        'not_found' => 'المحادثة غير موجودة.',
        _ => _unsure,
      });
    } catch (_) {
      throw const AdminFailure(_unsure);
    }
  }

  static const _unsure = 'لم يصل تأكيد الإرسال. تحقّق من المحادثة بعد دقيقة قبل إعادة الإرسال.';

  Future<List<IgEligible>> eligible() async {
    final rows = await _db.from('ig_eligible_contacts').select().order('last_inbound_at', ascending: false);
    return rows.map(IgEligible.fromJson).toList();
  }

  Future<int> contactCount() => _db.from('ig_contacts').count(CountOption.exact);

  Future<List<IgBroadcast>> broadcasts() async {
    final rows = await _db
        .from('ig_broadcasts')
        .select('id,body,status,pause_reason,queued_at,created_at,'
            'ig_broadcast_recipients(igsid,status,error,ig_contacts(username,display_name))')
        .neq('status', 'draft')
        .order('created_at', ascending: false)
        .limit(20);
    return rows.map(IgBroadcast.fromJson).toList();
  }

  /// [id] identifies this broadcast: repeating the call with it never sends twice.
  Future<int> startBroadcast(String id, String body, List<String> recipients) async {
    try {
      final n = await _db.rpc('ig_broadcast_start', params: {
        'p_id': id,
        'p_name': 'إرسال ${DateTime.now().toIso8601String().substring(0, 16)}',
        'p_body': body,
        'p_recipients': recipients,
      });
      return n as int;
    } on PostgrestException catch (e) {
      throw AdminFailure(switch (e.message) {
        'busy' => 'يوجد إرسال لم ينتهِ. أوقفه أو انتظر اكتماله.',
        'no_recipients' => 'انتهت مهلة كل المحددين. حدّث القائمة.',
        'bad_text' => 'النص فارغ أو أطول من الحد المسموح.',
        'forbidden' => 'لا تملك صلاحية الإرسال.',
        _ => 'تعذّر بدء الإرسال. حاول مجدداً.',
      });
    } catch (_) {
      throw const AdminFailure('لم يصل تأكيد. اضغط إرسال مرة أخرى، ولن تُكرَّر الرسالة على أحد.');
    }
  }

  Future<IgFollowup> followup() async =>
      IgFollowup.fromJson(await _db.from('ig_followup_settings').select().single());

  Future<List<IgFollowupStat>> followupStats() async {
    final rows = await _db.from('ig_followup_stats').select().order('variant');
    return [
      for (final r in rows)
        (
          variant: r['variant'] as String,
          sent: r['sent'] as int,
          failed: r['failed'] as int,
          replied: r['replied'] as int,
          phones: r['phones'] as int,
        ),
    ];
  }

  Future<List<IgFollowupNext>> followupNext() async {
    final rows = await _db.from('ig_followup_candidates').select().order('due_at');
    return [
      for (final r in rows)
        (
          id: r['igsid'] as String,
          name: _igName(r),
          dueAt: DateTime.parse(r['due_at'] as String).toLocal(),
          product: r['product'] as String?,
        ),
    ];
  }

  /// The book this customer asked about: chosen by hand, or guessed from the ad and the messages.
  Future<String?> product(String id) async => await _db.rpc('ig_product', params: {'p_igsid': id}) as String?;

  Future<List<IgAdSource>> adSources() async {
    final rows = await _db.from('ig_ad_sources').select().order('last_at', ascending: false);
    return [
      for (final r in rows)
        (id: r['ad_id'] as String, product: r['product'] as String?, contacts: r['contacts'] as int),
    ];
  }

  Future<void> setAdProduct(String adId, String product) async {
    try {
      await _db.rpc('ig_ad_set_product', params: {'p_ad': adId, 'p_product': product});
    } catch (_) {
      throw const AdminFailure('تعذّر الحفظ. حاول مجدداً.');
    }
  }

  Future<void> saveFollowup({
    required bool enabled,
    required String mode,
    required String a,
    required String b,
    required bool friendsOn,
    required String friends,
    required bool askOn,
    required String ask,
  }) async {
    try {
      // The switch comes last, so nothing is sent with the old texts.
      await _db.rpc('ig_followup_save_products',
          params: {'p_friends_on': friendsOn, 'p_friends': friends, 'p_ask_on': askOn, 'p_ask': ask});
      await _db.rpc('ig_followup_save', params: {'p_enabled': enabled, 'p_mode': mode, 'p_a': a, 'p_b': b});
    } catch (_) {
      throw const AdminFailure('تعذّر الحفظ. حاول مجدداً.');
    }
  }

  Future<void> stopBroadcast(String id) => _broadcastAction('ig_broadcast_stop', id);
  Future<void> resumeBroadcast(String id) => _broadcastAction('ig_broadcast_resume', id);

  Future<void> _broadcastAction(String fn, String id) async {
    try {
      await _db.rpc(fn, params: {'p_id': id});
    } catch (_) {
      throw const AdminFailure('تعذّر تنفيذ الطلب. حاول مجدداً.');
    }
  }

  Future<void> saveContact(
    String id, {
    required List<String> tags,
    required String? notes,
    required String? whatsapp,
    required bool whatsappOptIn,
    required bool optedOut,
    required String? product,
  }) async {
    try {
      await _db.from('ig_contacts').update({
        'tags': tags,
        'notes': notes,
        'whatsapp': whatsapp,
        'whatsapp_opt_in': whatsappOptIn && whatsapp != null,
        'opted_out': optedOut,
        'product': product,
      }).eq('igsid', id);
    } on PostgrestException {
      throw const AdminFailure('تعذّر الحفظ. حاول مجدداً.');
    }
  }
}

final igRepositoryProvider = Provider((ref) => IgRepository(Supabase.instance.client));

void _refreshEvery(Ref ref, Duration every) {
  final timer = Timer(every, ref.invalidateSelf);
  ref.onDispose(timer.cancel);
}

/// Conversations per step of "show older" (the server returns 1000 at most).
const igInboxStep = 250;
const igInboxMax = 1000;

/// Newest conversations, by count. Refreshes itself while the messages page is open.
final igInboxProvider = FutureProvider.autoDispose.family<List<IgContact>, int>((ref, limit) {
  _refreshEvery(ref, const Duration(seconds: 30));
  return ref.watch(igRepositoryProvider).inbox(limit);
});

final igSearchProvider =
    FutureProvider.autoDispose.family<List<IgContact>, String>((ref, q) => ref.watch(igRepositoryProvider).search(q));

/// One conversation that is not in the loaded list.
final igContactProvider = FutureProvider.autoDispose.family<IgContact?, String>((ref, id) {
  _refreshEvery(ref, const Duration(seconds: 30));
  return ref.watch(igRepositoryProvider).contact(id);
});

final igEligibleProvider = FutureProvider.autoDispose<List<IgEligible>>((ref) {
  _refreshEvery(ref, const Duration(seconds: 30));
  return ref.watch(igRepositoryProvider).eligible();
});

final igContactCountProvider =
    FutureProvider.autoDispose<int>((ref) => ref.watch(igRepositoryProvider).contactCount());

final igBroadcastsProvider = FutureProvider.autoDispose<List<IgBroadcast>>((ref) {
  _refreshEvery(ref, const Duration(seconds: 5));
  return ref.watch(igRepositoryProvider).broadcasts();
});

final igFollowupProvider =
    FutureProvider.autoDispose<IgFollowup>((ref) => ref.watch(igRepositoryProvider).followup());

final igFollowupStatsProvider = FutureProvider.autoDispose<List<IgFollowupStat>>((ref) {
  _refreshEvery(ref, const Duration(seconds: 30));
  return ref.watch(igRepositoryProvider).followupStats();
});

final igFollowupNextProvider = FutureProvider.autoDispose<List<IgFollowupNext>>((ref) {
  _refreshEvery(ref, const Duration(seconds: 30));
  return ref.watch(igRepositoryProvider).followupNext();
});

final igAdSourcesProvider =
    FutureProvider.autoDispose<List<IgAdSource>>((ref) => ref.watch(igRepositoryProvider).adSources());

final igProductProvider = FutureProvider.autoDispose.family<String?, String>((ref, id) {
  _refreshEvery(ref, const Duration(seconds: 30));
  return ref.watch(igRepositoryProvider).product(id);
});

final igThreadProvider = FutureProvider.autoDispose.family<List<IgMessage>, String>((ref, id) {
  _refreshEvery(ref, const Duration(seconds: 15));
  return ref.watch(igRepositoryProvider).thread(id);
});
