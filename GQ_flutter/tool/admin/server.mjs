import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { Timestamp } from 'firebase-admin/firestore';
import { actions } from './actions.mjs';
import { auth, db, projectId } from './firebase.mjs';
import { Change, Conflict, listSteps, oneAtATime, redo, rollBack, undo } from './history.mjs';
import { collections } from './schema.mjs';
import { BadInput, readFields, toJson, unpack } from './values.mjs';

const PORT = Number(process.env.PORT ?? 4477);
const LIST_LIMIT = 500;

// ---------------------------------------------------------------- database

/** Finds the schema entry for a collection path such as users/abc/items. */
function findCollection(path) {
  const parts = String(path ?? '').split('/');
  if (parts.some((p) => !p || p === '.' || p === '..')) throw new BadInput('Bad path.');
  const entry = Object.values(collections).find((c) => {
    const want = c.path.split('/');
    return want.length === parts.length && want.every((w, i) => w === '*' || w === parts[i]);
  });
  if (!entry) throw new BadInput(`"${path}" isn't in schema.mjs.`);
  return entry;
}

function findDoc(path) {
  const cut = String(path ?? '').lastIndexOf('/');
  const def = findCollection(String(path).slice(0, cut));
  if (!String(path).slice(cut + 1)) throw new BadInput('Bad path.');
  return { def, ref: db.doc(path) };
}

const named = (def, data, id) => `${def.label}: ${data?.title ?? data?.email ?? id}`;
const readable = (doc) => doc && toJson(unpack(doc, db));

const asRow = (d) => ({ id: d.id, path: d.ref.path, data: toJson(d.data()) });

/** Logins and profiles side by side, so a half-created account stands out. */
async function listAccounts() {
  const rows = new Map();
  let pageToken;
  do {
    const page = await auth.listUsers(1000, pageToken);
    for (const u of page.users) {
      rows.set(u.uid, {
        uid: u.uid, email: u.email ?? '', disabled: u.disabled, hasLogin: true, hasProfile: false,
        providers: u.providerData.map((p) => p.providerId), lastSignIn: u.metadata.lastSignInTime ?? null,
      });
    }
    pageToken = page.pageToken;
  } while (pageToken);

  for (const d of (await db.collection('users').get()).docs) {
    const p = d.data();
    rows.set(d.id, {
      uid: d.id, email: p.email ?? '', disabled: false, hasLogin: false, providers: [], lastSignIn: null,
      ...rows.get(d.id),
      hasProfile: true, name: p.name ?? '', nickname: p.nickname ?? '', linkedWith: p.linkedWith ?? null,
    });
  }
  return [...rows.values()].sort((a, b) => a.email.localeCompare(b.email));
}

