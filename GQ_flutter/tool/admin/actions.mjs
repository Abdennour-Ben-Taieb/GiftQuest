// Buttons that do more than edit one document. Add one here and it shows up.
//
// scope:   'global' (sidebar) or 'account' (inside an account; gets `uid`)
// inputs:  the form shown before running. type: text | password | select | account
// confirm: a warning shown before running. danger: also asks to type DELETE.
//
// run() gets a `change` (see history.mjs). Write only through it, and the
// whole action becomes one step that can be undone.
import { randomInt } from 'node:crypto';
import { FieldValue, Timestamp } from 'firebase-admin/firestore';
import { auth, db } from './firebase.mjs';
import { collections } from './schema.mjs';
import { testAccounts } from './test-accounts.mjs';
import { BadInput, readFields } from './values.mjs';

const user = (uid) => db.collection('users').doc(uid);

const blankProfile = (uid, p) => ({
  uid, name: p.name ?? '', nickname: p.nickname ?? '', email: p.email, photoUrl: null,
  linkedWith: null, myShareCode: null,
  pendingPairRequestTo: null, pendingPairRequestFrom: null,
});

/** Plans the deletion of every document in a collection, and below it. */
async function empty(change, col) {
  let count = 0;
  for (const ref of await col.listDocuments()) {
    for (const sub of await ref.listCollections()) await empty(change, sub);
    if (await change.read(ref)) count += 1;
    await change.delete(ref);
  }
  return count;
}

/** Clears links and pending requests between `uid` and anyone, on both sides. */
async function detach(change, uid) {
  const mirrors = [
    ['linkedWith', 'linkedWith'],
    ['pendingPairRequestTo', 'pendingPairRequestFrom'],
    ['pendingPairRequestFrom', 'pendingPairRequestTo'],
  ];
  for (const [mine, theirs] of mirrors) {
    for (const { ref } of (await db.collection('users').where(theirs, '==', uid).get()).docs) {
      if ((await change.read(ref))?.[theirs] === uid) await change.update(ref, { [theirs]: null });
    }
    if ((await change.read(user(uid)))?.[mine]) await change.update(user(uid), { [mine]: null });
  }
}

async function link(change, a, b) {
  for (const uid of [a, b]) {
    if (!await change.read(user(uid))) throw new BadInput('That account has no profile document.');
    await detach(change, uid);
  }
  await change.update(user(a), { linkedWith: b });
  await change.update(user(b), { linkedWith: a });
}

async function ensureShareCode(change, uid) {
  const mine = await db.collection('shareCodes').where('uid', '==', uid).limit(1).get();
  if (!mine.empty) return;
  const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const code = Array.from({ length: 8 }, () => chars[randomInt(chars.length)]).join('');
  await change.set(db.collection('shareCodes').doc(code), { uid });
}

const checkPassword = (p) => {
  if (!p || p.length < 6) throw new BadInput('The password needs at least 6 characters.');
};

