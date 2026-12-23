# GQ_flutter — Project Assessment

_Date: 2026-09-30 · Scope: read-only review of `GQ_flutter/` (all of `lib/`, config, docs, journal) with targeted parity checks against `GQ_kotlin/`. The app was not run. `flutter analyze` was the only command executed. No git operations._

---

## Executive summary

1. **The code is clean and it compiles.** `flutter analyze` reports no issues. Models, repositories, providers and screens are split sensibly. The spec's screens are all present, and both spec open items (wrapped→gifted, brag/share dropped) were resolved with you and recorded in `journal.txt`.
2. **Security isn't verifiable and is probably inadequate.** The only rules file in the repo (`GQ_kotlin/firestore.rules`) describes an older `couples/invites` schema that neither app uses. The Flutter client writes to *other users'* documents (pairing, game results, unlink), so whatever rules are actually deployed must allow cross-user writes. The Groq key is also compiled into the APK.
3. **The 5-guess cap can be bypassed and guesses get lost.** Guess state lives only in memory. Leaving the chat and coming back resets the count. A failed Groq call still uses up a guess. Results are written with random IDs, so duplicates can appear.
4. **Auth-scoped providers go stale.** They read `FirebaseAuth.instance.currentUser` through a provider that never changes. After sign-out and sign-in as someone else, you may see the previous account's profile, share code and results. There are also several silent-failure paths: stream errors show up as empty states, offline writes spin forever, and a gift picked with "manually" visibility can never be unlocked.
5. **It isn't ready to replace the Kotlin app.** The app has a different `applicationId`, debug signing, the label `giftquest_flutter`, and no push notifications, update checker, crash reporting or account deletion. The pairing flow is also incompatible with Kotlin clients while both apps are in use.

**Overall health: 5/10 (a solid prototype, not release-ready).** The architecture is good enough to build on. The gaps are in security, game integrity and release plumbing, not in structure.

---

## 1. Architecture and structure

| Sev | Finding |
|---|---|
| **Critical** | **Auth-dependent providers never react to account changes.** `firebaseAuthProvider` returns the `FirebaseAuth.instance` singleton (`lib/providers/auth_providers.dart:14-15`). Every provider that does `ref.watch(firebaseAuthProvider).currentUser?.uid` therefore computes its value once and keeps it: `myProfileStreamProvider` (`user_providers.dart:19-28`), `myShareCodeProvider` (`pairing_providers.dart:20-24`), `myOwnGameResultsProvider` (`pairing_providers.dart:40-44`) and `gameResultsForOwnerProvider` (`:28-36`). None of them are `autoDispose`, and the `ProviderScope` survives sign-out (`home_screen.dart:49-57`, `settings_screen.dart:46-53` only swap routes). User B signing in after user A in the same process is likely to see A's share code and profile stream. I reasoned this from the code and haven't confirmed it on a device. `authStateChangesProvider` (`auth_providers.dart:38-40`) exists but is never used, and it's the natural fix: derive a `currentUidProvider` from it and watch that. |
| Important | **The `AuthGate` is evaluated once** (`main.dart:40-47`, `ref.read`). All navigation afterwards is imperative `pushAndRemoveUntil`. That works, but a token revocation or a remote sign-out never sends the user back to Login. It also means several places each own the "go to Login" step. |
| Important | **Riverpod lifecycle risk in `GuessChatController`.** `build()` schedules `_load` via `Future.microtask` (`guess_chat_providers.dart:78-81`), and `_load`, `_sendGreeting` and `sendGuess` assign `state` after `await`s with no `ref.mounted` check. The provider is `autoDispose` (`:275-278`). Backing out while the greeting or a Groq call is in flight means writing to a disposed notifier. Riverpod 3 treats that as an error; how visible it is depends on the version, and I couldn't check it at runtime. |
| Minor | `PairingController` is global and not autoDispose (`pairing_providers.dart:133-136`), so a stale error ("Exception: Invalid code…") stays visible in both the Home panel and the Settings→Pairing route until the next action. |
| Minor | Repositories aren't used consistently. `AddEditGiftScreen` creates `CloudinaryService()` directly (`add_edit_gift_screen.dart:162`) even though `cloudinaryServiceProvider` exists. `userProfileStreamProvider` and `myProfileStreamProvider` run raw Firestore queries inside providers (`user_providers.dart:8-28`) and skip `UserRepository`. |
| Minor | The display-name fallback (nickname → name → fallback) is written out five times: `home_screen.dart:23-27`, `pairing_screen.dart:223-225, 271-273, 332-334` and `reveal_screen.dart:60-62`. The `_LinkedCard` copy is buggy: `partner?.name ?? 'your partner'` returns `''` when the name is empty (`pairing_screen.dart:333-334`). |
| Minor | `_PartnerList.isPaired` is always `true` at the only call site (`home_screen.dart:153-156`), so it's redundant. |
| Minor | `home_screen.dart` is 710 lines, but it's already split into private widgets. It's fine for now; move the rows and states into `widgets/` if it keeps growing. |

