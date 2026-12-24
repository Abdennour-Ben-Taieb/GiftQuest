// What the panel knows about the database. Add a field or a collection here
// and its table and form appear in the UI.
//
// path:   '*' stands for any id. 'users/*/x' becomes a tab inside an account;
//         a plain 'x' becomes a page in the sidebar.
// fields: type is text | longtext | number | bool | select | time | account.
//         `default` fills new documents, `readOnly` blocks edits in the form.

export const CATEGORIES = [
  '👗 Fashion & Clothing', '👜 Bags & Accessories', '💄 Beauty & Fragrance',
  '🍫 Food & Treats', '📱 Tech & Gadgets', '🏠 Home & Living',
  '🎮 Gaming & Entertainment', '📚 Books & Hobbies', '🏋️ Sports & Fitness',
  '🎟️ Experience', '💳 Gift Card / Money', '🎁 Something Else',
];

const NOW = '$now'; // replaced by the time of creation

export const collections = {
  users: {
    label: 'Profile',
    path: 'users',
    canCreate: false, // use the "New account" action: it also creates the login
    canDelete: false, // use the "Delete account" action: it cleans up everything
    fields: {
      name: { type: 'text' },
      nickname: { type: 'text' },
      email: { type: 'text', readOnly: true },
      dateOfBirth: { type: 'text', label: 'Date of birth (YYYY-MM-DD)' },
      photoUrl: { type: 'text', label: 'Photo URL' },
      linkedWith: { type: 'account', readOnly: true, label: 'Partner' },
      notificationsOn: { type: 'bool', label: 'Notifications on (blank = on)' },
      pendingPairRequestTo: { type: 'account', readOnly: true, label: 'Request sent to' },
      pendingPairRequestFrom: { type: 'account', readOnly: true, label: 'Request from' },
    },
  },

  items: {
    label: 'Wishes',
    path: 'users/*/items',
    columns: ['title', 'category', 'price', 'currency', 'visibility'],
    orderBy: 'position',
    touch: 'updatedAt', // set to now on every edit
    fields: {
      title: { type: 'text', required: true },
      hint: { type: 'longtext', default: '' },
      category: { type: 'select', options: CATEGORIES, default: '🎁 Something Else' },
      price: { type: 'number', default: 0 },
      currency: { type: 'select', options: ['TND', 'EUR', 'USD', 'GBP'], default: 'TND' },
      link: { type: 'text', default: '' },
      visibility: { type: 'select', options: ['onPairing', 'onDate', 'manual'], default: 'onPairing' },
      unlockAt: { type: 'time', label: 'Unlocks at (for onDate)', default: null },
      revealedManually: { type: 'bool', label: 'Revealed (for manual)', default: false },
      photoUrl: { type: 'text', label: 'Photo URL', default: null },
      position: { type: 'number', default: null, label: 'Position (blank = last)' },
      createdAt: { type: 'time', default: NOW, readOnly: true },
      updatedAt: { type: 'time', default: NOW, readOnly: true },
    },
    check(wish) {
      if (wish.visibility === 'onDate' && !wish.unlockAt) return 'An onDate wish needs an unlock date.';
      if (typeof wish.price === 'number' && wish.price < 0) return "The price can't be negative.";
    },
    async beforeCreate(wish, collectionRef) {
      if (wish.position != null) return;
      const last = await collectionRef.orderBy('position', 'desc').limit(1).get();
      wish.position = last.empty ? 0 : Number(last.docs[0].data().position ?? -1) + 1;
    },
  },

  gameResults: {
    label: 'Game results',
    path: 'users/*/gameResults',
    columns: ['itemId', 'guesserUid', 'guessCount', 'won', 'gifted'],
    fields: {
      itemId: { type: 'text', required: true, label: 'Wish id' },
      guesserUid: { type: 'account', required: true, label: 'Guesser' },
      guessCount: { type: 'number', default: 1 },
      won: { type: 'bool', default: true },
      difficulty: { type: 'select', options: ['easy', 'medium', 'hard'], default: 'medium' },
      gifted: { type: 'bool', default: false },
      giftedAt: { type: 'time', default: null },
      playedAt: { type: 'time', default: NOW },
    },
  },

  plays: {
    label: 'Guesses left',
    path: 'users/*/plays', // written by the AI Worker while a game is going on
    canCreate: false,
    columns: ['ownerUid', 'itemId', 'left', 'refillAt', 'total'],
    fields: {
      ownerUid: { type: 'account', readOnly: true, label: 'Wisher' },
      itemId: { type: 'text', readOnly: true, label: 'Wish id' },
      left: { type: 'number', label: 'Guesses left' },
      refillAt: { type: 'time', label: 'Refills at' },
      total: { type: 'number', label: 'Guesses so far' },
      updatedAt: { type: 'time', readOnly: true },
    },
  },

  devices: {
    label: 'Devices',
    path: 'users/*/devices', // one per signed-in phone; the id is its push token
    canCreate: false,
    columns: [],
    fields: { updatedAt: { type: 'time', readOnly: true } },
  },

  notify: {
    label: 'Last notified',
    path: 'users/*/notify', // clear these times to allow a notification again
    canCreate: false,
    columns: ['lastGuessAt', 'lastWishAt'],
    fields: { lastGuessAt: { type: 'time' }, lastWishAt: { type: 'time' } },
  },

  shareCodes: {
    label: 'Share codes',
    path: 'shareCodes',
    columns: ['uid'],
    customId: 'Code',
    fields: { uid: { type: 'account', required: true, label: 'Account' } },
  },

  config: {
    label: 'App config',
    path: 'config',
    columns: [],
    customId: 'Document id',
    fields: {},
  },
};
