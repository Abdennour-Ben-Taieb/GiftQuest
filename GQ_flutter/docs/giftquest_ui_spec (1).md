# GiftQuest UI spec

Handoff doc for implementation in Flutter. Layout and structure only —
apply the Sunset Pop theme tokens (background #1C1B1F, primary purple
#4F378B, light purple #D0BCFF, Fredoka for display text, Schibsted
Grotesk for body, chunky sticker-shadow component style) on top of
this structure.

---

## Home screen

**Purpose:** hub screen, entry point after login/pairing, holds the two
core tabs.

**Layout (top to bottom):**

1. **Header row** — app/user label on the left, avatar or profile icon
   (32dp circle) on the right. Tapping it opens a sheet with
   "Edit profile" (disabled until the profile has loaded) and "Sign out".
2. **Segmented tab control** — two segments, equal width, rounded
   container, active segment has a filled/raised background:
   - `my wishes`
   - `partner / QR` (see "Pairing tab" below for its two states)
   - Also swipeable between the two — the segmented control is a
     visible affordance in addition to the swipe gesture, not a
     replacement for it.
3. **Wish list** — vertical list of cards, each:
   - 44dp square thumbnail (leading, rounded corners)
   - Title line (primary text)
   - Status line (secondary text, smaller) — one of: "hidden",
     "gifted", or the locked label below
   - **Resolved:** the wisher is never shown that a wish was played. A
     win or loss that isn't gifted looks exactly like an unplayed wish:
     "hidden", same icon and color.
   - **Resolved:** locked/not-yet-guessable wishes render faded
     (~50% opacity) with a lock icon and an "unlocks [date]" label,
     rather than being hidden from the list. The tease is intentional —
     it signals more is coming and keeps the list from collapsing to
     empty.
   - **"Gifted" status** (originally "wrapped"): a wish that's been won
     and physically handed over. The guesser sets it with "mark as
     gifted" on the win reveal screen.
4. **Add button** — floating action button, bottom-right, circular,
   `+` icon in `onSecondary` on a `secondary` button. Navigates to Add/Edit Wish screen (add mode).
5. **Bottom nav** — two items only: home (active) and settings.
   Simple icon row, no labels needed at two items. The active item
   (icon, underline, and label where shown) uses `secondary`.

**States to design for:**
- Empty state (no wishes added yet) — headline names the space, one
  line explaining it, CTA to add the first wish. Avoid a bare "nothing
  here yet."
- Partner's-wishes tab before pairing → shows QR linking content
  instead of a wish list (see Pairing tab spec, below)
- Loading state on the first load — simple skeleton/placeholder rows,
  not a full-screen spinner

---

## Add / edit wish screen

**Purpose:** create a new hidden wish, or edit an existing one.

**Layout (top to bottom):**

1. **Header** — back arrow + screen title.
2. **Image picker** — dashed-border placeholder, tap to add a photo
   (Cloudinary upload).
3. **Title field** — single-line text input.
4. **Hint field** — multi-line text area, captioned "your partner sees
   this only if they win": the AI uses it during the game, and the win
   reveal screen shows it. **Resolved:** dedicated hint field, not inferred
   from the title. In the Groq prompt: title = the answer, hint =
   the only evidence the AI is allowed to draw on. Keeps difficulty
   tunable per wish and keeps AI clues from going generic.
5. **Visibility field** — when this wish becomes guessable (on pairing,
   on a set date, manually revealed, etc.) — exact mechanism TBD.
6. **Save button** — primary action, full width.
7. **Delete button** — edit mode only, destructive style, full width,
   below save.

---

## Pairing tab (My Wishes' sibling tab)

**Purpose:** single tab slot that shows different content depending on
pairing state — not two separate screens/routes.

**Before pairing:**
- QR code placeholder (own code, ~140dp square)
- Own user code as text below the QR
- Divider
- Text field: "enter partner's code" (manual fallback)
- Button: "scan QR code" (opens camera)

**After pairing:**
- Renders as a wish list, same card pattern as My Wishes, but showing
  the partner's hidden wishes
- Row titles are anonymous ("wish #N") until the wish is won; a won
  wish shows its real name. Any other wish shows "N guesses left", or
  "new guesses in 5h" when they've run out, never the real name.
- A row with guesses left opens Guess chat scoped to that specific wish.
  A won or used-up row opens the reveal screen.
  - **Resolved:** one thread per wish, not one rolling conversation
    across all of a partner's wishes. Keeps context tight per wish,
    makes the win/lose transition unambiguous, and matches the
    row-tap entry point — a shared thread would leak clues across
    wishes.

**Loading the list:** it comes from the AI Worker, not Firestore, and has
no name, note, photo or price until a wish is won.
- It isn't live. It reloads on pull-to-refresh, when returning to the
  app, on a "new wish" notification, after a win or "mark as gifted",
  and when a date lock passes. Never on a timer.
- The current list stays visible while reloading. If that fails, it
  stays and a snackbar says so. If the first load fails, the usual error
  with "try again" shows.

**Trigger for state change:** pairing confirmation is an external
event (partner completes their side of the scan/code entry), not a
local user action — implies this tile needs a Firestore stream
listener, not simple on-tap navigation.

**Additional state — waiting on partner:** after this user scans/enters
a code but before the partner confirms their side, show a waiting
state ("waiting for [partner] to confirm") rather than leaving the
screen looking unchanged.

**Unlinking:** nothing is deleted, so an accidental unlink or a couple
getting back together loses nothing; wins and guesses come back when
the same two people pair again. Every unlink button first shows a
confirmation: "You'll stop seeing each other's wishes. Nothing is
deleted: your wins and guesses come back if you pair again."