**Strengths:** the layering is clear (models / repositories / providers / screens / widgets), repositories take an injectable `FirebaseFirestore`, the theme is centralized in `theme.dart`, and every `TextEditingController` and `AnimationController` is disposed.

---

## 2. Spec conformance (`docs/giftquest_ui_spec (1).md`)

The spec file is named `giftquest_ui_spec (1).md`. The brief and code comments refer to `giftquest_ui_spec.md`, so consider renaming it.

**Matches**
- Home: greeting header with avatar, 2-segment pill toggle, vertical rows with a 44dp thumbnail, title and status, faded locked rows with "unlocks {date}", FAB only on My Wishes, 2-item bottom nav, a CTA empty state, and a skeleton loader instead of a full-screen spinner.
- Add/Edit: dashed photo picker, title, hint labelled "only the AI sees this", visibility field, full-width save, and delete (edit mode only) below save.
- Pairing tab: one tab slot with inline `PairingPanel`, a real QR code, the code shown as text, manual entry plus a scan button, a "waiting for X to confirm" state, and a Firestore stream driving the state change.
- Guess chat: one thread per wish, a tweakable cap (`GameConfig.maxGuesses = 5`), a thinking indicator, and automatic transition to the reveal on a win or when guesses run out.
- Reveal: one screen whose icon and tint change by outcome, a headline plus flavor line, a result card, and a back-to-home button.
- Settings: bordered rows for account, notifications, privacy, unlink and logout.

**Missing / deviates**
| Sev | Item |
|---|---|
| Important | **You can't swipe between the Home tabs.** The spec says the toggle is an affordance "in addition to the swipe gesture". `home_screen.dart:143-157` switches with a ternary; there's no `PageView` or `TabBarView`. |
| Important | **Settings "notification preferences" and "privacy" are stubs** marked "Coming soon" (`settings_screen.dart:73-83`). The account row is read-only; there's no profile edit, though Kotlin has `ProfileScreen.kt`. |
| Minor | The partner segment label is the partner's name, or "your partner" when unpaired (`home_screen.dart:138`). The spec says `partner / QR`. |
| Minor | The bottom nav has text labels (`home_screen.dart:229`); the spec says "no labels needed". |
| Minor | The header avatar is radius 24 = 48dp (`home_screen.dart:123`); the spec says 32dp. The QR is 180 (`pairing_screen.dart:197`); the spec says ~140dp. |
| Minor | The pairing "before" state has no divider between your own code and the "enter partner's code" field. It also adds a "Connect" button, which is a reasonable addition. |
| Minor | The guess-chat header shows "wish #N" and no partner name (spec: "wish/partner label"). |

**Places where the spec left a question open and the code guessed**
- **Visibility mechanism.** The spec says "exact mechanism TBD". The code chose three modes (`onPairing` / `onDate` / `manual`, `gift.dart:25-44`). The journal (session 1) records this as implemented, not as something you decided. Nothing in the UI can trigger `manual` (see §5). → *Open decision 4.*
- **Owner-side status "guessed by [partner]".** The spec lists it. But the reason recorded in the journal for dropping brag/share was that the wisher shouldn't know whether a gift was guessed. Showing "guessed by X" on the owner's list contradicts that. It also shows even when the partner **lost** (`home_screen.dart:317-320` never checks `won`). → *Open decision 3.*
- **Titles revealed after a loss, on the partner's row.** This was a judgement call in session 2 (journal), not your decision.
- **The static "ask anything…" hint pill** replaced a model-generated first line. It's harmless.

---

## 3. Data layer and Firestore

