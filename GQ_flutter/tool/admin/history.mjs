// Every change goes through here, so every change is a step that can be undone.
//
//   const change = new Change('Edited a wish');
//   await change.update(ref, { price: 5 });   // set / update / delete
//   await change.commit();
//
// A step stores each document before and after. Undoing puts "before" back,
// redoing puts "after" back. If something else (the app, the Firebase Console)
// changed a document since, the step refuses instead of overwriting it.
import { appendFileSync, existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { randomInt, randomUUID } from 'node:crypto';
import { FieldValue } from 'firebase-admin/firestore';
import { auth, db, stateDir } from './firebase.mjs';
import { BadInput, pack, unpack } from './values.mjs';

const MAX_WRITES = 450; // Firestore allows 500 per transaction
const file = join(stateDir, 'steps.jsonl');

export class Conflict extends BadInput {
  constructor(message, canForce) {
    super(message);
    this.canForce = canForce;
  }
}

// ------------------------------------------------------------------ journal

const steps = []; // oldest first
const byId = new Map();

function apply(line) {
  if (line.type === 'step') {
    const step = { ...line, state: 'done' };
    steps.push(step);
    byId.set(step.id, step);
  } else if (byId.has(line.id)) {
    byId.get(line.id).state = line.type; // done | undone | failed
  }
}

if (existsSync(file)) {
  for (const text of readFileSync(file, 'utf8').split('\n')) {
    try {
      if (text) apply(JSON.parse(text));
    } catch {
      console.warn('Skipped a damaged line in steps.jsonl');
    }
  }
}

function write(line) {
  // Starts on a new line, so a half-written line can't swallow this one.
  appendFileSync(file, `\n${JSON.stringify({ ...line, at: new Date().toISOString() })}`);
  apply({ ...line, at: new Date().toISOString() });
}

export const listSteps = (limit = 200) => steps.slice(-limit).reverse();

// One change at a time, so two clicks can't interleave.
let queue = Promise.resolve();
export function oneAtATime(work) {
  const result = queue.then(work);
  queue = result.catch(() => {});
  return result;
}

// ---------------------------------------------------------------- documents

const canonical = (v) => {
  if (Array.isArray(v)) return v.map(canonical);
  if (v === null || typeof v !== 'object') return v;
  return Object.fromEntries(Object.keys(v).sort().map((k) => [k, canonical(v[k])]));
};
const same = (a, b) => JSON.stringify(canonical(a)) === JSON.stringify(canonical(b));
const packed = (snap) => (snap.exists ? pack(snap.data()) : null);

/**
 * Moves documents to `to`, but only those still equal to `from`.
 * Returns the paths that had been changed by something else (nothing is
 * written then, unless `force`).
 */
async function moveDocs(docs, force) {
  const conflicts = [];
  // Look at everything first, so a big step doesn't stop halfway.
  for (const d of docs) {
    const now = packed(await db.doc(d.path).get());
    if (!same(now, d.from) && !same(now, d.to)) conflicts.push(d.path);
  }
  if (conflicts.length && !force) return conflicts;

  for (let i = 0; i < docs.length; i += MAX_WRITES) {
    const part = docs.slice(i, i + MAX_WRITES);
    await db.runTransaction(async (tx) => {
      const snaps = await tx.getAll(...part.map((d) => db.doc(d.path)));
      snaps.forEach((snap, n) => {
        const d = part[n];
        const now = packed(snap);
        if (same(now, d.to)) return;
        if (!force && !same(now, d.from)) throw new Conflict(`${d.path} changed at the same moment. Try again.`, false);
        if (d.to === null) tx.delete(snap.ref);
        else tx.set(snap.ref, unpack(d.to, db));
      });
    });
  }
  return [];
}

// ------------------------------------------------------------------- logins

async function getLogin(uid) {
  try {
    const u = await auth.getUser(uid);
    return { email: u.email ?? null, displayName: u.displayName ?? null, emailVerified: u.emailVerified ?? false, disabled: u.disabled };
  } catch (e) {
    if (e.code === 'auth/user-not-found') return null;
    throw e;
  }
}

/** Returns true when the login had to be recreated, so it has no password. */
async function moveLogin(uid, to, password) {
  const now = await getLogin(uid);
  if (to === null) {
    if (now) await auth.deleteUser(uid);
    return false;
  }
  if (now) {
    if (now.disabled !== to.disabled) await auth.updateUser(uid, { disabled: to.disabled });
    return false;
  }
  const known = Object.fromEntries(Object.entries(to).filter(([, v]) => v !== null));
  await auth.createUser({ uid, ...known, ...(password && { password }) });
  return !password;
}

// ------------------------------------------------------------------ changes

export class Change {
  #docs = new Map(); // path -> { before, after } (packed)
  #logins = new Map(); // uid -> { before, after }
  #passwords = new Map(); // never written to the journal

  constructor(label) {
    this.label = label;
  }

  async #doc(ref) {
    if (!this.#docs.has(ref.path)) {
      const before = packed(await ref.get());
      this.#docs.set(ref.path, { before, after: before });
    }
    return this.#docs.get(ref.path);
  }

  /** The document as it will be after this change, or null. */
  async read(ref) {
    const { after } = await this.#doc(ref);
    return after && unpack(after, db);
  }

  async set(ref, data) {
    (await this.#doc(ref)).after = pack(data);
  }

  async update(ref, data) {
    const current = await this.read(ref);
    if (!current) throw new BadInput(`${ref.path} no longer exists.`);
    for (const [k, v] of Object.entries(data)) {
      if (v instanceof FieldValue) delete current[k]; // only delete() is used
      else current[k] = v;
    }
    await this.set(ref, current);
  }

  async delete(ref) {
    (await this.#doc(ref)).after = null;
  }

  /** Plans a new login and returns its uid. */
  createLogin({ email, password }) {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    const uid = Array.from({ length: 28 }, () => chars[randomInt(chars.length)]).join('');
    this.#logins.set(uid, { before: null, after: { email, displayName: null, emailVerified: false, disabled: false } });
    this.#passwords.set(uid, password);
    return uid;
  }

  async setDisabled(uid, disabled) {
    const before = await getLogin(uid);
    if (!before) throw new BadInput('That account has no login.');
    this.#logins.set(uid, { before, after: { ...before, disabled } });
  }

  async deleteLogin(uid) {
    const before = await getLogin(uid);
    if (before) this.#logins.set(uid, { before, after: null });
  }

  async commit() {
    const docs = [...this.#docs].map(([path, d]) => ({ path, ...d })).filter((d) => !same(d.before, d.after));
    const logins = [...this.#logins].map(([uid, l]) => ({ uid, ...l })).filter((l) => !same(l.before, l.after));
    if (!docs.length && !logins.length) return false;

    const id = randomUUID();
    const created = [];
    write({ type: 'step', id, label: this.label, docs, logins }); // before touching anything
    try {
      for (const l of logins.filter((x) => x.after)) {
        await moveLogin(l.uid, l.after, this.#passwords.get(l.uid));
        if (!l.before) created.push(l.uid);
      }
      const conflicts = await moveDocs(docs.map((d) => ({ path: d.path, from: d.before, to: d.after })), false);
      if (conflicts.length) throw new BadInput('The data changed at the same moment. Try again.');
    } catch (e) {
      if (docs.length <= MAX_WRITES) { // one transaction, so no document was written
        for (const uid of created) await auth.deleteUser(uid).catch(() => {});
        write({ type: 'failed', id });
      }
      throw e;
    }
    for (const l of logins.filter((x) => !x.after)) await moveLogin(l.uid, null);
    return true;
  }
}

// ---------------------------------------------------------------- undo/redo

async function everythingUnder(ref) {
  const found = (await ref.get()).exists ? [ref.path] : [];
  for (const col of await ref.listCollections()) {
    for (const child of await col.listDocuments()) found.push(...await everythingUnder(child));
  }
  return found;
}

async function move(id, direction, force) {
  const step = byId.get(id);
  const undoing = direction === 'undo';
  if (!step || step.state !== (undoing ? 'done' : 'undone')) throw new BadInput(`That step can't be ${undoing ? 'undone' : 'redone'} now.`);
  const [from, to] = undoing ? ['after', 'before'] : ['before', 'after'];

  // Removing a login must not strand data the user added since.
  const inStep = new Set(step.docs.map((d) => d.path));
  for (const l of step.logins.filter((x) => x[to] === null)) {
    const extra = (await everythingUnder(db.collection('users').doc(l.uid))).filter((p) => !inStep.has(p));
    if (extra.length) throw new Conflict(`"${step.label}": the account has new data since then (${extra.length} document(s)). Use "Delete account" instead.`, false);
  }

  let needsPassword = false;
  for (const l of step.logins.filter((x) => x[to])) needsPassword = await moveLogin(l.uid, l[to]) || needsPassword;
  const conflicts = await moveDocs(step.docs.map((d) => ({ path: d.path, from: d[from], to: d[to] })), force);
  if (conflicts.length) {
    throw new Conflict(`"${step.label}": changed since then by the app or a later step: ${conflicts.slice(0, 3).join(', ')}${conflicts.length > 3 ? '…' : ''}`, true);
  }
  for (const l of step.logins.filter((x) => x[to] === null)) await moveLogin(l.uid, null);
  write({ type: undoing ? 'undone' : 'done', id });
  return needsPassword;
}

const passwordNote = (needed) => (needed ? '. A restored login has no password: use "Set password"' : '');

export async function undo(id, force = false) {
  return `Undone${passwordNote(await move(id, 'undo', force))}`;
}

export async function redo(id, force = false) {
  return `Redone${passwordNote(await move(id, 'redo', force))}`;
}

/** Undoes every step from the newest back to `id`, included. */
export async function rollBack(id) {
  const start = steps.findIndex((s) => s.id === id);
  if (start < 0) throw new BadInput('Unknown step.');
  const todo = steps.slice(start).filter((s) => s.state === 'done').reverse();
  let count = 0;
  let needsPassword = false;
  for (const s of todo) {
    try {
      needsPassword = await move(s.id, 'undo', false) || needsPassword;
      count += 1;
    } catch (e) {
      if (!(e instanceof BadInput)) throw e;
      throw new BadInput(`Undid ${count} of ${todo.length} steps, then stopped. ${e.message}`);
    }
  }
  return `Undid ${count} step(s)${passwordNote(needsPassword)}`;
}