export const actions = {
  createAccount: {
    label: 'New account',
    scope: 'global',
    inputs: [
      { name: 'email', label: 'Email', type: 'text' },
      { name: 'password', label: 'Password (6+ characters)', type: 'password' },
      { name: 'name', label: 'Name', type: 'text' },
      { name: 'nickname', label: 'Nickname', type: 'text' },
    ],
    async run(change, { email, password, name, nickname }) {
      checkPassword(password);
      if (!email?.includes('@')) throw new BadInput('Enter an email address.');
      const address = email.trim().toLowerCase();
      const uid = change.createLogin({ email: address, password });
      await change.set(user(uid), blankProfile(uid, { email: address, name, nickname }));
      change.label = `Created account ${address}`;
      return `Created ${address}`;
    },
  },

  resetTests: {
    label: 'Reset test accounts',
    scope: 'global',
    confirm: 'Erases everything in the two test accounts and rebuilds it. Other accounts keep their data.',
    inputs: [
      { name: 'mode', label: 'Result', type: 'select', options: ['paired', 'unpaired', 'empty'] },
      { name: 'password', label: 'Password (only for new accounts, or to change it)', type: 'password' },
    ],
    async run(change, { mode, password }) {
      if (!['paired', 'unpaired', 'empty'].includes(mode)) throw new BadInput('Pick a result.');
      if (password) checkPassword(password);
      const accounts = [];
      for (const account of testAccounts()) {
        const existing = await auth.getUserByEmail(account.email).catch((e) => {
          if (e.code === 'auth/user-not-found') return null;
          throw e;
        });
        if (!existing && !password) throw new BadInput(`${account.email} doesn't exist yet, so enter a password.`);
        accounts.push({ ...account, existing });
      }
      const uids = [];
      for (const account of accounts) {
        const uid = account.existing?.uid ?? change.createLogin({ email: account.email, password });
        uids.push(uid);
        await detach(change, uid);
        await empty(change, user(uid).collection('items'));
        await empty(change, user(uid).collection('gameResults'));
        await empty(change, user(uid).collection('plays'));
        await change.set(user(uid), blankProfile(uid, account));
        for (const [position, { unlockAt, ...wish }] of (mode === 'empty' ? [] : account.wishes).entries()) {
          await change.set(user(uid).collection('items').doc(), {
            ...readFields(collections.items, wish, { creating: true }),
            unlockAt: unlockAt ? Timestamp.fromDate(unlockAt) : null,
            position,
          });
        }
        await ensureShareCode(change, uid);
      }
      if (mode === 'paired') await link(change, ...uids);
      for (const { existing } of accounts) {
        if (existing && password) await auth.updateUser(existing.uid, { password });
      }
      change.label = `Reset test accounts (${mode})`;
      return `Test accounts are ready (${mode})`;
    },
  },

  removeBirthDates: {
    label: 'Remove birth dates',
    scope: 'global',
    confirm: 'Removes the saved date of birth from every profile. The app no longer uses it.',
    async run(change) {
      let count = 0;
      for (const doc of (await db.collection('users').get()).docs) {
        if (!('dateOfBirth' in doc.data())) continue;
        await change.update(doc.ref, { dateOfBirth: FieldValue.delete() });
        count += 1;
      }
      return count ? `Removed from ${count} profile(s)` : 'No birth dates left';
    },
  },

  pair: {
    label: 'Pair with…',
    scope: 'account',
    confirm: 'Links both accounts straight away and ends any link they have now.',
    inputs: [{ name: 'partner', label: 'Partner', type: 'account' }],
    async run(change, { uid, partner }) {
      if (!partner) throw new BadInput('Pick a partner.');
      if (partner === uid) throw new BadInput("An account can't be paired with itself.");
      await link(change, uid, partner);
      return 'Paired';
    },
  },

  unlink: {
    label: 'Unlink',
    scope: 'account',
    confirm: 'Ends the link and any pending requests, on both sides. Game results are kept.',
    async run(change, { uid }) {
      await detach(change, uid);
      return 'Unlinked';
    },
  },

  clearResults: {
    label: 'Make wishes replayable',
    scope: 'account',
    confirm: "Deletes all game results on this account's wishes and gives the partner fresh guesses.",
    async run(change, { uid }) {
      let count = await empty(change, user(uid).collection('gameResults'));
      const partner = (await change.read(user(uid)))?.linkedWith;
      if (partner) {
        const games = await user(partner).collection('plays').where('ownerUid', '==', uid).get();
        for (const { ref } of games.docs) await change.delete(ref);
        count += games.docs.length;
      }
      return `Cleared ${count} game(s)`;
    },
  },

  setPassword: {
    label: 'Set password',
    scope: 'account',
    confirm: "This can't be undone, because Firebase never shows the old password.",
    inputs: [{ name: 'password', label: 'New password (6+ characters)', type: 'password' }],
    async run(change, { uid, password }) {
      checkPassword(password);
      await auth.updateUser(uid, { password });
      return 'Password changed';
    },
  },

  toggleDisabled: {
    label: 'Block / unblock sign-in',
    scope: 'account',
    confirm: 'Switches whether this account can sign in. Its data stays.',
    async run(change, { uid }) {
      const { disabled } = await auth.getUser(uid);
      await change.setDisabled(uid, !disabled);
      return disabled ? 'Sign-in unblocked' : 'Sign-in blocked';
    },
  },

  deleteAccount: {
    label: 'Delete account',
    scope: 'account',
    danger: true,
    confirm: 'Deletes the login, profile, wishes, results and share codes. Undo brings it all back except the password.',
    async run(change, { uid }) {
      const partner = (await change.read(user(uid)))?.linkedWith;
      if (partner) { // results this account left on its partner's wishes
        const left = await user(partner).collection('gameResults').where('guesserUid', '==', uid).get();
        for (const { ref } of left.docs) await change.delete(ref);
      }
      await detach(change, uid);
      const codes = await db.collection('shareCodes').where('uid', '==', uid).get();
      for (const { ref } of codes.docs) await change.delete(ref);
      for (const col of await user(uid).listCollections()) await empty(change, col);
      await change.delete(user(uid));
      await change.deleteLogin(uid);
      return 'Account deleted';
    },
  },
};