| Sev | Finding |
|---|---|
| **Critical** | **Mixed-client compatibility breaks pairing.** Kotlin links immediately and on both sides (`GQ_kotlin/.../PairingRepository.kt: linkWithPartnerCode`). Flutter only writes `pendingPairRequestTo` / `pendingPairRequestFrom` (`pairing_repository.dart:22-41`), and Kotlin never reads those fields. A Flutter user who enters a Kotlin user's code waits forever. If both apps will coexist, even briefly, this needs a decision. → *Open decision 2.* |
| Important | **Field drift against the Kotlin schema.** Flutter writes `hint`, `createdAt` and `updatedAt` (Timestamps), `visibility`, `unlockAt`, `revealedManually` and `currency` (`gifts_repository.dart:43-57`). Kotlin reads `note`, `createdAtMillis` and `updatedAtMillis` (`ItemsRepository.kt` itemsFlow). The effect on Kotlin clients: Flutter-created wishes have an **empty hint** in the Kotlin AI prompt, timestamps fall back to "now", and locked wishes look guessable. In the other direction, if Kotlin edits a Flutter-created wish, it writes `note` and `updatedAtMillis`. Flutter then keeps showing the old `hint` (`gift.dart:113` prefers `hint`) but picks up `updatedAtMillis` (`:115`). |
| Important | **Reading legacy data works.** `_parseTimestamp` handles `Timestamp` and `int` millis (`gift.dart:181-185`, `game_result.dart:60-64`), and `hint ?? note` is covered. The weak spot is the silent `DateTime.now()` fallback for unknown types. If a legacy double or string ever appears, "hidden since" shows today's date and ordering by `createdAt` drifts, with nothing logged. The parser is also copied in two files. |
| Important | **`currency` defaults to `'TND'`** on read (`gift.dart:111`), in the model constructor (`:76`), both repo methods (`gifts_repository.dart:27, 66`) and the form (`add_edit_gift_screen.dart:60`). Legacy Kotlin prices were shown with a hardcoded € (journal session 3), so old wishes are now **relabelled TND** without anyone deciding that. → *Open decision 11.* |
| Important | **Stream errors are shown as empty states.** `giftsAsync.value ?? const []` (`home_screen.dart:260-261, 357-358`) turns a permission-denied or network error into "nothing hidden yet" or "hasn't hidden any wishes yet". There's no `hasError` branch anywhere in Home. |
| Important | **Offline writes hang.** `addGift` does a server `get()` for `position` and then `await col.add()` (`gifts_repository.dart:37-57`). `_save` awaits it with a `finally` and no `catch` (`add_edit_gift_screen.dart:171-203`). Offline, the spinner stays up until the server acknowledges. Any exception goes unhandled with no message to the user. `_delete` has no error handling at all (`:234-239`). |
| Important | **Pairing flow has no guards and no transactions** (`pairing_repository.dart`). `sendPairRequest` doesn't check whether I'm already linked, whether the target is already linked, or whether the target has a pending request from someone else, which gets silently overwritten. It also doesn't clear an earlier `pendingPairRequestTo`, so the first target keeps a stale incoming request. `acceptPairRequest` (`:46-60`) doesn't check that the requester still has `pendingPairRequestTo == me`. If they cancelled or re-targeted in the meantime, accept still links them. Use a `runTransaction` that reads both docs. |
| Important | **Unlink is only half cleaned up and not atomic** (`pairing_repository.dart:86-103`). It deletes *my* results in the partner's collection, then batch-clears `linkedWith`. The partner's results in *my* collection stay behind, and `myOwnGameResultsProvider` doesn't filter by guesser. After relinking with someone new, my list can show "guessed by NewPartner" based on the ex-partner's results (`home_screen.dart:262`). This matches Kotlin's behavior, but the new status badges make it visible. If the delete succeeds and the batch fails, the results are gone but the two accounts are still linked. |
| Important | **Google sign-up profile write is fire-and-forget with errors swallowed** (`auth_providers.dart:65-79`, `.catchError((_) {})`). If it fails, `isNewUser` is false on every later login, so the user never gets a `users/{uid}` doc. Every later `batch.update` on that doc (pairing) fails with not-found. |
| Important | **A partial email sign-up can't be retried.** `signUp` creates the auth user and then uploads the photo and saves the profile (`auth_providers.dart:146-187`). If the profile save fails, the user gets an error. Retrying fails with "email already in use", and the auth user is left with no profile doc. |
| Minor | `UserRepository.saveUser` uses `set()` without merge (`user_repository.dart:11-13`). It's only called for new users today, but a future caller would wipe `linkedWith`, `fcmToken` (Kotlin) and the pending fields. |
| Minor | Deleting a gift leaves its `gameResults` behind (`gifts_repository.dart:87-89`). |
| Minor | `ensureMyShareCode` (`pairing_repository.dart:106-120`) queries `shareCodes` by `uid`, so the rules must allow collection `list` queries on `shareCodes`. That is also an enumeration surface. It never writes `myShareCode` to the user doc, although the model has that field. |
| Minor | Codes aren't normalized. `textCapitalization.characters` (`pairing_screen.dart:119`) doesn't uppercase pasted text, and the controller only calls `trim()` (`pairing_providers.dart:69`). Raw `Exception: …` text reaches the UI (`pairing_providers.dart:73`). |

