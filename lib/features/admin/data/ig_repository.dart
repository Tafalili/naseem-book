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
    required this.lastInboundAt,
    required this.lastBody,
    required this.lastIsMine,
    required this.lastAt,
    required this.lastHasAttachment,
  });

  final String id;
  final String? username, displayName, notes, whatsapp, adId, lastBody;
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

  Future<void> saveContact(
    String id, {
    required List<String> tags,
    required String? notes,
    required String? whatsapp,
    required bool whatsappOptIn,
    required bool optedOut,
  }) async {
    try {
      await _db.from('ig_contacts').update({
        'tags': tags,
        'notes': notes,
        'whatsapp': whatsapp,
        'whatsapp_opt_in': whatsappOptIn && whatsapp != null,
        'opted_out': optedOut,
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

final igThreadProvider = FutureProvider.autoDispose.family<List<IgMessage>, String>((ref, id) {
  _refreshEvery(ref, const Duration(seconds: 15));
  return ref.watch(igRepositoryProvider).thread(id);
});
