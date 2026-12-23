# GiftQuest admin panel

Runs on your PC only: `npm install` once, then `npm start` and open http://localhost:4477

It uses the admin key in `~/.giftquest/service-account.json`, which bypasses every
Firestore rule. Never copy that key into the repo, and never host this panel online.

## Growing it with the app
- **New field or collection:** add it to `schema.mjs`. Forms and tables appear by themselves.
- **New button:** add it to `actions.mjs`. Its form and confirmation are built from its description,
  and it can be undone as long as it writes through `change`.
- **Test data:** edit `test-accounts.mjs`.

Restart `npm start` after editing these files.

## History
Every change is a step on the **History** page: undo it, redo it, or roll back to before it.
Steps are kept in `~/.giftquest/steps.jsonl`, which contains user data, so keep it private.

- If the app changed the same document since, undo stops and asks before overwriting it.
- Passwords can't be undone, and a restored login needs a new one ("Set password").
- Only changes made in this panel are recorded.
