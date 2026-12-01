// Local (pre-checkout) book draft. Photos live in IndexedDB; this JSON in
// shared_preferences. Placement offsets are fractions of the slot size so
// they survive any render resolution (screen or 300 DPI print).

class PhotoRef {
  const PhotoRef({required this.id, required this.width, required this.height});
  final String id;
  final int width, height; // compressed full-size pixels

  Map<String, dynamic> toJson() => {'id': id, 'w': width, 'h': height};
  factory PhotoRef.fromJson(Map<String, dynamic> j) =>
      PhotoRef(id: j['id'] as String, width: j['w'] as int, height: j['h'] as int);
}

class Placement {
  const Placement({required this.photoId, this.scale = 1, this.dx = 0, this.dy = 0, this.rot = 0});
  final String photoId;
  final double scale; // >= 1, relative to "cover" fit
  final double dx, dy; // offset as fraction of slot width/height
  final int rot; // quarter turns clockwise, 0..3 (turns a portrait photo landscape and back)

  Placement copyWith({double? scale, double? dx, double? dy, int? rot}) => Placement(
      photoId: photoId,
      scale: scale ?? this.scale,
      dx: dx ?? this.dx,
      dy: dy ?? this.dy,
      rot: (rot ?? this.rot) % 4);

  Map<String, dynamic> toJson() => {'photo': photoId, 's': scale, 'dx': dx, 'dy': dy, if (rot != 0) 'r': rot};
  factory Placement.fromJson(Map<String, dynamic> j) => Placement(
        photoId: j['photo'] as String,
        scale: (j['s'] as num).toDouble(),
        dx: (j['dx'] as num).toDouble(),
        dy: (j['dy'] as num).toDouble(),
        rot: ((j['r'] as num?) ?? 0).toInt() % 4,
      );
}

/// How a printed text sits on its page: font, size multiplier, centre offset
/// (fractions of the page) and extra rotation in radians.
class TextBox {
  const TextBox({this.font, this.scale = 1, this.dx = 0, this.dy = 0, this.rot = 0});
  final String? font; // null = the book's default (Amiri)
  final double scale, dx, dy, rot;

  static const minScale = .5, maxScale = 2.5;
  bool get isDefault => font == null && scale == 1 && dx == 0 && dy == 0 && rot == 0;

  TextBox copyWith({String? font, double? scale, double? dx, double? dy, double? rot}) => TextBox(
      font: font ?? this.font,
      scale: scale ?? this.scale,
      dx: dx ?? this.dx,
      dy: dy ?? this.dy,
      rot: rot ?? this.rot);

  TextBox resetPlacement() => TextBox(font: font);

  Map<String, dynamic> toJson() =>
      {if (font != null) 'font': font, 'scale': scale, 'dx': dx, 'dy': dy, 'rot': rot};
  factory TextBox.fromJson(Map<String, dynamic> j) => TextBox(
        font: j['font'] as String?,
        scale: (j['scale'] as num?)?.toDouble() ?? 1,
        dx: (j['dx'] as num?)?.toDouble() ?? 0,
        dy: (j['dy'] as num?)?.toDouble() ?? 0,
        rot: (j['rot'] as num?)?.toDouble() ?? 0,
      );
}

enum CoverMode { manual, designer }

/// Free element on the cover (a photo now; stickers once provided).
class CoverElement {
  const CoverElement({
    required this.photoId,
    this.cx = .5,
    this.cy = .35,
    this.width = .45,
    this.rotation = 0,
    this.sourcePhotoId,
    this.cutTolerance = .12,
  });
  final String photoId;
  final double cx, cy; // centre, fraction of cover size
  final double width; // fraction of cover width
  final double rotation; // radians

  /// Set when [photoId] is a cut-out (white background removed) of this photo.
  final String? sourcePhotoId;
  final double cutTolerance;
  bool get isCutOut => sourcePhotoId != null;

  CoverElement copyWith({
    String? photoId,
    double? cx,
    double? cy,
    double? width,
    double? rotation,
    String? sourcePhotoId,
    bool clearSource = false,
    double? cutTolerance,
  }) =>
      CoverElement(
        photoId: photoId ?? this.photoId,
        cx: cx ?? this.cx,
        cy: cy ?? this.cy,
        width: width ?? this.width,
        rotation: rotation ?? this.rotation,
        sourcePhotoId: clearSource ? null : (sourcePhotoId ?? this.sourcePhotoId),
        cutTolerance: cutTolerance ?? this.cutTolerance,
      );

