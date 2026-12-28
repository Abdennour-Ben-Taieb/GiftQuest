import '../repositories/auth_repository.dart' show LoginStatus;

/// Finds out why the signed-in user has no profile: up to 4 login checks, 5
/// seconds apart. Deleting an account removes the profile shortly before the
/// login, so a login that exists proves nothing until the last check.
///
/// - [LoginStatus.gone]: the account was deleted.
/// - [LoginStatus.exists]: all checks say so, the account was half created.
/// - [LoginStatus.unknown]: a check failed, or [stillMissing] turned false.
Future<LoginStatus> explainMissingProfile({
  required bool Function() stillMissing,
  required Future<LoginStatus> Function() checkLogin,
}) async {
  var result = LoginStatus.exists;
  for (var i = 0; i < 4; i++) {
    if (i > 0) await Future<void>.delayed(const Duration(seconds: 5));
    if (!stillMissing()) return LoginStatus.unknown;
    final login = await checkLogin();
    if (login == LoginStatus.gone) return login;
    if (login == LoginStatus.unknown) result = login;
  }
  return stillMissing() ? result : LoginStatus.unknown;
}
