/// One of the partner's wishes, as our Worker lets the guesser see it. The app
/// never reads these from Firestore: that would download the answers.
class PartnerWish {
  const PartnerWish({
    required this.itemId,
    required this.createdAt,
    required this._locked,
    required this.unlockAt,
    required this.details,
  });

  final String itemId;
  final DateTime? createdAt;

  /// As of when the list was loaded.
  final bool _locked;

  /// Only for wishes that unlock on a date.
  final DateTime? unlockAt;

  /// Null until the wish has been won.
  final WishDetails? details;

  /// Whether the wish can't be guessed yet. A date that has passed since the
  /// list was loaded counts, so the row opens on time even when offline.
  bool get isLocked {
    final unlock = unlockAt;
    return _locked && (unlock == null || unlock.isAfter(DateTime.now()));
  }

  factory PartnerWish.fromJson(Map<String, dynamic> json) {
    final details = json['wish'] as Map<String, dynamic>?;
    return PartnerWish(
      itemId: json['itemId'] as String,
      createdAt: _parseDate(json['createdAt']),
      locked: json['locked'] as bool,
      unlockAt: _parseDate(json['unlockAt']),
      details: details == null ? null : WishDetails.fromJson(details),
    );
  }

  static DateTime? _parseDate(Object? value) =>
      value is String ? DateTime.tryParse(value)?.toLocal() : null;
}

/// What a win reveals.
class WishDetails {
  const WishDetails({
    required this.title,
    required this.hint,
    required this.photoUrl,
    required this.price,
    required this.currency,
  });

  final String title;
  final String hint;
  final String? photoUrl;

  /// 0 when the wisher didn't give one.
  final double price;
  final String currency;

  factory WishDetails.fromJson(Map<String, dynamic> json) => WishDetails(
    title: json['title'] as String,
    hint: json['hint'] as String,
    photoUrl: json['photoUrl'] as String?,
    price: (json['price'] as num).toDouble(),
    currency: json['currency'] as String,
  );
}
