/// Build-time configuration, overridable via --dart-define.
///
/// Defaults match the values used by the Kotlin app (see local.properties
/// in the GiftQuest Android project) so the app works out of the box.
class AppConfig {
  static const String cloudinaryCloud = String.fromEnvironment(
    'CLOUDINARY_CLOUD',
    defaultValue: 'dyhybiueu',
  );

  static const String cloudinaryPreset = String.fromEnvironment(
    'CLOUDINARY_PRESET',
    defaultValue: 'giftquest_pfp',
  );

  static const String webClientId = String.fromEnvironment(
    'WEB_CLIENT_ID',
    defaultValue:
        '47304546314-v7c7jjv0teh1rpueihn8v9mghb47r47g.apps.googleusercontent.com',
  );

  /// Our Cloudflare Worker for the AI guessing game (`worker/giftquest-ai.js`).
  /// It holds the AI key, so the app needs no secret of its own.
  static const String aiWorkerUrl = String.fromEnvironment(
    'AI_WORKER_URL',
    defaultValue: 'https://giftquest-ai.abdelnourbentaieb.workers.dev/',
  );
}
