[README (1).md](https://github.com/user-attachments/files/36851378/README.1.md)
# GiftQuest 🎁

A mobile game for couples. You each add gifts you wish for, and your partner has to guess them by chatting with an AI that gives hints without revealing the answer.

**Status:** in progress. The Flutter app is the current version. The first version, in Kotlin, is kept in this repo.

## How it plays

1. Link with your partner using a code or a QR code.
2. Add your wishes: title, category, price, and an optional link, photo or hint.
3. Your partner sees a mystery gift and chats with the AI to guess it.
4. You get 5 guesses per round. When they run out, new ones come after 24 hours.

## How it works

```
Flutter app ──> Cloudflare Worker ──> Groq (AI)
     │                 │
     │                 └──> Firestore (game state) and push notifications
     ├──> Firebase (login, wishes, profiles)
     └──> Cloudinary (images)
```

The game runs in a [Cloudflare Worker](GQ_flutter/worker/giftquest-ai.js), not in the app:

- **No secrets in the app.** The AI key and the Firebase admin key stay in the Worker.
- **Only real players.** The Worker checks the Firebase login token on every guess.
- **No cheating.** Guesses are counted by the Worker, so changing the app doesn't give you more.
- **No double use.** If two guesses arrive at the same moment, they can't share the same turn.
- **Failed calls are free.** If the AI doesn't answer, you don't lose a guess.

## What's in the repo

| Folder | What it is |
|---|---|
| [`GQ_flutter/lib`](GQ_flutter/lib) | The Flutter app (Riverpod for state) |
| [`GQ_flutter/worker`](GQ_flutter/worker) | The Cloudflare Worker that runs the game |
| [`GQ_flutter/tool/admin`](GQ_flutter/tool/admin) | A local admin panel for the database, with undo |
| [`GQ_kotlin`](GQ_kotlin) | The first version, native Android |
| [`.github/workflows`](.github/workflows) | Builds and releases the Kotlin version |

## Author

Abdennour Ben Taieb, Cloud Computing student at ESPRIT, Tunis.
