# DEV_LOG

Running log of the GiftQuest Flutter rebuild (port of `../GiftQuest`, the Kotlin/Compose original). Newest entries first.

---

## Real tests for Login and Sign up

`test/widget_test.dart` was still Flutter's counter template and always failed. It now has 6 tests of the two screens, with the app's theme and no Firebase: when "Log In" and "Create Account" are enabled, that "Sign Up" opens the sign-up screen, and that there is no date of birth field.

They use a 360 x 800 screen and the bundled fonts, because the default test font is much wider than the real ones. Anything that overflows fails the test.

**Bug fixed:** on Login, an email of only spaces enabled "Log In", but tapping it did nothing, because the email was trimmed only after the tap. `lib/screens/login_screen.dart` now trims it in `canSubmit` too, and a test covers it.

### Verification
`flutter analyze` → no issues found. `flutter test` → all 38 tests passed. The spaces test failed before the fix. On a 160-wide screen the first 5 tests fail with overflow errors, as they should. APK not built, not run.

---

## Slow or failed photo uploads

- `lib/screens/edit_profile_screen.dart` — "Uploading photo…" shows under Save, and after 8 seconds "Still uploading. Your connection looks slow."
- **Failed saves** now show in a card above Save, styled like the sign-up error, until the user changes something or saves again. The screen scrolls to it if needed. "No response yet" uses the same card in neutral colors, and also says so if the photo didn't upload. Snackbars are only used once the screen has closed.
- **Smaller uploads:** picked photos are scaled down to fit 1024 x 1024 for profiles (`signup_screen.dart`, `edit_profile_screen.dart`) and 1600 x 1600 for wishes (`add_edit_gift_screen.dart`). Photos already uploaded keep their size.

### Verification
`flutter analyze` → no issues found. `test/profile_changes_test.dart` and `test/missing_profile_test.dart` → all passed; they don't cover this screen. APK not built, not run.

---

## Edit profile

Name, nickname and photo can now be changed after signing up. The screen opens from the sheet behind Home's profile picture.

- `lib/screens/edit_profile_screen.dart` (new) — filled once from the profile it is opened with, so later updates don't overwrite the typing. A new photo is uploaded first (30s at most), then everything is saved in one write (15s at most).
- `lib/utils/profile_changes.dart` (new) — `changedProfileFields` decides which fields to write.
- `lib/repositories/user_repository.dart` — `updateProfile`, an `update()` through `AccountWrites`, so the partner link isn't touched. A removed photo is saved as `photoUrl: null`.
- `lib/screens/home_screen.dart` — the "Edit profile" row, disabled until the profile has loaded.
- **Only the photo changed and it didn't upload:** nothing was saved, so the screen stays open with "The photo didn't upload. Try again."
- **No answer within 15 seconds:** Firestore keeps the write queued, so those changes count as saved: Save is disabled until something else changes, and going back doesn't ask.

Home and Settings read the same live profile, so they update by themselves. Settings shows the name but has no photo.

A replaced or removed photo stays on Cloudinary. Deleting the account later doesn't remove it, because the Worker only knows the photo in the current profile.

### Verification
`flutter analyze` → no issues found. `test/profile_changes_test.dart` (new) → 10 passed. The screen and the Firestore write are untested. APK not built, not run.

---

## Fonts are bundled

Fredoka and Schibsted Grotesk were downloaded by `google_fonts` on first launch, so a first launch offline showed a fallback font. They now ship with the app, from `assets/fonts/`.

- `pubspec.yaml` — both families declared: Fredoka 600 and 700; Schibsted Grotesk 400, 500, 600, 700 and 400 italic. `google_fonts` is removed, and 15 packages only it needed left `pubspec.lock`; no other version changed.
- `lib/theme.dart` — the text themes use the bundled families. Sizes, weights and colors are unchanged. `ThemeData.fontFamily` is Schibsted Grotesk, so text without a theme style uses it too.
- `lib/main.dart` — both OFL licenses are registered with `LicenseRegistry`. The app has no license page yet, so users can't see them.

Text can look slightly different: `google_fonts` loaded only the regular files here, and bolder text was thickened artificially. It now uses the real medium, semibold, bold and italic files.

### Verification
`flutter analyze` → no issues found. APK not built, not run.

---

## Half-created accounts

A sign-up cut short could leave a login without a `users/{uid}` profile: the photo was uploaded before the profile was saved, and trying again only said that the email was taken.

