/// The parts of a profile its owner can edit. A null or empty [photoUrl] means
/// no photo.
typedef ProfileFields = ({String name, String nickname, String? photoUrl});

/// The Firestore fields to write to turn [before] into [after]: only those
/// that differ. Spaces around the names don't count. A removed photo is
/// included as null.
Map<String, String?> changedProfileFields(
  ProfileFields before,
  ProfileFields after,
) {
  final name = after.name.trim();
  final nickname = after.nickname.trim();
  final photoUrl = _orNull(after.photoUrl);
  return {
    if (name != before.name.trim()) 'name': name,
    if (nickname != before.nickname.trim()) 'nickname': nickname,
    if (photoUrl != _orNull(before.photoUrl)) 'photoUrl': photoUrl,
  };
}

String? _orNull(String? url) => url == null || url.isEmpty ? null : url;
