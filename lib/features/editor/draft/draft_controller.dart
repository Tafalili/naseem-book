import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'book_draft.dart';
import 'image_tools.dart';
import 'photo_store.dart';

class DraftState {
  const DraftState({this.draft, this.importing = 0, this.error});
  final BookDraft? draft;
  final int importing; // photos currently being compressed
  final String? error;

  DraftState copyWith({BookDraft? draft, int? importing, String? error, bool clearError = false}) =>
      DraftState(
        draft: draft ?? this.draft,
        importing: importing ?? this.importing,
        error: clearError ? null : (error ?? this.error),
      );
}

class DraftController extends Notifier<DraftState> {
  static String _key(String bookId) => 'draft:$bookId';
  final _rand = math.Random();

  @override
  DraftState build() => const DraftState();

  Future<void> load(String bookId) async {
    if (state.draft?.bookId == bookId) return;
    state = DraftState(draft: await readDraft(bookId));
  }

  Future<void> _save(BookDraft d) async {
    state = state.copyWith(draft: d);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key(d.bookId), jsonEncode(d.toJson()));
  }

  BookDraft get _d => state.draft!;

  String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${_rand.nextInt(1 << 20).toRadixString(36)}';

  /// Picks and compresses photos; returns the new photo ids in pick order.
  Future<List<String>> importPhotos({bool multiple = true}) async {
    final files = await pickImages(multiple: multiple);
    if (files.isEmpty) return const [];
    state = state.copyWith(importing: state.importing + files.length, clearError: true);
    final ids = <String>[];
    var failed = 0;
    for (final f in files) {
      try {
        final c = await compressPhoto(f);
        final id = _newId();
        await PhotoStore.instance.put(id, full: c.full, preview: c.preview);
        ids.add(id);
        await _save(_d.copyWith(photos: [..._d.photos, PhotoRef(id: id, width: c.width, height: c.height)]));
      } catch (_) {
        failed++;
      } finally {
        state = state.copyWith(importing: state.importing - 1);
      }
    }
    if (failed > 0) {
      state = state.copyWith(error: 'تعذّر قراءة $failed من الصور. جرّبي صيغة JPG أو PNG.');
    }
    return ids;
  }

  /// Makes the cover picture's white background transparent (from its
  /// original photo), or redoes it with another [tolerance]. Returns false
  /// when the picture could not be processed.
  Future<bool> cutOutCoverElement(double tolerance) async {
    final el = _d.cover.element;
    if (el == null) return false;
    final srcId = el.sourcePhotoId ?? el.photoId;
    final bytes = await PhotoStore.instance.full(srcId);
    if (bytes == null) return false;
    try {
      final c = await removeWhiteBackground(bytes, tolerance: tolerance);
      final id = _newId();
      await PhotoStore.instance.put(id, full: c.full, preview: c.preview);
      final old = el.isCutOut ? el.photoId : null;
      final cur = _d.cover.element ?? el;
      await _save(_d.copyWith(
        photos: [
          for (final p in _d.photos)
            if (p.id != old) p,
          PhotoRef(id: id, width: c.width, height: c.height),
        ],
        cover: _d.cover.copyWith(
            element: cur.copyWith(photoId: id, sourcePhotoId: srcId, cutTolerance: tolerance)),
      ));
      if (old != null) await PhotoStore.instance.delete(old);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Puts the original picture (with its background) back on the cover.
  Future<void> undoCoverCutOut() async {
    final el = _d.cover.element;
    if (el == null || !el.isCutOut) return;
    final old = el.photoId;
    await _save(_d.copyWith(
      photos: _d.photos.where((p) => p.id != old).toList(),
      cover: _d.cover.copyWith(element: el.copyWith(photoId: el.sourcePhotoId, clearSource: true)),
    ));
    await PhotoStore.instance.delete(old);
  }

  /// The before-designing choice. Without a name the cover goes back to
  /// the plain «نسيم» cover (name, picture and designer request cleared).
  Future<void> setNamed(bool named) => _save(_d.copyWith(
      cover: named ? _d.cover.copyWith(named: true) : const CoverDesign(named: false)));

  Future<void> removePhoto(String id) async {
    final placements = {..._d.placements}..removeWhere((_, p) => p.photoId == id);
    var cover = _d.cover;
    if (cover.element?.photoId == id) cover = cover.copyWith(clearElement: true);
    await _save(_d.copyWith(
      photos: _d.photos.where((p) => p.id != id).toList(),
      placements: placements,
      cover: cover,
    ));
    await PhotoStore.instance.delete(id);
  }

  Future<void> place(String slotId, String photoId) =>
      _save(_d.copyWith(placements: {..._d.placements, slotId: Placement(photoId: photoId)}));

  Future<void> updatePlacement(String slotId, Placement p) =>
      _save(_d.copyWith(placements: {..._d.placements, slotId: p}));

  Future<void> clearSlot(String slotId) =>
      _save(_d.copyWith(placements: {..._d.placements}..remove(slotId)));

  /// Fills empty slots (in page order) with photos not used yet.
  Future<int> autoFill(List<String> slotIdsInOrder) async {
    final used = _d.usedPhotoIds;
    final free = _d.photos.where((p) => !used.contains(p.id)).map((p) => p.id).toList();
    final placements = {..._d.placements};
    var n = 0;
    for (final s in slotIdsInOrder) {
      if (free.isEmpty) break;
      if (placements.containsKey(s)) continue;
      placements[s] = Placement(photoId: free.removeAt(0));
      n++;
    }
    await _save(_d.copyWith(placements: placements));
    return n;
  }

  Future<void> setText(String slotId, String text) {
    final texts = {..._d.texts};
    if (text.trim().isEmpty) {
      texts.remove(slotId);
    } else {
      texts[slotId] = text.trim();
    }
    return _save(_d.copyWith(texts: texts));
  }

  Future<void> updateCover(CoverDesign cover) => _save(_d.copyWith(cover: cover));

  Future<void> updateTextBox(String slotId, TextBox box) => _save(_d.copyWith(
      textBoxes: {..._d.textBoxes}..[slotId] = box));

  /// After a successful order: drop the local draft and its photos.
  Future<void> discard(String bookId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key(bookId));
    if (raw != null) {
      try {
        final d = BookDraft.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        for (final p in d.photos) {
          await PhotoStore.instance.delete(p.id);
        }
      } catch (_) {}
    }
    await prefs.remove(_key(bookId));
    if (state.draft?.bookId == bookId) {
      state = DraftState(draft: BookDraft(productSlug: slugOfBook(bookId), bookId: bookId));
    }
  }
}

/// Reads a saved draft without making it the editor's active one.
Future<BookDraft> readDraft(String bookId) async {
  final raw = (await SharedPreferences.getInstance()).getString(DraftController._key(bookId));
  final fresh = BookDraft(productSlug: slugOfBook(bookId), bookId: bookId);
  if (raw == null) return fresh;
  try {
    final d = BookDraft.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    return d.bookId == bookId ? d : fresh;
  } catch (_) {
    return fresh;
  }
}

/// Saved drafts by book id (cart and checkout show several books at once).
final savedDraftProvider = FutureProvider.autoDispose.family<BookDraft, String>((ref, bookId) {
  // Re-read whenever the editor saves this book.
  ref.watch(draftProvider.select((s) => s.draft?.bookId == bookId ? s.draft : null));
  return readDraft(bookId);
});

final draftProvider = NotifierProvider<DraftController, DraftState>(DraftController.new);

/// Preview bytes for a stored photo (cached per id).
final photoPreviewProvider = FutureProvider.family<Uint8List?, String>(
    (ref, id) => PhotoStore.instance.preview(id));