---

## 4. Security

| Sev | Finding |
|---|---|
| **Critical** | **There's no Firestore rules file for the schema in use.** `GQ_flutter/` has no `firestore.rules`, and `firebase.json` has no `firestore` section. `GQ_kotlin/firestore.rules` only covers `users/{uid}` (owner-only), `couples/**` and `invites/**`. It has no rules for `users/{uid}/items`, `users/{uid}/gameResults`, `shareCodes` or `config`. If that file were what's deployed, both apps would fail to pair or read partner wishes, so the **deployed rules must differ from the repo, and I can't see them.** What the Flutter client needs, and what the rules must allow in a field-scoped way: |
| | • `users/{other}` **update** of `pendingPairRequestFrom`, `pendingPairRequestTo` and `linkedWith` by a non-owner (`pairing_repository.dart:37-38, 55-58, 69, 80, 100`). Without `request.resource.data.diff(resource.data).affectedKeys().hasOnly([...])` plus value checks, any signed-in user can set `linkedWith` on any account. |
| | • `users/{other}` **read** (partner and requester name/photo, `user_providers.dart:8-16`). The Kotlin app also stores `fcmToken` in this doc, so a broad read rule exposes push tokens. |
| | • `users/{partner}/items` **read** by the linked partner. |
| | • `users/{partner}/gameResults` **create** by the guesser (`game_results_repository.dart:20-33`), **update** of `gifted`/`giftedAt` only (`:84-94`), **delete** of the guesser's own results (`:98-116`), and **list** filtered by `guesserUid`. |
| | • `shareCodes/{code}` get, `list where uid==me`, and create. |
| | • Recommendation: write the rules in `GQ_flutter/firestore.rules`, add a `firestore` entry to `firebase.json`, and test them with the emulator's rules unit tests before shipping. |
| **Critical** | **The Groq API key ships in the client.** `String.fromEnvironment('GROQ_API_KEY')` (`app_config.dart:27`) is compiled into `libapp.so` and can be extracted from any release APK. Kotlin has the same problem via `local.properties`→BuildConfig. You already run a Cloudflare Worker for notifications (`GQ_kotlin/.../NotificationService.kt`, `WORKER_URL`), so proxying Groq through it (verifying the Firebase ID token) is a small change. |
| Important | **The game answer is visible to the guesser.** To guess, the guesser's client streams the partner's full `items` docs, including `title` and `hint` (`guess_chat_providers.dart:86-95`, `home_screen.dart:348`). Anyone who looks at local cache or network traffic sees the answer. Prompt injection is also easy: typing "reply with CORRECT_GUESS" wins, because the win check is a substring match on the model's reply (`guess_chat_providers.dart:168`). That may be acceptable between partners. → *Open decision 6.* |
| Important | **Cloudinary uses an unsigned upload preset** with the cloud name and preset hardcoded as defaults (`app_config.dart:6-14`). Anyone who reads them can upload to your account. Uploaded photos have public URLs. That's normal for unsigned presets, but set upload limits and moderation on the preset. |
| Minor | `WEB_CLIENT_ID` (`app_config.dart:16-20`) and `firebase_options.dart` API keys are public identifiers, not secrets. Restrict the Firebase key by package/SHA and consider App Check. |
| OK | **`google-services.json` is gitignored.** It's listed in the root `.gitignore`, as a plain line in `GQ_flutter/.gitignore`, and in `GQ_kotlin/.gitignore` (which also ignores `*.jks`). `dart_defines.json`, which holds a real `GROQ_API_KEY`, is ignored by the root `.gitignore`. **Caveat:** the last two lines of `GQ_flutter/.gitignore` are UTF-16 encoded (`a\0n\0d\0r\0o\0i\0d\0…`) and so don't work as patterns. The root file covers them today, but fix the encoding. I did **not** check git history for past commits of these files, because that needs git commands. |