const routes = {
  'GET /api/meta': async () => ({
    projectId,
    collections: Object.fromEntries(Object.entries(collections).map(([id, c]) => [id, JSON.parse(JSON.stringify(c))])),
    actions: Object.fromEntries(Object.entries(actions).map(([id, { run, ...rest }]) => [id, rest])),
  }),

  'GET /api/accounts': listAccounts,

  'GET /api/doc': async (_, q) => {
    const { ref } = findDoc(q.get('path'));
    const snap = await ref.get();
    return snap.exists ? asRow(snap) : null;
  },

  'GET /api/docs': async (_, q) => {
    const def = findCollection(q.get('path'));
    const { docs } = await db.collection(q.get('path')).limit(LIST_LIMIT).get();
    const rows = docs.map(asRow);
    // Sorted here: orderBy() in the query would hide documents missing the field.
    if (def.orderBy) rows.sort((a, b) => (a.data[def.orderBy] ?? Infinity) - (b.data[def.orderBy] ?? Infinity));
    return { rows, truncated: docs.length === LIST_LIMIT };
  },

  'POST /api/create': async ({ path, id, data }) => {
    const def = findCollection(path);
    if (def.canCreate === false) throw new BadInput(`${def.label} can't be created here.`);
    const col = db.collection(path);
    if (def.customId && (!id || /[/]/.test(id) || id === '.' || id === '..')) throw new BadInput(`${def.customId} is required.`);
    const values = readFields(def, data, { creating: true });
    const problem = def.check?.(values);
    if (problem) throw new BadInput(problem);
    await def.beforeCreate?.(values, col);
    const ref = def.customId ? col.doc(id) : col.doc();
    const change = new Change(`Added ${named(def, values, ref.id)}`);
    if (await change.read(ref)) throw new BadInput(`"${id}" already exists.`);
    await change.set(ref, values);
    await change.commit();
    return { message: 'Created' };
  },

  'POST /api/update': async ({ path, data }) => {
    const { def, ref } = findDoc(path);
    const values = readFields(def, data, { creating: false });
    const snap = await ref.get();
    if (!snap.exists) throw new BadInput('It was deleted in the meantime.');
    if (!Object.keys(values).length) return { message: 'Nothing changed' };
    const problem = def.check?.({ ...snap.data(), ...values });
    if (problem) throw new BadInput(problem);
    if (def.touch) values[def.touch] = Timestamp.now();
    const change = new Change(`Edited ${named(def, snap.data(), ref.id)}`);
    await change.update(ref, values);
    await change.commit();
    return { message: 'Saved' };
  },

  'POST /api/delete': async ({ path }) => {
    const { def, ref } = findDoc(path);
    if (def.canDelete === false) throw new BadInput(`${def.label} can't be deleted here.`);
    const snap = await ref.get();
    const change = new Change(`Deleted ${named(def, snap.data(), ref.id)}`);
    await change.delete(ref);
    await change.commit();
    return { message: 'Deleted' };
  },

  'POST /api/action': async ({ name, uid, inputs }) => {
    if (!Object.hasOwn(actions, name)) throw new BadInput('Unknown action.');
    const action = actions[name];
    if (action.scope === 'account' && (typeof uid !== 'string' || !uid || uid.includes('/'))) throw new BadInput('Pick an account first.');
    const email = uid && (await auth.getUser(uid).catch(() => null))?.email;
    const change = new Change([action.label.replace('…', ''), uid && (email ?? uid)].filter(Boolean).join(': '));
    const message = await action.run(change, { ...inputs, uid });
    await change.commit();
    return { message };
  },

  'GET /api/history': async () => listSteps().map((s) => ({
    id: s.id, at: s.at, label: s.label, state: s.state,
    logins: s.logins.map((l) => ({ email: (l.after ?? l.before).email, before: l.before, after: l.after })),
    docs: s.docs.map((d) => ({ path: d.path, before: readable(d.before), after: readable(d.after) })),
  })),
  'POST /api/undo': async ({ id, force }) => ({ message: await undo(id, force === true) }),
  'POST /api/redo': async ({ id, force }) => ({ message: await redo(id, force === true) }),
  'POST /api/rollback': async ({ id }) => ({ message: await rollBack(id) }),
};

// -------------------------------------------------------------------- http

const FILES = {
  '/': ['index.html', 'text/html'],
  '/app.js': ['app.js', 'text/javascript'],
  '/style.css': ['style.css', 'text/css'],
};

async function readBody(req) {
  let body = '';
  for await (const chunk of req) {
    body += chunk;
    if (body.length > 1_000_000) throw new BadInput('Too much data.');
  }
  try {
    return body ? JSON.parse(body) : {};
  } catch {
    throw new BadInput('Bad request.');
  }
}

const server = createServer(async (req, res) => {
  const send = (status, value) => {
    res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
    res.end(JSON.stringify(value));
  };
  try {
    // Only this page may use the API. A website you visit could otherwise send
    // requests to localhost: the Host check and the custom header stop that.
    if (![`localhost:${PORT}`, `127.0.0.1:${PORT}`].includes(req.headers.host)) return send(403, { error: 'Forbidden' });
    const url = new URL(req.url, 'http://localhost');

    const file = req.method === 'GET' && Object.hasOwn(FILES, url.pathname) && FILES[url.pathname];
    if (file) {
      const content = await readFile(new URL(`./public/${file[0]}`, import.meta.url));
      res.writeHead(200, {
        'Content-Type': `${file[1]}; charset=utf-8`,
        'Cache-Control': 'no-store',
        'Content-Security-Policy': "default-src 'self'; img-src 'self' data:; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
      });
      return res.end(content);
    }

    const key = `${req.method} ${url.pathname}`;
    if (!Object.hasOwn(routes, key)) return send(404, { error: 'Not found' });
    if (req.headers['x-giftquest-admin'] !== '1') return send(403, { error: 'Forbidden' });
    const body = req.method === 'POST' ? await readBody(req) : null;
    const work = () => routes[key](body, url.searchParams);
    send(200, await (req.method === 'POST' ? oneAtATime(work) : work()));
  } catch (e) {
    if (!(e instanceof BadInput)) console.error(e);
    send(e instanceof BadInput ? 400 : 500, { error: e.message, canForce: e instanceof Conflict && e.canForce });
  }
});

server.on('error', (e) => {
  console.error(e.code === 'EADDRINUSE' ? `Port ${PORT} is busy. Is the panel already running?` : e.message);
  process.exit(1);
});
server.listen(PORT, '127.0.0.1', () => console.log(`GiftQuest admin (${projectId}, LIVE data): http://localhost:${PORT}`));