  Map<String, dynamic> toJson() => {
        'photo': photoId,
        'cx': cx,
        'cy': cy,
        'w': width,
        'r': rotation,
        if (sourcePhotoId != null) 'src': sourcePhotoId,
        if (sourcePhotoId != null) 'tol': cutTolerance,
      };
  factory CoverElement.fromJson(Map<String, dynamic> j) => CoverElement(
        photoId: j['photo'] as String,
        cx: (j['cx'] as num).toDouble(),
        cy: (j['cy'] as num).toDouble(),
        width: (j['w'] as num).toDouble(),
        rotation: (j['r'] as num).toDouble(),
        sourcePhotoId: j['src'] as String?,
        cutTolerance: (j['tol'] as num?)?.toDouble() ?? .12,
      );
}

/// Where the child's name sits on the cover, relative to the template's name box:
/// centre offset as a fraction of the cover size, and a size multiplier.
class NamePos {
  const NamePos({this.dx = 0, this.dy = 0, this.scale = 1, this.rot = 0});
  final double dx, dy, scale;
  final double rot; // radians, on top of the template's rotation

  static const minScale = .5, maxScale = 2.5;
  bool get isDefault => dx == 0 && dy == 0 && scale == 1 && rot == 0;

  NamePos copyWith({double? dx, double? dy, double? scale, double? rot}) => NamePos(
      dx: dx ?? this.dx, dy: dy ?? this.dy, scale: scale ?? this.scale, rot: rot ?? this.rot);

  Map<String, dynamic> toJson() => {'dx': dx, 'dy': dy, 'scale': scale, 'rot': rot};
  factory NamePos.fromJson(Map<String, dynamic> j) => NamePos(
        dx: (j['dx'] as num?)?.toDouble() ?? 0,
        dy: (j['dy'] as num?)?.toDouble() ?? 0,
        scale: (j['scale'] as num?)?.toDouble() ?? 1,
        rot: (j['rot'] as num?)?.toDouble() ?? 0,
      );
}

class CoverDesign {
  const CoverDesign({
    this.mode = CoverMode.manual,
    this.childName = '',
    this.font = 'ArefRuqaa',
    this.color = 0xFF2B2622,
    this.element,
    this.designerNotes = '',
    this.namePos = const NamePos(),
    this.named,
  });

  /// Name shown (and printed) on the cover of a book ordered without a name.
  static const plainName = 'نسيم';

  final CoverMode mode;
  final String childName;
  final String font;
  final int color;
  final CoverElement? element;
  final String designerNotes;
  final NamePos namePos;

  /// The customer's choice before designing: true = with the child's name
  /// (paid), false = without a name (cover shows [plainName], locked),
  /// null = not asked yet. Older drafts with a name count as true.
  final bool? named;
  bool? get nameChoice => named ?? (childName.trim().isNotEmpty || mode == CoverMode.designer ? true : null);
  bool get plain => named == false;

  /// The name charge applies: a typed name, or «باسم طفلك» chosen (the name
  /// may be an uploaded picture). «اتركه لذوقكم» has its own charge.
  bool get chargesName => mode != CoverMode.designer && (named == true || childName.trim().isNotEmpty);

  CoverDesign copyWith({
    CoverMode? mode,
    String? childName,
    String? font,
    int? color,
    CoverElement? element,
    bool clearElement = false,
    String? designerNotes,
    NamePos? namePos,
    bool? named,
  }) =>
      CoverDesign(
        mode: mode ?? this.mode,
        childName: childName ?? this.childName,
        font: font ?? this.font,
        color: color ?? this.color,
        element: clearElement ? null : (element ?? this.element),
        designerNotes: designerNotes ?? this.designerNotes,
        namePos: namePos ?? this.namePos,
        named: named ?? this.named,
      );

  Map<String, dynamic> toJson() => {
        if (named != null) 'named': named,
        'mode': mode.name,
        'name': childName,
        'font': font,
        'color': color,
        if (element != null) 'element': element!.toJson(),
        'notes': designerNotes,
        if (!namePos.isDefault) 'name_pos': namePos.toJson(),
      };