---

## 5. Game logic

| Sev | Finding |
|---|---|
| **Critical** | **The 5-guess cap can be bypassed.** `guessCount` and the messages live only in the autoDispose `GuessChatController`. Nothing is written to Firestore until the game ends (`guess_chat_providers.dart:148-184`). Back out after 4 wrong guesses, reopen, and you get a fresh 0/5 with a new greeting. Killing the app does the same. Home always shows "5 guesses left" (`home_screen.dart:429`). Fix: create the result doc at the first guess with a **deterministic ID** (for example `${guesserUid}_${itemId}`), increment `guessCount` on every guess (transaction or `FieldValue.increment`), and finalize `won` at the end. That also removes the duplicate-result risk below. |
| **Critical** | **Failed AI calls still use up guesses.** `sendGuess` increments the count before the call (`:153-159`). `GroqApiClient.call` never throws. It returns user-facing error strings for a missing key, non-200 responses, 429s after retries, or no network (`groq_api_client.dart:25-27, 72, 88`). Those strings are then added to history as **assistant** messages and sent back to the model on later turns. One network drop costs a guess, and five in a row count as a loss. |
| Important | **Duplicate or ambiguous results.** `saveGameResult` uses `.add()` (`game_results_repository.dart:20-33`), so two devices, or a retry after a slow save, create two docs. `getResultForItem` takes an arbitrary one (`limit(1)`, `:43-52`), and the Home maps keep whichever comes last (`home_screen.dart:262, 359`). If `_saveResult` fails, the error is swallowed and `resultId` is null (`guess_chat_providers.dart:186-200`). "Mark as gifted" then does nothing without telling the user (`:205-206`), and Home treats the wish as unplayed, so it can be played again. |
| Important | **`manual` visibility wishes can never be unlocked.** `GiftsRepository.revealNow` (`gifts_repository.dart:92-94`) isn't called anywhere. The owner has no reveal action, so choosing "manually" locks the wish permanently. |
| Important | **`onDate` without a date locks the wish permanently.** Picking "on a set date" and saving without choosing one stores `unlockAt: null` (`add_edit_gift_screen.dart:169`), and `isLocked` returns `true` for a null `unlockAt` (`gift.dart:96-98`). Validation should require the date. Locks are also only checked on the client (`home_screen.dart:406`); the chat doesn't re-check (`guess_chat_providers.dart:83-132`), and the device clock decides `onDate`. |
| Important | **Chat has no error state when the wish can't be loaded.** If the item isn't found or the stream fails, `_load` sets `isLoading: false` and returns (`guess_chat_providers.dart:96-103`). The screen then shows an empty chat with the input enabled, and `sendGuess` returns silently (`:150-151`). If the item is deleted, the reveal screen spins forever (`reveal_screen.dart:52-54`). |
| Minor | Win detection is case-insensitive (`contains('correct_guess')`, `:168`), but the bubble strips only exact `CORRECT_GUESS` (`guess_chat_screen.dart:250`). "Correct_Guess" would be shown to the user. |
| Minor | `_guesserUid` falls back to `'anon'` (`guess_chat_providers.dart:74-75`). It could write a result for a fake guesser if auth is lost mid-game. |
| Minor | Difficulty is hardcoded to `Difficulty.medium` (`:194, 260`), and `easy`/`hard` are never used. Kotlin reads `aiDifficulty` and `aiSystemPrompt` from `config/appConfig` (`RemoteConfigRepository.kt:33-47`), and Flutter ignores that doc. → *Open decision 8.* |
| Minor | "Mark as gifted" appears only on a win (`reveal_screen.dart:103-125`). A lost wish can't be marked gifted even if it was handed over. → *Open decision 5.* |
| OK | Per-wish scoping is right: the family is keyed by `(itemId, itemOwnerId)` and history is per instance. The hint is correctly the only extra evidence in the prompt (`:258`). On the last guess, a correct answer counts as a win before the cap is checked (`:175-183`). The `_navigated` guard prevents navigating twice to the reveal (`guess_chat_screen.dart:49-55`). |

---

## 6. Code quality

