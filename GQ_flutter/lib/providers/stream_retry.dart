/// Retry policy for the live Firestore providers: three quick attempts
/// (~1.4s in total), then give up and surface the error.
///
/// Riverpod's default policy keeps retrying for over half a minute, and
/// reports the provider as "loading" the whole time — which would hide
/// Home's error state behind a skeleton. Dropped connections don't need the
/// longer policy: Firestore reconnects its own listeners.
Duration? quickRetry(int retryCount, Object error) {
  if (retryCount >= 3 || error is Error) return null;
  return Duration(milliseconds: 200 * (1 << retryCount));
}