---

## Guess chat with AI screen

**Purpose:** conversational guessing interface for one specific
partner wish.

**Layout (top to bottom):**

1. **Header** — back arrow, wish/partner label, guesses-remaining
   counter ("⚡ N left", top right). **Resolved:** guesses are capped at
   5 per round — the cap is what makes the reveal a real payoff and
   gives the lose state a reason to exist. New guesses arrive 24 hours
   after they run out. The AI Worker keeps the count, not the app.
2. **Message thread** — standard chat bubbles, AI messages
   left-aligned, user messages right-aligned. Scrollable.
3. **Input row** — text field + send button, pinned to bottom.

**States to design for:**
- AI "typing" / thinking indicator
- Correct guess → transitions to Win/Lose reveal
- Guesses exhausted → transitions to Win/Lose reveal (loss)
- Reopened game → the saved messages and count are restored; a greeting
  is only shown when there are no messages yet
- Wish locked by the time it opens → "not unlocked yet", with "go back"

---

## Win / lose reveal screen

**Purpose:** the payoff moment — one screen, two outcome states (win
vs. lose), likely differentiated by icon/color rather than separate
layouts.

**Layout (top to bottom):**

1. **Header** — back arrow only, top left, as in the guess chat. No bar
   behind it: the outcome tint runs to the top of the screen. The arrow
   and the phone's back gesture both return to the Home already open, on
   the tab the user came from (the partner's list). The "wish not found"
   and "couldn't load" states go back the same way. There is no "back to
   home" button.
2. **Outcome icon** — large, centered, swaps per outcome (e.g. success
   icon/color for win, a more subdued icon/color for lose).
3. **Headline** — outcome text ("you got it!" / "so close"), with a
   short line naming how it went (e.g. "guessed in 3" / "out of
   guesses, it stays a mystery").
4. **Result card** — win only: the gift's name, note (the hint) and
   photo. **Resolved:** after a loss the guesser must not learn the
   gift, so there is no card, name, note or photo.
5. **Primary action button** — win only: "mark as gifted", replaced by
   a "marked as gifted" confirmation once used. After a loss, "new
   guesses in 5h 12m" counts down under the mystery text; once it has
   passed, a "try again" button opens the chat.

---

## Login / sign up and Settings screens

**No mockup pass done for these two** — standard, low-risk patterns
(auth form, basic settings list). Build these directly from the flow
doc and Sunset Pop tokens without a separate design mockup:

- **Login / sign up:** email or Google auth, per the onboarding flow.
  Match component styles (buttons, inputs, sticker-shadow) established
  in the six mocked-up screens for consistency.
- **Settings:** simple list — account, notifications switch, privacy,
  unlink partner, logout, and last a red "Delete account". Bordered
  rows per the CDS "dense lists: bordered rows, not rounded-rect cards"
  convention, consistent with the rest of the app.

## Edit profile screen

Opened from the sheet behind Home's profile picture, not from Settings.

1. **Header** — back arrow + "Edit profile".
2. **Photo** — the sign-up avatar; tap to pick a new one, which is
   previewed. "Remove photo" below it, only when there is a photo.
3. **Name and Nickname** — prefilled, both required, 40 characters at
   most. Under Nickname: "This is what your partner sees."
4. **Email** — plain text, not editable.
5. **Save** — enabled once something changed and both names are filled in.

**States:**
- Saving → spinner in the button, no way back, fields locked.
- Success → Home, with "Profile updated."
- Photo upload failed → the names are saved and the old photo stays:
  Home, with "Saved, but the photo didn't upload." If the photo was the
  only change, the screen stays open to try again.
- Failure, or no answer within 15 seconds → the screen stays, with what
  was typed.
- Going back with unsaved changes → "Discard changes?"

## Delete account screen

1. **What happens** — login, profile, wishes, photos, guesses, wins and
   share code are deleted for good; the partner is unlinked and keeps
   their own account; gifts already marked as gifted keep that mark.
2. **Type DELETE** — the buttons stay disabled until it matches exactly.
3. **Confirm identity** — password for email accounts, Google sign-in
   for Google accounts, either one if the account has both.

**States:**
- Running → full-screen progress, no back arrow, back gesture blocked.
- Success → Login, with "Your account has been deleted".
- Failure → the form again, with a friendly message above it. Closing
  the Google dialog shows no message.
- Connection lost, outcome unknown → "Your account may already be
  deleted", with a "Check again" button and no way back.
- Account deleted elsewhere (another phone, or while the app was
  closed) → Login, with "You've been signed out."

## Notifications

The Worker decides when to send one. They never say which wish, or who
won.

| | New wish | Partner is guessing |
|---|---|---|
| Goes to | the guesser | the wisher |
| App open | snackbar | nothing |
| Tap opens Home on | the partner tab | my wishes |

- **Permission:** asked once the user is paired, never at first launch.
  After a refusal, only turning on the Settings switch asks again.
- **Settings switch:** on by default. The subtitle says when Android is
  blocking notifications.
- **Look:** white gift icon on the app's purple, from "GiftQuest".

## Formerly open items, now resolved

1. **"Wrapped" status** — became "gifted", set by the guesser with
   "mark as gifted" after a win.
2. **"Brag to partner" / "share the fail" buttons** — dropped, because
   the wisher must not learn that a wish was played.

## Reference

Full mockups for the six designed screens (Home in its three states,
Add/Edit Wish, Pairing tab in both states, Guess chat, Win/Lose in
both outcomes) are in `GiftQuest_UI_Mockups.pdf`, generated via
Claude Design against this spec, Sunset Pop tokens.