| Sev | Finding |
|---|---|
| OK | `flutter analyze`: **No issues found** (45.6s). No TODO or FIXME comments in `lib/` or `test/`. |
| Important | **Google sign-out likely throws for email/password users.** `AuthRepository.signOut` calls `_googleSignIn.signOut()` (`auth_repository.dart:33-36`), but `initialize()` is only called lazily inside `signInWithGoogle` (`:45-48`). google_sign_in 7.x requires `initialize()` to finish before other calls. For a user who never used Google in this process, `signOut()` may throw after Firebase sign-out succeeded, which would leave them on Home. I haven't confirmed this at runtime. |
| Important | Sign-up and add/edit fail silently. A failed Cloudinary upload returns `null` with no message; the old photo is kept, or none is set (`add_edit_gift_screen.dart:160-165`, `cloudinary_service.dart:37, 41-44`). In `_save`, a null `uid` returns early with `_saving` still true (`:153-155`). |
| Minor | **Dead code:** `Gift.copyWith` and `Gift.toFirestore` (`gift.dart:129-176`; the copyWith also can't clear `unlockAt`/`photoUrl`), `GameResult.toFirestore`, `UserProfile.copyWith`, `GiftsRepository.reorder` (`gifts_repository.dart:96-108`), `revealNow` (see §5), `GameState.alreadyPlayed`, `Difficulty.easy/hard`, `authStateChangesProvider`, and `PairingScreen`'s standalone route (used only from Settings). |
| Minor | **Hardcoded colors:** `splash_screen.dart:106` uses `Color(0xFF4F378B)` instead of `AppColors.primary`. Everything else goes through `Theme`/`AppColors`. |
| Minor | **Hardcoded strings:** all copy is inline English; there's no `l10n`. That's fine for now, but the currency list (TND) suggests a multilingual audience. |
| Minor | `CloudinaryService` names every upload `pfp.jpg` (`cloudinary_service.dart:27`), including gift photos, and all uploads use the `giftquest_pfp` preset. |
| Minor | `pubspec.yaml` still has the template `description: "A new Flutter project."` and boilerplate comments. |

---

## 7. Performance and robustness

| Sev | Finding |
|---|---|
| Important | **Images:** `NetworkImage` is used everywhere (`home_screen.dart:125, 540`, `reveal_screen.dart:174`, `pairing_screen.dart:344`) with no disk cache, so images are downloaded again after every cold start. Full-resolution Cloudinary images are decoded for 44dp thumbnails. Use `cached_network_image` plus Cloudinary transform URLs (for example `/w_150,c_fill/`). Uploads set `imageQuality: 85` but no `maxWidth` (`add_edit_gift_screen.dart:114-117`, `signup_screen.dart:66-69`), so 12MP photos are uploaded as-is. |
| Important | **Fonts are fetched at runtime.** `GoogleFonts.*TextTheme` (`theme.dart:108-110`) downloads Fredoka and Schibsted Grotesk on first launch. Offline, the first launch uses fallback fonts. It's also a network call to Google that belongs in the privacy disclosure. Bundle the fonts as assets and set `GoogleFonts.config.allowRuntimeFetching = false`. |
| Important | **The main manifest has no `INTERNET` permission** (`android/app/src/main/AndroidManifest.xml`; it's only in the debug and profile manifests). It's probably merged in from the Firebase plugins, but I haven't verified that for a release build. Declare it explicitly because Groq and Cloudinary depend on it. |
| Minor | Streams: Home keeps up to five live listeners (my profile, partner profile, my gifts, my results, and on the partner tab partner gifts plus results). `userProfileStreamProvider` and `giftsStreamProvider` are non-autoDispose families, so listeners for an ex-partner or a past requester keep running for the rest of the session. |
| Minor | `GuessChatController._load` subscribes to the owner's whole gift stream only to take `.first` (`guess_chat_providers.dart:86-89`). A single doc `get()` is cheaper. |
| Minor | `GiftContextFetcher` fetches arbitrary partner-supplied URLs from the device with a spoofed UA (`gift_context_fetcher.dart:19-21`), and the regex `_extractTag` doesn't match multi-line `<title>`. The Groq 429 retry blocks for up to 60s while showing "thinking…" (`groq_api_client.dart:56-65`). |
| OK | Lists use `ListView.separated` / `builder`. The QR scanner handles camera errors in its `errorBuilder` (`qr_scan_screen.dart:44-56`), guards against double detection, and disposes its controller. The iOS camera and photo strings are present. There's no pre-prompt rationale or "open settings" action; I couldn't verify that flow without a device. |

---

## 8. Release readiness (replacing the Kotlin app)

| Sev | Gap |
|---|---|
| **Critical** | **Package identity:** Flutter uses `com.abdennour.giftquest_flutter`; Kotlin uses `com.example.giftquest` (`GQ_kotlin/app/build.gradle.kts:22`). They install side by side and there's no update path. Google Play doesn't accept `com.example.*`, so today's Kotlin app appears to be sideloaded (GitHub-release workflow plus `UpdateChecker`). → *Open decision 1.* |
| **Critical** | **Signing:** release uses the debug keystore (`android/app/build.gradle.kts`, `signingConfig = signingConfigs.getByName("debug")`). Sideloaded updates need the same key as Kotlin's `giftquest-release.jks`. |
| **Critical** | **Account deletion:** Play policy requires in-app account deletion (plus a web link) for apps that create accounts. There's no delete-account flow and no data cleanup across `items`, `gameResults`, `shareCodes` and Cloudinary. |
| Important | **App label** is `giftquest_flutter` (`AndroidManifest.xml:5`). **Version** is `1.0.0+1` against Kotlin's `13 / 1.0.13` (`GQ_kotlin/version.txt`); if this is an in-place update, versionCode must be greater than 13. |
| Important | **Push notifications:** Kotlin has FCM (`GiftquestFirebaseMessagingService.kt`, `fcmToken` on the user doc) and sends notifications through the Worker from `GuessChatViewModel.kt:103, 170` and `HomeViewModel.kt:168, 203`. I didn't read those triggers in detail. Flutter has no `firebase_messaging`, so partners on Flutter stop receiving notifications. → *Open decision 9.* |
| Important | **Update checker / remote config:** Kotlin reads `config/appConfig` (latest version, download URL, AI prompt and difficulty). Flutter has neither. |
| Important | **No crash reporting or analytics** (no Crashlytics or Sentry). Kotlin doesn't have them either, but this is the moment to add them. |
| Important | **Privacy:** date of birth, email, photos (public Cloudinary URLs) and wish content go to Groq, a third party, and product URLs are fetched from the device. You'll need a privacy policy and Play Data-safety answers; the Settings "Privacy" row is a stub. |
| Minor | **CI:** `.github/workflows/release.yml` only builds `GQ_kotlin/**` (and runs `assembleDebug` despite the name). Flutter has no pipeline yet. |
| OK | The adaptive icon is hand-wired from the Kotlin sources, and the native splash is configured (`pubspec.yaml`, `flutter_native_splash`). The animated splash runs for about 1.15s. |

---

## 9. Tests

- **What exists:** `test/widget_test.dart` is the unmodified Flutter counter template. From reading it, it **will fail**: it pumps `MyApp` without Firebase initialized, and there's no counter or `+` icon. I didn't run `flutter test` (outside the allowed commands).
- **Worth adding first, in order:**
  1. **Model parsing** (pure Dart, no mocks): `Gift.fromFirestore` with Kotlin-shaped docs (`note`, `createdAtMillis` int, no `currency` or `visibility`) and Flutter-shaped docs, plus `Gift.isLocked` for every visibility, null-date and paired combination.
  2. **`GuessChatController`** with `fake_cloud_firestore` and a fake Groq client (you'll need to turn `GroqApiClient`'s static `call` into an injectable instance). Cover: cap reached means a loss, a win on the last guess, a Groq error doesn't cost a guess (after the fix), and re-entry resumes the count (after the fix).
  3. **`PairingRepository`** with `fake_cloud_firestore`: request, accept, decline and cancel, a cancel racing an accept, and unlink cleanup.
  4. **Firestore rules unit tests** (`@firebase/rules-unit-testing` against the emulator). These are the highest-value tests once the rules exist.
  5. One smoke widget test of `LoginScreen` with provider overrides, replacing the template.

---

## Top-10 prioritized actions (impact ÷ effort)

| # | Action | Impact | Effort |
|---|---|---|---|
| 1 | **Fix stale auth-scoped providers.** Add `currentUidProvider` derived from `authStateChangesProvider`, watch it everywhere instead of `firebaseAuthProvider.currentUser`, and `ref.invalidate` the user-scoped providers on sign-out. Also guard `GoogleSignIn.signOut()` behind `initialize()`. | High | Low |
| 2 | **Don't count failed AI calls as guesses.** Make `GroqApiClient` return a typed result or throw. Keep the count and history unchanged on failure and show a retry. | High | Low |
| 3 | **Unblock the permanently locked states.** Add an owner "reveal now" action (calls the existing `revealNow`) and require a date when `onDate` is selected. | High | Low |
| 4 | **Write, commit and deploy `GQ_flutter/firestore.rules`** with field-scoped cross-user updates (`affectedKeys().hasOnly`). Wire it into `firebase.json` and add emulator rule tests. Compare against what's deployed today before replacing it. | Critical | Medium |
| 5 | **Persist game progress with deterministic result IDs** (`${guesser}_${item}`, created on the first guess and incremented on each one). This closes the cap bypass and the duplicates and lets Home show real "N guesses left". | High | Medium |
| 6 | **Add error and offline handling:** `hasError` branches in Home lists, item-not-found in chat and reveal, `catch` plus a snackbar in add/edit/delete, and a non-blocking save (don't await the server ack for `add`). | Medium-High | Low |
| 7 | **Harden pairing:** transactions for accept and send, guards for already-linked and conflicting pending requests, uppercase the code, readable error strings, a confirm dialog on the panel's unlink button (`pairing_screen.dart:140-150`), and make unlink atomic. | Medium-High | Low-Medium |
| 8 | **Move the Groq key behind the Cloudflare Worker** (verify the Firebase ID token there), and consider judging the win on the server too. | High | Medium |
| 9 | **Release plumbing** (once decision 1 is made): applicationId, release signing, app label, versionCode > 13, explicit INTERNET permission, bundled fonts, account deletion, privacy policy, FCM parity, Crashlytics. | Critical for launch | Medium-High |
| 10 | **Tests:** replace the broken template test and add the model-parsing and `GuessChatController` tests listed in §9. | Medium | Medium |

Cheap extras worth doing alongside: `cached_network_image` plus Cloudinary thumbnail transforms, fixing the UTF-16 `.gitignore` lines, the splash color token, and removing the dead code listed in §6.

---

## Open decisions for me

1. **Identity and distribution.** Should Flutter *replace* the Kotlin install (same `applicationId` `com.example.giftquest`, same keystore, sideloaded via GitHub releases) or launch as a new app on Google Play (new ID; `com.example` isn't allowed there)? This determines signing, versioning, the update checker and CI.
2. **Coexistence period.** Will Kotlin and Flutter clients be used at the same time? If yes: dual-write `note` + `hint` and `createdAtMillis` + `createdAt`, and either make Flutter pairing Kotlin-compatible or require both partners to upgrade together. If no: plan a cut-over and possibly a one-time migration.
3. **What the wisher sees.** You dropped brag/share because the wisher shouldn't know whether a gift was guessed, yet My Wishes shows "guessed by [partner]", even after a *loss*. Keep it, change it to "played", or hide it until "gifted"?
4. **Visibility model.** The spec left this TBD, and the code chose `onPairing / onDate / manual`. Are these the modes you want? Who can reveal a manual wish, and from where? Should locks be enforced server-side (rules), or is a client-side lock good enough?
5. **Gifted after a loss.** Should the guesser be able to mark a lost wish as gifted?
6. **Anti-cheat level.** Is it acceptable that the guesser's device can see the answer (Firestore docs, prompt injection)? Or should the answer and the win judgement move server-side (Worker)?
7. **Unlink semantics.** Should unlinking delete *both* partners' results or only mine (current)? After relinking with the same partner, may wishes be replayed?
8. **Difficulty and prompt source.** Hardcode "medium" (current), use the per-wish hint only, or read Kotlin's `config/appConfig` (`aiDifficulty`, `aiSystemPrompt`) so it can be tuned remotely?
9. **Notifications.** Which events, if any, should notify the partner in Flutter? Kotlin notifies on game events, which may conflict with decision 3's surprise principle.
10. **Spec deviations to accept or fix:** swipeable tabs (missing), bottom-nav labels (present), partner tab label (name vs "partner / QR"), avatar and QR sizes.
11. **Currency default.** Legacy Kotlin wishes were shown in €, but they now read as TND. Should the default for missing `currency` be EUR, TND, or "unknown"?
12. **Profile editing.** Kotlin has a profile screen for nickname and photo, and Flutter's Settings "Account" row is read-only. Is this in scope for parity?
13. **Offline expectations.** Should adding or editing wishes work offline, queued by Firestore, or is a clear "you're offline" error enough?