  factory CoverDesign.fromJson(Map<String, dynamic> j) => CoverDesign(
        mode: CoverMode.values.asNameMap()[j['mode']] ?? CoverMode.manual,
        childName: j['name'] as String? ?? '',
        font: j['font'] as String? ?? 'ArefRuqaa',
        color: j['color'] as int? ?? 0xFF2B2622,
        element: j['element'] == null
            ? null
            : CoverElement.fromJson(Map<String, dynamic>.from(j['element'] as Map)),
        designerNotes: j['notes'] as String? ?? '',
        namePos: j['name_pos'] is Map
            ? NamePos.fromJson(Map<String, dynamic>.from(j['name_pos'] as Map))
            : const NamePos(),
        named: j['named'] as bool?,
      );
}

/// A customer can design several books (one per child) of the same product.
/// The first book's id is the product slug; later ones are `slug~suffix`.
String slugOfBook(String bookId) => bookId.split('~').first;
String newBookId(String slug) => '$slug~${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';

class BookDraft {
  const BookDraft({
    required this.productSlug,
    String? bookId,
    this.photos = const [],
    this.placements = const {},
    this.texts = const {},
    this.cover = const CoverDesign(),
    this.textBoxes = const {},
    this.updatedAt,
  }) : bookId = bookId ?? productSlug;

  final String productSlug;
  final String bookId;
  final List<PhotoRef> photos;
  final Map<String, Placement> placements; // slotId -> placement
  final Map<String, String> texts; // textSlotId -> printed text
  final CoverDesign cover;
  final Map<String, TextBox> textBoxes; // textSlotId -> font / size / position
  final DateTime? updatedAt;

  TextBox textBox(String slotId) => textBoxes[slotId] ?? const TextBox();

  PhotoRef? photo(String id) {
    for (final p in photos) {
      if (p.id == id) return p;
    }
    return null;
  }

  Set<String> get usedPhotoIds => {
        ...placements.values.map((p) => p.photoId),
        if (cover.element != null) cover.element!.photoId,
      };

  /// Memory texts (paid add-on). Child-name lines are filled from the cover name.
  bool get hasPrintedText => texts.values.any((t) => t.trim().isNotEmpty);

  BookDraft copyWith({
    List<PhotoRef>? photos,
    Map<String, Placement>? placements,
    Map<String, String>? texts,
    CoverDesign? cover,
    Map<String, TextBox>? textBoxes,
  }) =>
      BookDraft(
        productSlug: productSlug,
        bookId: bookId,
        photos: photos ?? this.photos,
        placements: placements ?? this.placements,
        texts: texts ?? this.texts,
        cover: cover ?? this.cover,
        textBoxes: textBoxes ?? this.textBoxes,
        updatedAt: DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'v': 1,
        'slug': productSlug,
        'book': bookId,
        'photos': photos.map((p) => p.toJson()).toList(),
        'placements': placements.map((k, v) => MapEntry(k, v.toJson())),
        'texts': texts,
        'cover': cover.toJson(),
        if (textBoxes.isNotEmpty) 'text_boxes': textBoxes.map((k, v) => MapEntry(k, v.toJson())),
        'updated': updatedAt?.toIso8601String(),
      };

  factory BookDraft.fromJson(Map<String, dynamic> j) => BookDraft(
        productSlug: j['slug'] as String,
        bookId: j['book'] as String?,
        photos: ((j['photos'] as List?) ?? const [])
            .map((e) => PhotoRef.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        placements: ((j['placements'] as Map?) ?? const {}).map((k, v) =>
            MapEntry(k as String, Placement.fromJson(Map<String, dynamic>.from(v as Map)))),
        texts: ((j['texts'] as Map?) ?? const {}).map((k, v) => MapEntry(k as String, v as String)),
        cover: j['cover'] == null
            ? const CoverDesign()
            : CoverDesign.fromJson(Map<String, dynamic>.from(j['cover'] as Map)),
        textBoxes: ((j['text_boxes'] as Map?) ?? const {}).map((k, v) =>
            MapEntry(k as String, TextBox.fromJson(Map<String, dynamic>.from(v as Map)))),
        updatedAt: DateTime.tryParse(j['updated'] as String? ?? ''),
      );
}