- `lib/providers/auth_providers.dart` — `signUp` now creates the login, saves the profile without a photo, then uploads the photo (30s at most) and updates only `photoUrl`. It waits 15s at most for the profile, which Firestore keeps queued; a real error is still shown. A photo problem never fails the sign-up: Home opens with a snackbar.
- **Trying again** — if the email is taken, it signs in with the same password and creates the profile if the server has none. An existing profile isn't touched. A wrong password says "This email already has an account. Log in instead."
- `lib/main.dart`, `lib/services/missing_profile.dart` (new) — if all 4 login checks (about 15 seconds) say the login exists and the profile is still missing, a basic one is created from the Google name or the email. Not earlier, because deleting an account removes the profile shortly before the login. A single failed check means no repair until the app is reopened. It also waits while a sign-up is running, since that has the real name.
- `lib/repositories/user_repository.dart` — `createIfMissing` (a transaction, so it can't overwrite a profile) and `setPhotoUrl`. Both go through `AccountWrites`.
- `lib/screens/signup_screen.dart` — no way back while the account is being created.

A transaction isn't queued offline, unlike the first save. So when trying again gets no answer within 15 seconds, it shows "Couldn't connect" instead of opening Home.

### Verification
`flutter analyze` → no issues found. `test/sign_up_test.dart` and `test/missing_profile_test.dart` (new) → 22 passed; they use stand-ins for Firebase, so the transaction and the repair in `main.dart` are untested. The old `test/widget_test.dart` wasn't run. APK not built, not run.

---

## Date of birth removed

It was collected at sign-up but never used, so the app no longer asks for it or saves it.

- `lib/screens/signup_screen.dart` — the row, its picker and the check that blocked sign-up without a date are gone.
- `lib/providers/auth_providers.dart`, `lib/models/user_profile.dart` — the parameter and the field are gone. Profiles that still have a `dateOfBirth` load as before; the value is ignored.
- `tool/admin` (`schema.mjs`, `actions.mjs`, `test-accounts.mjs`) — removed from the profile form, new profiles and the test accounts.

Values already in the database are not deleted. The admin panel shows them under "Other fields (JSON)". The live Firestore rules aren't in the repo, so it is unchecked whether they require `dateOfBirth` when a profile is created; if they do, sign-up fails.

### Verification
`flutter analyze` → no issues found. The admin files pass `node --check`. APK not built, app and admin panel not run.

---

## The partner's wishes come from the Worker

The guesser's phone used to read the partner's wishes from Firestore, which downloaded the answers. It now gets a list from the Worker (`wishes`, live, unchanged here) without names, notes, photos or prices until a wish is won. Nothing in the app reads a partner's `items` any more, so the Firestore rules can refuse it. The guesser's plays and wins still come from Firestore.

- `lib/models/partner_wish.dart` (new) — `PartnerWish`, with `WishDetails` only once won. A date lock also ends by the phone's clock, so the row opens on time even if the reload fails.
- `lib/services/ai_game_client.dart` — `partnerWishes()` (20s). A winning guess now carries the details.
- `lib/providers/partner_wishes_provider.dart` (new) — the list, scoped to both uids. `aiGameClientProvider` moved here.
- **Reloads:** pull-to-refresh, returning to the app, a "wish-added" notification (received or tapped), a new win in Firestore (also from another phone), "mark as gifted", and one timer for the next date lock. There is no polling. While another screen covers Home, the reload waits until the list is needed.
- **Failures:** a failed reload keeps the list and shows a snackbar, only on the partner tab. A failed first load shows the usual error. Only "not paired" is retried by itself, 3 times within about 1.5 seconds, because the phone that accepts a request knows about the pairing slightly before the server.
- `lib/providers/guess_chat_providers.dart` — the chat uses the `PartnerWish`. After a win whose answer was lost, the details come from a fresh list; if that fails, the reveal screen shows "couldn't load this wish" with a retry. Opening a wish that is locked shows "not unlocked yet".
- `lib/screens/home_screen.dart` — Home loads the list on either tab, so switching tabs doesn't load it again. A wish just won shows as "wish #N" until the reload brings its name.
- `Gift.isLocked` is now only about the wisher's own list, so its `isPaired` parameter is gone.

**Before changing the rules:** app versions older than this one still read the partner's items, so their partner tab will stop working. Answers that a phone downloaded earlier can stay in its local Firestore cache until the app's data is cleared.

### Verification
`flutter analyze` → no issues found. APK not built, not run, Worker not called.

---

## No more empty Home after the login is deleted

If an account was deleted while the app was closed, or from another phone, Home stayed open and went blank once Firebase noticed, which can take up to an hour.

- `lib/main.dart` — when the signed-in user has no profile, the app asks Firebase whether the login still exists: at once and up to 3 more times, 5 seconds apart, because the Worker deletes the login last. It asks again whenever the app is reopened. If the login is gone, the app signs out.
- Any sign-out the user didn't ask for now opens Login with "You've been signed out.", including a session ended by a password change elsewhere. The log out buttons and the account deletion still open Login themselves (`AuthRepository.takeSignOutRequest`).
- `AccountWrites.signedIn` — the write stop left by a deletion is now cleared when another account signs in, so a later sign-out of that account isn't mistaken for the deletion.

### Verification
`flutter analyze` → no issues found. APK not built, not run.

---

## Delete account

Settings has a red "Delete account" row, last. The Worker (`delete-account`, live, unchanged here) does all the deleting; the app confirms who is asking, stops its own writes and finds out how it ended.

- `lib/screens/delete_account_screen.dart` (new) — what is deleted, the word DELETE, then the password or Google. An account with both sign-in methods can use either. It can't be left while the deletion runs, and tapping a notification doesn't close it either.
- `lib/providers/account_deletion_provider.dart` (new) — the steps and the error messages: check that the login still exists, reauthenticate, refresh the ID token, wait for writes already under way, call the Worker (60s).
- **Identity** (`AuthRepository.reauthenticate`) — Firebase reauthentication, which can't switch accounts: another Google account is refused.
- **Writes** (`lib/services/account_writes.dart`, new) — every Firestore write in the repositories and the notification service now goes through `AccountWrites.run`, which refuses while the account is being deleted and afterwards. It opens again after a failure, or when another account signs in. New writes must use it too.
- **Missing profile** — the share code and the device token are now saved in a transaction that first checks on the server that the profile exists. This covers what a flag in memory can't: the app being closed during the deletion, or a second phone still signed in. Because a new account has no profile at first, sign-up registers for notifications again once the profile is saved, and registrations now run one after another.
- **No answer** (timeout, dropped connection, unreadable reply) — the app asks Firebase whether the login still exists, up to 4 times over about 10 seconds. Gone means success. If Firebase can't be reached, the screen says the account may already be deleted and offers "Check again"; writes stay stopped, because anything queued offline would be sent later.
- **Success** — deletes the FCM token without touching Firestore, signs out, opens Login with "Your account has been deleted".
- `StickerButtonVariant.danger` (new) — the red button.

**Known limit:** a wish photo still uploading when the deletion starts can stay on Cloudinary; the wish itself isn't saved.

### Verification
`flutter analyze` → no issues found. APK not built, not run, and the Worker wasn't called, so no account has been deleted with this yet.

---

## Back arrow on the win and lose screens

The "back to home" button is replaced by a back arrow in the top left, like the chat's. The button always opened a new Home on My Wishes; the arrow returns to the Home that is already open, so the user lands on the partner's list they came from.

- `lib/screens/reveal_screen.dart` — the arrow, "go back" on "wish not found" / "couldn't load", and the phone's back gesture all do the same normal pop. If nothing is underneath, a `PopScope` opens a new Home on the partner tab instead of closing the app.
- The app bar is transparent and the body extends behind it, so the outcome tint reaches the top of the screen. The arrow also shows while the game loads.
- The tinted background now always fills the screen. The full-width button was what stretched it, so without it the lose screen's tint would have shrunk to the width of the text.
- Removed: `_backToHome` and the spacing around the button.

### Verification
`flutter analyze` → no issues found. `flutter build apk --debug` → built. Not run on a device.

---

## Push notifications

The Worker (live, unchanged here) decides when to notify and sends through FCM. The app now keeps the list of phones, asks for the permission, and handles what arrives. Android only: on iOS the notification code does nothing.

- `pubspec.yaml` — `firebase_messaging` 16.7.1. `firebase_core`, `firebase_auth` and `cloud_firestore` moved up within the same major version, because on iOS every Firebase plugin demands one exact SDK version and the old ones asked for a different one (12.17.0, now 12.19.3 everywhere).
- `lib/services/notification_service.dart` (new) — saves this phone's token as `users/{uid}/devices/{token}` with `updatedAt`, on every start and when the token changes (the old document is then deleted). A failed save is retried when the app is reopened.
- **Sign-out** (`AuthRepository.signOut`, used by both buttons) — first deletes the device document and the FCM token, 3 seconds at most. If the token couldn't be deleted, it is never saved for the next account: signing in deletes it first. This also covers the app being closed in between.
- **Permission** — asked by Home once the user is paired and notifications are on. Never asked again after a refusal, unless the user turns the Settings switch on.
- `lib/screens/settings_screen.dart` — a "Notifications" switch for `users/{uid}.notificationsOn`. The subtitle says when Android is blocking them, for the whole app or only our channel, and updates when returning from the phone's settings. The channel check needs native code, so `MainActivity` answers it.
- **`wish-added`** — `addGift` returns the new id. The form tells the Worker after adding a wish and after "Reveal now", without waiting; errors are only logged.
- **Android** — `MainActivity` creates the "giftquest" channel. The manifest has the default channel, icon (`ic_notification.xml`, the launcher gift with thicker lines) and color, and the label is now "GiftQuest".
- `lib/main.dart` — "wish-added" shows a snackbar while the app is open; "guessing" shows nothing. A tap opens Home on the right tab, closing whatever was open. From a closed app, the splash plays and Home starts on that tab.

**iOS, not done:** push needs an APNs key in Firebase and the push capability in Xcode. The Xcode project also still targets iOS 13, while the Firebase plugins need 15; they already did before this change.

### Verification
`flutter analyze` → no issues found. `flutter build apk --debug` → built; the merged manifest has the label, the defaults and `POST_NOTIFICATIONS`. Not run on a device, no notification sent, no iOS build (needs a Mac). The live Firestore rules aren't in the repo, so access to `devices` is unchecked.

---

## Unlinking keeps everything

Product change: an accidental unlink, or a couple getting back together, should lose nothing.

- `lib/repositories/pairing_repository.dart` — `unlinkMe` only clears `linkedWith` on both sides. `GameResultsRepository.deleteResultsForPartner` and the results dependency it needed are removed.
- `lib/widgets/unlink_dialog.dart` (new) — `confirmUnlink()` shows the dialog (new text: nothing is deleted) and then unlinks. Settings and the pairing panel both use it; the panel's button used to unlink without asking.

This also fixes the case from `docs/assessment.md` §3 where a half-failed unlink deleted the results but left the accounts linked.

### Verification
`flutter analyze` → no issues found. No APK build, no app run/adb/emulator testing.

---

## Guess counts kept by the Worker

The Worker (`worker/giftquest-ai.js`, live, unchanged here) now counts guesses, saves games in progress and creates the results. Leaving the chat no longer resets the count, and the app can't change it. Running out is temporary: new guesses arrive after 24 hours.

- `lib/models/play.dart`, `lib/repositories/plays_repository.dart`, `lib/providers/plays_providers.dart` (new) — read-only access to `users/{guesser}/plays/{ownerUid}_{itemId}`. `myPlaysProvider` is scoped to `currentUidProvider` and uses `quickRetry`. `Play.left` counts a refill that is due as at least `GameConfig.maxGuesses`.
- `lib/services/ai_game_client.dart` — no longer sends history. `guess()` returns `left`, `refillAt`, `guessCount` and `resultId` too. New codes: `no-guesses` (carries `refillAt`), `already-won`, `try-again`.
- `lib/providers/guess_chat_providers.dart` — resumes the saved messages and count, and asks for a greeting only when there are no messages. `left` always comes from the Worker or the saved game.
- **Failed guesses:** the Worker may have saved a guess whose answer never arrived (timeout, dropped connection). After such errors, and after `already-won` and `try-again`, the app re-reads the saved game (up to 4s). If the guess did count, the chat shows the answer or outcome instead of an error, so it isn't sent and paid for twice. Otherwise it is rolled back as before.
- `lib/screens/reveal_screen.dart` — after a loss, a live countdown, then "try again", which restarts the controller and opens the chat.
- `lib/screens/home_screen.dart` — partner rows show the win, "N guesses left" or "new guesses in 5h", and update as time passes. Old results with `won: false` are ignored. My Wishes is unchanged.
- `lib/widgets/periodic_rebuild.dart` (new), `formatTimeLeft()` in `lib/utils/date_format.dart` — for the countdowns.
- Removed: `saveGameResult`, `GameResult.toFirestore`, `Difficulty`, `GameState.alreadyPlayed` and the local guess counting. `getResultForItem` is now `getWin`.

**Unlinking** kept games in progress at this point but still cleared wins; see "Unlinking keeps everything" above.

### Verification
`flutter analyze` → no issues found. No APK build, and neither the Worker nor Firestore was called, so the integration is untested.

---

## UI rules for played wishes

Who may learn what about a played wish. These rules replace earlier decisions, and `docs/giftquest_ui_spec (1).md` is updated to match. No Firestore, Worker or provider data changes.

- **Wisher** (`lib/screens/home_screen.dart`) — "guessed by [partner]" is gone. My Wishes shows only "hidden", "gifted" or locked; a played wish that isn't gifted looks the same as an unplayed one. Rows are given just a gifted flag, not the result.
- **Guesser, after a win** — the reveal screen shows the name, photo and note, plus "mark as gifted". The note is now shown in full instead of its first line only. The partner list shows the real name.
- **Guesser, after a loss** — the reveal screen has no result card or "mark as gifted", only the "it stays a mystery" text. The partner list shows "wish #N" with "out of guesses" instead of the real name.
- **Add/edit form** — the hint caption is now "your partner sees this only if they win", and wraps on narrow screens. The field's placeholder no longer says "only the AI" either.
- **Home colors** — the add button's `+` uses `onSecondary`; the active Home tab uses `secondary`, since the dark `primary` was hard to see on the dark background.

These are display rules only: the guesser's device still downloads the partner's wishes, titles included.

### Verification
`flutter analyze` → no issues found. No APK build, no app run/adb/emulator testing.

---

## AI calls moved to the Cloudflare Worker

The app used to call Groq directly, so the API key was compiled into every APK. It now calls our Worker (`worker/giftquest-ai.js`, already live, unchanged here), which holds the key, reads the wish with the player's own token, builds the prompts and decides who won.

- `lib/config/app_config.dart` — `groqApiKey`/`hasGroqApiKey` removed; `aiWorkerUrl` added (overridable with `--dart-define=AI_WORKER_URL=...`).
- `lib/services/ai_game_client.dart` (new, replaces `groq_api_client.dart`) — `greeting()` and `guess(...)`, which returns the reply and `won`. Sends the Firebase ID token; a 401 refreshes it and retries once. Limits of 8s (greeting) and 35s (guess) cover the whole exchange, token included. Rate limits are reported straight away instead of waiting 30s and retrying. Responses are decoded as UTF-8, and each Worker error code becomes a friendly message in a typed `AiGameException`.
- `lib/providers/guess_chat_providers.dart` — uses the new client and takes the win from `won` instead of looking for `CORRECT_GUESS` in the text. The rollback on failure, local greeting and `ref.mounted` checks are unchanged.
- `lib/screens/guess_chat_screen.dart` — a guess is limited to 300 characters (`GameConfig.maxGuessLength`, the Worker's limit), without a counter.
- Removed because the Worker does it or nothing uses it any more: both prompts, `gift_context_fetcher.dart`, the model names in `game_config.dart`, `currencyLabel()` and `Difficulty.promptText`.

**Key cleanup, not done here:** the local `dart_defines.json` still contains `GROQ_API_KEY`, and the Android Studio run configuration passes that file to the build. APKs built before this change contain the key, so it should be replaced in Groq and in the Worker's secret.

### Verification
`flutter analyze` → no issues found. "groq" no longer appears in `lib/`. No APK build, and the Worker was not called, so the integration is untested.

---

## Groq model replacement

Groq retired both models the app used, so every guess failed with a 404.

- `lib/config/game_config.dart` — `modelGreeting`: `llama-3.1-8b-instant` → `openai/gpt-oss-20b`; `modelGame`: `llama-3.3-70b-versatile` → `openai/gpt-oss-120b`.
- `lib/services/groq_api_client.dart` — the new models reason before answering, and those tokens count towards the output limit. `max_tokens: 300` is now `max_completion_tokens: 1024`, with `reasoning_effort: 'low'` to keep replies quick and `include_reasoning: false` to leave the reasoning out of the response.

### Verification
`flutter analyze` → no issues found. No APK build this time (the developer is building from Android Studio), and no live Groq call was made, so the new models are untested.

---

## Assessment fixes — stale auth, sign-out, failed AI calls, locked wishes, visible errors

Fixes five groups of findings from `docs/assessment.md` (§1, 3, 5, 6). No Firestore schema, pairing-logic or app-ID changes.

**Stale auth**
- `lib/providers/auth_providers.dart` — new `currentUidProvider`, derived from `authStateChangesProvider`, falling back to `FirebaseAuth.currentUser?.uid` until the stream's first event. `myProfileStreamProvider`, `myShareCodeProvider`, `gameResultsForOwnerProvider` and `myOwnGameResultsProvider` watch it.
- Watching the uid isn't enough on its own: Riverpod keeps the previous `.value` while a provider reloads, so user B would briefly see A's profile and share code. `myProfileStreamProvider` and `myShareCodeProvider` are now thin `Provider<AsyncValue<…>>`s over per-uid families, which have no previous user's value to show.
- `giftsStreamProvider` and `userProfileStreamProvider` also watch the uid, because Firestore ends listeners when their account signs out.
- `lib/main.dart` listens to `currentUidProvider` for the app's lifetime; Riverpod pauses providers with no listeners, which would delay the update on the Login screen.

**Sign-out**
- `lib/repositories/auth_repository.dart` — sign-in and sign-out share `_ensureGoogleInitialized()` (a failed init can be retried). Firebase signs out first; Google sign-out is best-effort, with errors logged and a 3s limit, so it can't block navigation to Login.

**Failed AI calls**
- `lib/services/groq_api_client.dart` — throws `GroqApiException` (with a user-safe message) instead of returning error text. The 429 backoff is unchanged for guesses.
- `lib/providers/guess_chat_providers.dart` — `sendGuess` rolls count and messages back on failure and returns the message; the chat shows it in a snackbar and puts the guess back in the input. The greeting gets one 8s attempt with no 429 waits, then a local greeting. `ref.mounted` is checked after every await.

**Permanently locked wishes**
- `lib/screens/add_edit_gift_screen.dart` — "on a set date" now requires a date. Saved, unrevealed manual wishes get a "Reveal now" button (`GiftsRepository.revealNow`); it stays on the form so unsaved edits survive.

**Visible errors**
- Home — both lists, and the partner tab when the profile can't load, show "couldn't load wishes" with retry. The pairing panel no longer appears before the profile has loaded.
- `lib/providers/stream_retry.dart` (new) — caps Riverpod's automatic retry at three quick attempts for these streams. The default retries for over 30s while reporting "loading", which would hide the error state.
- `lib/widgets/wish_unavailable.dart` (new) — chat and reveal show "wish not found", or "couldn't load this wish" with retry when the fetch failed. The controller also publishes the wish and its result together, so reveal no longer shows "so close" while (or if) the result fails to load.
- Add/edit/delete/reveal — failures show a snackbar and always reset the spinner. Writes are given 15s, because Firestore writes never complete while offline. The timeout message says the write may still go through, since Firestore keeps it queued. A failed photo upload is now reported too.

**Add/Edit follow-ups** (`lib/screens/add_edit_gift_screen.dart`)
- The unlock-date picker opens on today when the saved date has passed. It used to trip `showDatePicker`'s `initialDate >= firstDate` assertion.
- Price accepts a decimal comma (`12,5` = 12.5) and rejects non-finite input (`NaN`, `Infinity`), which `double.tryParse` lets through. A comma is always read as the decimal separator, so `1,234` means 1.234.

**Known, not changed:** leaving the chat still resets the guess count, and leaving while the deciding guess is being answered loses that result.

### Verification
`flutter analyze` → no issues found. `flutter build apk --debug` → succeeded on the final code (2026-12-23 22:02), with the same non-fatal `mobile_scanner` Kotlin Gradle Plugin warning as before. No app run/adb/emulator testing, no git operations — per `CLAUDE.md`. Runtime behavior is untested; the manual checklist is in `journal.txt`.

---

## Add/Edit Wish — required Category/Price, currency field

Follow-up to the redesign below: Category/Price/Link were tucked behind a collapsed "more details (optional)" section on Add/Edit Wish. Removed that — all three fields are now always visible. Category and Price are now required, with inline `errorText` validation blocking "save wish" if either is missing/invalid (Link stays optional). Also added a `currency` field to the `Gift` model/Firestore schema and a currency dropdown next to Price (`USD`/`EUR`/`TND`/`GBP`, defaulting to TND — a short curated list, not full ISO-4217).

- `lib/models/gift.dart` — new `currency` field (default `'TND'`), `kCurrencyCodes`, and a `currencyLabel()` helper (`$`/`€`/`£`/`DT`, falls back to the raw code otherwise).
- `lib/repositories/gifts_repository.dart` — `addGift`/`updateGift` both take `currency` now, written alongside `price`.
- `lib/providers/guess_chat_providers.dart` — the AI prompt's price-bucket text and win-reveal text use `currencyLabel(item.currency)` instead of a hardcoded €. The numeric bucket cutoffs themselves are deliberately *not* currency-converted (no FX rates involved) — this is fuzzy hint-shaping for the AI, not an actual price display, so only the symbol changes.
- `lib/screens/add_edit_gift_screen.dart` — dropped `_MoreDetailsSection`; Category, Price+currency, and Link are inline fields now. `_validate()` gates `_save()`.

**Legacy data:** wishes saved before this change have `category: ''` / `price: 0.0`. Making the fields hard-required retroactively would mean opening any old wish to tweak something unrelated immediately throws a blocking validation error. Instead, existing wishes missing this data are pre-filled with a fallback on load — category defaults to the existing "🎁 Something Else" catch-all bucket, price defaults to `"0.00"` (0 was already the app's "no price recorded" sentinel, e.g. in the AI prompt's `price<=0` branch) — so validation passes without forcing the user to invent data, while they're still free to correct it. This only applies to *existing* wishes; a brand-new wish still starts with both fields genuinely blank, so the requirement is real going forward.

### Verification
`flutter analyze` → no issues found. `flutter build apk --debug` → succeeded. No app run/adb/emulator testing, no git commit — per `CLAUDE.md`.

---

## Sunset Pop redesign, part 2 — the 8 screens rebuilt against the new data layer

Finishes the redesign started in "Sunset Pop redesign — theme system + Home/Pairing/AI-chat screens" (below) plus the data-layer rebuild from the prior session (see `journal.txt` for the blow-by-blow). That prior session rewrote the models/repositories/providers (renamed `Gift.note`→`hint`, added `GiftVisibility`/lock state, reworked pairing to a request/accept flow, added guesser-driven `gifted` status, capped guesses at 5) but left every screen still calling the old API surface — none of it compiled. This session rebuilt the screens to match `docs/giftquest_ui_spec.md` + the mockups and closed that gap.

- **`lib/screens/home_screen.dart`** — rewritten from a 2-column grid to a vertical row list. My Wishes rows show one of four states in precedence order: locked (faded, lock icon, "unlocks {date}" or "locked") → hidden (not yet guessed) → guessed by partner → gifted. The partner tab embeds the pairing UI directly (`PairingPanel`) when unpaired — no more pushing a separate route — and shows anonymized "wish #N" rows once paired, revealing the real title once resolved (win or lose). Added empty states and a loading skeleton (3 pulsing placeholder rows) for both tabs, and a small custom 2-item bottom nav bar (Home/Settings) with an underline active-indicator, replacing the old plain `AppBar`.
- **`lib/screens/add_edit_gift_screen.dart`** — reordered to the mockup's layout: a rectangular dashed-border photo picker (new `DashedPhotoBox` widget, since `StickerAvatar` is circular), TITLE, "HINT FOR THE AI" (renamed from the old free-text "note" field), a GUESSABLE dropdown driving `GiftVisibility` (with an inline date picker for the "on a set date" option), then save/delete. Category/price/link — used by the existing AI-context logic but absent from the mockup — moved into a collapsed "more details (optional)" section instead of being dropped.
- **`lib/screens/pairing_screen.dart`** — split into `PairingPanel` (the actual UI, no `Scaffold`, so Home can embed it directly) and a thin `PairingScreen` wrapper for the standalone route (reachable from Settings). Replaced the placeholder QR box with a real one via `qr_flutter`. Added the two states the new request/accept pairing flow actually needs to be usable: an incoming-request card (accept/decline) and a "waiting for {partner} to confirm" row with a cancel action. "Scan QR code" opens the new `lib/screens/qr_scan_screen.dart` (`mobile_scanner`), which pops back with the decoded code string.
- **`lib/screens/guess_chat_screen.dart`** — rewritten: anonymized header label (Home passes down "wish #N"), a "⚡ N/5" pill replacing the old 8-segment progress bar, a static "ask anything — I'll answer, but I won't say it outright" hint pill, and an input row that's just a text field + circular send button (no more separate "I think I know!" button — every message has always been a guess under the hood, so the extra button was cosmetic). Removed the old in-chat game-over banner entirely: on the guess controller's `gameState` flipping to `won`/`lost` (via `ref.listen`), the screen now does a `pushReplacement` to the new Reveal screen instead.
- **`lib/screens/reveal_screen.dart`** (new) — win/lose outcome screen. Takes just the `(itemId, itemOwnerId)` args and re-derives everything by watching the same `guessChatControllerProvider` family instance, rather than being handed a snapshot of fields — this means it transparently supports both how it gets reached: `pushReplacement` from an in-progress chat (same live controller), or a direct push from Home's "already resolved" partner row (a fresh controller instance whose existing-result branch reconstructs identical state). Radial gradient tint, tinted outcome icon (solid border for a win, dashed for a loss), result card with the gift thumbnail/title/hint. Win path has a "mark as gifted" action (guesser-driven, per the "gifted" model field) that becomes a static confirmation once used; loss path has no primary action at all — brag/share was explicitly ruled out earlier so nothing was added in its place.
- **`lib/screens/settings_screen.dart`** (new) — dense bordered-row list per the design system's "bordered rows, not cards" convention: account (read-only), notification-preferences/privacy (visual stubs — no backing infra exists), link/unlink partner (confirm dialog before unlinking), log out.
- **`lib/widgets/sticker.dart`** — added `DashedPhotoBox` and `StickerOutcomeIcon`, both backed by a small private dashed-rounded-rect `CustomPainter` (no new package pulled in for this).
- **`lib/utils/date_format.dart`** (new) — a single `formatShortDate()` helper ("24 Dec") since the app doesn't otherwise need `intl`.

Login/signup screens and the other existing widgets (`pill_toggle`, `auth_hero`, `google_sign_in_button`) needed no changes — already matched the established style.

### Verification
`flutter analyze` → no issues found. `flutter build apk --debug` succeeded, confirming `mobile_scanner`/`qr_flutter`'s native Android wiring actually compiles (one non-fatal Gradle deprecation warning about `mobile_scanner` applying its own Kotlin Gradle Plugin — upstream, not actionable here). Per `CLAUDE.md`, the app itself was not run and no adb/device/emulator testing was attempted — that's the user's own next step.

---

## App icon — exact match to the Kotlin app (Android), not a recreation

The previous approach (`flutter_launcher_icons` rasterizing `icon_flat_purple_bold.png`/`icon_foreground_white_bold.png` into per-density PNGs) was a *recreation* of the Kotlin icon from flat art, which introduced fidelity drift versus the original vector. Replaced that with a direct, byte-for-byte copy of the Kotlin app's actual source for the Android adaptive icon.

- **Source confirmed:** `../GiftQuest` (sibling of this project) → `app/src/main/res/drawable/ic_launcher_foreground.xml`. Copied with `cp` (not re-typed/re-derived) to `android/app/src/main/res/drawable/ic_launcher_foreground.xml`; verified identical with `cksum` on both files (same checksum, same byte count — 1542 bytes). No `-v24`-style density variant existed in the Kotlin project to mirror (vector drawables are density-independent by nature, so there's only ever the one `drawable/` copy).
- **Background wiring:** the Kotlin project's `mipmap-anydpi-v26/ic_launcher.xml` wires `<background android:drawable="@color/ic_launcher_background"/>` + `<foreground android:drawable="@drawable/ic_launcher_foreground"/>`, with the color itself defined in `values/ic_launcher_background.xml` as `#3B82F6` (blue — the Kotlin app's own original color, unrelated to this project's purple). Replicated that exact two-element wiring in `android/app/src/main/res/mipmap-anydpi-v26/launcher_icon.xml` (kept the Flutter project's existing `launcher_icon` resource name rather than renaming to `ic_launcher`, since `AndroidManifest.xml` already points `android:icon` at `@mipmap/launcher_icon` and nothing required changing that), with the color value overridden to `#4F378B` (purple) per this project's palette — `values/colors.xml` already had that exact value from the prior icon task, so no change was needed there. Every other structural detail (background/foreground element structure, no inset, direct drawable references) now matches Kotlin's original file.
- **What flutter_launcher_icons had added that Kotlin's original doesn't have:** a `<foreground><inset android:inset="16%">…</inset></foreground>` wrapper. Removed it — the Kotlin vector's own path coordinates (drawn inside a 256×256 viewport, roughly x∈[32,224]) already bake in the correct visual padding for an adaptive icon; wrapping it in another 16% inset would double-pad it and shrink the mark further than the original.
- **Removed the rasterized foregrounds** (`drawable-{m,h,x,xx,xxx}hdpi/ic_launcher_foreground.png`) that `flutter_launcher_icons` had generated. This wasn't just cleanup: Android's resource resolution prefers a density-specific PNG over a density-independent vector XML of the same name, so leaving those PNGs in place would have silently shadowed the new verbatim vector on every real device.
- **`flutter_launcher_icons` is now iOS-only** (`android: false` in `pubspec.yaml`) — iOS can't consume Android's vector-drawable format and still needs a flat PNG, so it keeps using `icon_flat_purple_bold.png` exactly as before (already generated in the prior task; untouched here). Disabling `android` in the config isn't just narrowing scope for this change — it prevents a future `dart run flutter_launcher_icons` from regenerating and clobbering the hand-wired Android setup above back into rasterized PNGs.
- **Deliberately out of scope:** the legacy flat launcher icon for pre-Android-8 devices (`mipmap-{density}/launcher_icon.png`, used when adaptive icons aren't supported at all) is still the `flutter_launcher_icons`-rasterized version from the prior task. The Kotlin app's own equivalent fallback (`mipmap-{density}/ic_launcher.webp`) is *also* a flat raster composite, not a vector — there's no vector source to copy for that tier, and regenerating it here would mean rendering the vector to a PNG myself, i.e. exactly the kind of recreation this task was about avoiding. Left as-is; API 26+ (which is what "exact match" actually matters for) is unaffected.
- Verified `AndroidManifest.xml` still reads `android:icon="@mipmap/launcher_icon"` (unchanged — nothing required updating it, since the resource name wasn't renamed).

`flutter analyze` → no issues found. No app/device/adb testing, per `CLAUDE.md`.

---

## App icon — bolder variants

Superseded the previous icon setup with bolder-stroke assets provided as a revision.

- New source files: `icon_flat_purple_bold.png` (primary, replaces `icon_flat_purple.png`) and `icon_foreground_white_bold.png` (adaptive foreground, replaces `icon_foreground_white.png`). `flutter_launcher_icons` in `pubspec.yaml` now points at both; re-ran `dart run flutter_launcher_icons`, which regenerated the Android mipmaps/adaptive XML (`colors.xml` still `#4F378B`, unchanged) and the iOS `AppIcon.appiconset`.
- `assets/icon/alternate/` (the unwired backup) now holds `icon_flat_blue_bold.png` / `icon_foreground_blue_bold.png` instead of the old blue variants — note the meaning flipped: the old blue backup was a white background with a blue mark, the new one is a **blue background with a white mark**. Old alternate files were deleted, not kept alongside, since the new ones supersede rather than complement them.
- Deleted the now-unreferenced `icon_flat_purple.png`, `icon_flat_blue.png` and `icon_foreground_blue.png` from `assets/icon/` (top level) — nothing else in the project referenced them.
- **Deliberately kept** the old (non-bold) `icon_foreground_white.png` on disk — it's still the active `image`/`android_12.image` for `flutter_native_splash`, which is out of scope for this change (the task only asked to update the launcher icon, and explicitly said to leave the splash SVGs alone). Updating the native splash to the bold foreground too would be a one-line follow-up if wanted, but wasn't requested here.
- Splash SVGs (`gift_body_white.svg`/`gift_lid_white.svg`, stroke-width 12) left untouched per the instruction — no visual mismatch was flagged as needing a fix, so none was made.
- `flutter analyze` → no issues found. No app/device/adb testing, per `CLAUDE.md`.

---

## App icon, gift photos + category, splash screen

Three independent pieces of polish on top of the Sunset Pop redesign.

### 1. App icon
- The 8 provided assets (`icon_flat_purple.png`, `icon_flat_blue.png`, `icon_foreground_white.png`, `icon_foreground_blue.png`, `gift_body_white.svg`, `gift_body_blue.svg`, `gift_lid_white.svg`, `gift_lid_blue.svg`) live in `assets/icon/`. `icon_flat_blue.png` / `icon_foreground_blue.png` are additionally copied into `assets/icon/alternate/` as a kept-but-unused backup — that folder isn't declared in `pubspec.yaml`'s `assets:` list (which only covers `assets/icon/` non-recursively), so it's inert as far as the app/build is concerned, just preserved in the repo for a possible future switch.
- Added `flutter_launcher_icons` (dev dependency) with `image_path: assets/icon/icon_flat_purple.png` as the primary/non-adaptive icon, and an adaptive icon (`adaptive_icon_background: "#4F378B"`, `adaptive_icon_foreground: assets/icon/icon_foreground_white.png`) for Android 8+. Ran `dart run flutter_launcher_icons`, which regenerated `android/app/src/main/res/mipmap-*/launcher_icon.png` + the `mipmap-anydpi-v26` adaptive XML, added `colors.xml` (`ic_launcher_background = #4F378B`), updated `AndroidManifest.xml`'s `android:icon` to `@mipmap/launcher_icon`, and overwrote the iOS `AppIcon.appiconset`.
- Also fixed `pubspec.yaml`: `uses-material-design`/`assets` had been pasted under `dependencies.flutter.sdk` (invalid — that block is a special pub dependency pointer, not a place for Flutter config), which would have made the `assets/icon/` declaration silently ineffective. Moved both keys to the real top-level `flutter:` section where they belong.

### 2. Gift photo + category dropdown (`lib/screens/add_edit_gift_screen.dart`)
- `lib/models/gift.dart` gained an optional `photoUrl` field (`fromFirestore`/`toFirestore`/`copyWith` updated); `GiftsRepository.addGift`/`updateGift` gained an optional `photoUrl` param written straight through to Firestore.
- Category is now a `DropdownButtonFormField<String>` over a fixed 12-value list (`kGiftCategories` in the screen file) — emoji prefixes are part of the stored string, not decoration, so old free-text categories that don't match the list just show as "no selection" rather than crashing the dropdown (`DropdownButtonFormField` asserts if `initialValue` doesn't match an item).
- Photo picking reuses the exact `image_picker` → `CloudinaryService` pattern already used for profile photos on sign-up. On save: if the user picked a new photo, it's uploaded first and only overwrites the stored `photoUrl` on a successful upload — a failed/timed-out upload falls back to whatever `photoUrl` the gift already had, so editing a gift's title can never accidentally wipe out its photo.
- Extracted the circular sticker-shadow photo picker that sign-up's screen had as a private `_StickerAvatar` into a shared `StickerAvatar` widget in `lib/widgets/sticker.dart` (now takes an `ImageProvider?` instead of being hardcoded to a local `XFile`, so it works for both a freshly-picked local photo and an already-uploaded network one) and pointed both screens at it instead of duplicating the widget.

### 3. Splash screen
**Step A — native static splash.** Added `flutter_native_splash`, configured with `color: "#4F378B"` and the centered `icon_foreground_white.png` (including the `android_12:` block, since Android 12+'s splash API is a separate code path from the legacy one). Ran `dart run flutter_native_splash:create`, which generated the launch-background drawables/styles for Android and the launch image set for iOS. No extra `FlutterNativeSplash.preserve()`/`.remove()` calls were needed — `main()` already awaits `Firebase.initializeApp()` before `runApp()`, so the native splash naturally stays up through that init work and disappears exactly when the first Flutter frame paints.

**Step B — animated reveal (`lib/screens/splash_screen.dart`).** This is what that first Flutter frame renders. Pure `AnimationController` + `Transform` + `flutter_svg` — no Lottie, no video, no third-party animation package, as instructed; this was achievable without reaching for anything heavier, so no fallback-to-static-hold was needed.
- Two `SvgPicture.asset` layers (`gift_body_white.svg` static, `gift_lid_white.svg` animated) stacked on a `#4F378B` background; both SVGs share a 256×256 viewBox and were already authored to overlap correctly when rendered at the same size, so the closed-gift pose needed no manual alignment.
- Timeline on one `AnimationController` (800ms) via a single `Interval(0.25, 1.0, curve: Curves.easeOutBack)`: holds flat for the first 200ms, then the lid animates `Transform.translate` (0 → −50px) + `Transform.rotate` (0 → −10°) over the remaining 600ms. On completion, a 150ms hold, then a second 200ms `AnimationController` drives a `FadeTransition` (opacity 1→0) over a `Stack` that has the real start screen (`AuthGate`) already built underneath, revealing it. Total runtime ≈1.15s, under the 1.5s budget.
- Wired in as `MaterialApp.home: SplashScreen(child: AuthGate())` in `main.dart` — `SplashScreen` is a generic `{child}` wrapper, not hardcoded to any particular start screen.

### Verification
`flutter analyze` → no issues found. Per `CLAUDE.md`'s testing boundary, the app was not run and no adb/device/emulator testing was attempted.

---

## Sunset Pop redesign — theme system + Home/Pairing/AI-chat screens

Restyled the app to the "Sunset Pop" visual direction and, per the go-ahead to build real functionality rather than mockups, implemented the three screens that were previously missing: Home (gift grid), Pairing, and the AI Guessing Chat.

### Concurrent-session note
Partway through this task another Claude Code session was found to be working the same request against the same working tree (evidenced by duplicate file writes to `lib/theme.dart` / `lib/widgets/sticker.dart` and duplicate entries in the shared task list). The user closed that session and had this one take over and consolidate. The surviving foundation (`lib/theme.dart` with `buildAppTheme()`, `lib/widgets/sticker.dart`, `lib/widgets/auth_hero.dart`, the restyled `login_screen.dart`/`signup_screen.dart`, and the `*_providers.dart` split) is from that session; everything from Home onward is this session's.

### Theme system
- `lib/theme.dart` — `buildAppTheme()` builds a single dark `ThemeData`/`ColorScheme` from the design tokens (surface `#1C1B1F`, primary `#4F378B`, secondary `#D0BCFF`), plus a `StickerTheme` `ThemeExtension` (border color/width, shadow color/offset, corner radius) so the sticker-shadow look is themed centrally instead of hardcoded per widget. Typography mixes two `google_fonts` families: Fredoka for display/headline/titleLarge slots, Schibsted Grotesk for everything else (labels, body, buttons).
- Screens pull colors via `Theme.of(context).colorScheme` / `.textTheme` — no hardcoded hex values in screen code.

### Reusable components
- `lib/widgets/sticker.dart` — `StickerCard` (bordered panel + hard-edged `BoxShadow` with `blurRadius: 0`, reading the `StickerTheme` extension) and `StickerButton` (pill/rounded button, same treatment, `primary`/`secondary`/`outline` variants, `isLoading` state).
- `lib/widgets/auth_hero.dart` — the purple hero panel with the Fredoka "GiftQuest" wordmark, shared by Login and Sign Up.
- `lib/widgets/pill_toggle.dart` — segmented pill toggle (filled purple = active) used for Home's "My Wishes" / partner switch.
- `lib/widgets/google_sign_in_button.dart` — now a thin wrapper around `StickerButton` (outline variant) instead of a bespoke button.

### Screens restyled (logic/providers/navigation unchanged)
- **Login / Sign Up** — hero panel, pill inputs (via the global `InputDecorationTheme`), `StickerButton` CTAs, Google button below, light-purple text links. No changes to `LoginController`/`SignUpController` or navigation flow.

### Screens built new (Home, Pairing, AI chat didn't exist before this task — only auth screens did)
These are real, Firestore/Groq-wired screens, not visual mockups, per the decision to build full functionality now rather than restyle-only:

- **`lib/screens/home_screen.dart`** — AppBar with wordmark + tappable avatar (opens a sheet: manage pairing / sign out). `PillToggle` between "My Wishes" and the partner's name. My Wishes is a grid of real gift cards (tap to edit via `AddEditGiftScreen`, FAB to add). The partner tab shows anonymized "Mystery Gift" cards with a segmented progress bar and a status label, or a "not linked" empty state pointing at Pairing.
- **`lib/screens/add_edit_gift_screen.dart`** — minimal form (title/category/price/link/note) wired to the existing `GiftsRepository.addGift`/`updateGift`/`deleteGift`. Not in the original design brief's screen list, but Home can't be functional without a way to populate/edit gifts, so it was added as the minimum viable support screen.
- **`lib/screens/pairing_screen.dart`** — "Link with your partner" heading, `StickerCard` "YOUR CODE" panel (via `PairingRepository.ensureMyShareCode`), a **placeholder** QR box (see Deviations), pill code input + Connect (`PairingRepository.linkWithPartnerCode`), and an Unlink action + linked-partner card once paired.
- **`lib/screens/guess_chat_screen.dart`** — header with a segmented guess-count indicator, dark AI bubbles / purple right-aligned user bubbles, bottom input + "I think I know!" `StickerButton` as the single submit action (see Deviations), game-over banner on win/give-up.

### New data layer for the above
- `lib/providers/gifts_providers.dart`, `pairing_providers.dart`, `user_providers.dart` — thin `Provider`/`StreamProvider` wrappers around the existing repositories (`GiftsRepository`, `PairingRepository`, `GameResultsRepository`), plus a `PairingController` (`Notifier`) for the link/unlink actions' loading+error state.
- `lib/providers/guess_chat_providers.dart` — `GuessChatController`, a `NotifierProvider.autoDispose.family<GuessChatController, GuessChatState, GuessChatArgs>` keyed by `(itemId, itemOwnerId)` so each chat screen instance gets isolated, disposable state (mirrors the Kotlin ViewModel's per-screen lifecycle). Ports `GuessChatViewModel`'s greeting → guess loop → save-result flow faithfully, including the exact system prompts and price-bucketing logic.
- `lib/services/groq_api_client.dart` — ports `GroqApiClient` (OpenAI-compatible chat completions against `api.groq.com`), including the 429 → 30s backoff → retry(×2) behavior.
- `lib/services/gift_context_fetcher.dart` — ports `GiftContextFetcher` (fetches the gift's product link, regex-extracts `og:title`/`og:description`, silently no-ops on failure).
- `lib/repositories/game_results_repository.dart` — extended with `getResultForItem` and `streamResults` (read queries needed to know "already guessed" state and to badge the Home grid); the existing `saveGameResult` write path was left as-is.
- `lib/models/chat_message.dart` — `GameState` gained an `alreadyPlayed` value (Kotlin has this; the existing Dart enum didn't).
- `lib/config/game_config.dart` — Groq model IDs (`llama-3.1-8b-instant` for the greeting, `llama-3.3-70b-versatile` for the game), mirroring Kotlin's `GameConfig`.
- `lib/config/app_config.dart` — added `groqApiKey`. **Unlike** `CLOUDINARY_CLOUD`/`CLOUDINARY_PRESET`/`WEB_CLIENT_ID`, this has **no baked-in default** — it's a real bearer secret, not a public identifier, so it must be supplied via `--dart-define=GROQ_API_KEY=...` at build time. `GroqApiClient` degrades gracefully (returns an in-chat message, doesn't crash) when it's absent.

### Deliberate deviations from the Kotlin app / design brief
- **QR code is a static placeholder** (bordered box + icon), not a real generated code — no `qr_flutter`/zxing-equivalent dependency was added. Scanning (camera) was also not ported.
- **No push notifications.** The Kotlin app pings the partner via FCM on new items / guesses / correct guesses (`NotificationService`); not ported — out of scope for a UI redesign task.
- **No drag-to-reorder** on My Wishes (Kotlin uses a `reorderable` Compose library); `GiftsRepository.reorder` exists but nothing calls it yet.
- **AI difficulty is fixed at `Difficulty.medium`**, defined locally (`lib/models/chat_message.dart`), rather than pulled from Firestore remote config the way current Kotlin does (`RemoteConfigRepository`/`aiConfig`) — that remote-config layer wasn't ported to keep this change UI-scoped.
- **Chat history isn't persisted**, only the final `GameResult` (guessCount/won/difficulty) — this matches the existing Dart model's own doc comment ("In-memory only during a guessing game — never written to Firestore"), which predates this session, even though current Kotlin now also stores `itemSnapshot`/`messages`. Kept the simpler existing Flutter schema rather than widening it.
- **Hint-progress bar is `guessCount`-based, not a real "N of 8 hints" counter** — the backend has no persisted hint counter (Kotlin doesn't either, mid-game state is never written to Firestore), so both the Home grid badge and the chat header show `min(guessCount, 8)` filled segments as a proxy.
- **"I think I know!" is the only submit action** in chat (no separate "ask a question" vs "guess" distinction) — the underlying Groq call has always treated every message uniformly and let the model infer correctness, so a second button would've been cosmetic without matching backend semantics.
- Home's account menu (avatar tap) is a simple bottom sheet (pairing / sign out), not the Kotlin app's full `ModalNavigationDrawer` with tutorial overlay, FCM token registration, etc.

### Firebase project change
Registered the debug keystore's SHA-1 with the Flutter app's Firebase Android client (`gift-guess-app` project) via `firebase apps:android:sha:create`, then re-pulled `google-services.json` — needed for Google Sign-In to get a valid OAuth Android client for `com.abdennour.giftquest_flutter` (previously only had a web client entry). This was done in the earlier auth-flow session; noted here since it's what makes the Google button on the restyled Login/Sign Up actually work.

### Verification
`flutter analyze` → no issues found. Per explicit instruction for this task, the app was **not** run/deployed/tested on a device or emulator — that's out of scope here and handled separately.

---

## Auth flow (Login + Sign Up)

Built the email/password + Google Sign-In auth flow as a faithful port of the Kotlin app's `LoginScreen`/`SignUpScreen`/`LoginViewModel`/`SignUpViewModel`.

### What was built
- `lib/repositories/auth_repository.dart` — wraps `firebase_auth` (sign in/up, sign out, password reset) and `google_sign_in` (v7 API: `GoogleSignIn.instance.initialize(serverClientId: ...)` once, then `authenticate()` → `GoogleAuthProvider.credential(idToken: ...)` → `signInWithCredential`).
- `lib/repositories/user_repository.dart` — `saveUser(UserProfile)` → `users/{uid}`.
- `lib/services/cloudinary_service.dart` — multipart upload to Cloudinary on signup photo pick; returns `null` (never throws) on any failure so signup isn't blocked by a bad upload, matching Kotlin.
- `lib/providers/auth_providers.dart` — `LoginController`/`SignUpController` (`Notifier<AuthFormState>`) mirroring `LoginViewModel`/`SignUpViewModel`'s loading/error state shape. Google sign-in profile creation for brand-new users is fire-and-forget (matches Kotlin: navigation doesn't wait on the Firestore write), but the **email/password** signup path *does* wait for the Cloudinary upload + Firestore write to finish before reporting success, also matching Kotlin.
- `lib/screens/login_screen.dart`, `signup_screen.dart` (now restyled — see above).
- `lib/config/app_config.dart` — `CLOUDINARY_CLOUD`/`CLOUDINARY_PRESET`/`WEB_CLIENT_ID`, `--dart-define`-overridable but defaulted to the real values from the Kotlin project's `local.properties` (these are public identifiers, not secrets, so baking in real defaults is safe and means the app works without extra setup).

### Decisions
- **Forgot Password is actually wired up.** The Kotlin app has `LoginViewModel.reset(email)` but the screen's `onForgotPassword` callback is empty (`{}`) — dead scaffolding. The task asked for it to work, so Login's "Forgot Password?" opens a small dialog and calls `sendPasswordResetEmail`, with a generic confirmation snackbar (doesn't leak whether the email exists, and swallows errors the same way Kotlin's `reset()` does).
- **Navigation is explicit** (`Navigator.push`/`pushAndRemoveUntil`), not a reactive router keyed off `authStateChanges()`. This matters for email signup: Firebase flips to "signed in" the instant `createUserWithEmailAndPassword` succeeds, before the Cloudinary upload/Firestore write finish — a reactive router would navigate to Home too early. `AuthGate` in `main.dart` only picks the *initial* screen once (mirroring the Kotlin NavHost's `startDestination` check), matching Kotlin's `popUpTo(LOGIN){inclusive=true}` semantics via explicit calls instead.
- Facebook Login was confirmed unused/dead scaffolding in the Kotlin app and was not ported.

### Firebase project change
See the SHA-1 registration note above (Sunset Pop section) — done during this phase of the work.

### Verification
Built and ran on a connected Android device (`23117RA68G`) against the live `gift-guess-app` Firebase project: confirmed the Login screen renders per the (pre-redesign) layout, and email signup form fields work via `adb`-driven input. Google Sign-In and end-to-end signup/login against Firestore were not exercised to completion in that pass — the redesign work above superseded the original request before that testing finished.
