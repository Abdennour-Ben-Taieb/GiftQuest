// The whole UI is built from /api/meta (schema.mjs and actions.mjs).
// User data is only ever inserted as text, never as HTML.

const $ = (id) => document.getElementById(id);
let meta;
let accounts = [];

function h(tag, props = {}, ...children) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) {
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (k in el && k !== 'list') el[k] = v;
    else el.setAttribute(k, v);
  }
  el.append(...children.flat().filter((c) => c != null && c !== false));
  return el;
}

async function api(method, path, body) {
  const res = await fetch(path, {
    method,
    headers: { 'x-giftquest-admin': '1', 'Content-Type': 'application/json' },
    body: body && JSON.stringify(body),
  }).catch(() => { throw new Error('The panel server is not running. Start it with: npm start'); });
  const data = await res.json();
  if (!res.ok) throw Object.assign(new Error(data.error), { canForce: data.canForce });
  return data;
}

let toastTimer;
function toast(text) {
  $('toast').textContent = text;
  $('toast').classList.add('on');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => $('toast').classList.remove('on'), 3000);
}

// ------------------------------------------------------------------ values

const accountName = (uid) => {
  const a = accounts.find((x) => x.uid === uid);
  return a ? (a.email || a.name || uid) : uid;
};

function show(value, field) {
  if (value == null || value === '') return '—';
  if (field?.type === 'account') return accountName(value);
  if (value.$time) return new Date(value.$time).toLocaleString();
  if (typeof value === 'boolean') return value ? 'yes' : 'no';
  return typeof value === 'object' ? JSON.stringify(value) : String(value);
}

const toLocalInput = (iso) => {
  const d = new Date(iso);
  return new Date(d - d.getTimezoneOffset() * 60000).toISOString().slice(0, 19);
};

/** An input for a field. read() returns its JSON value. */
function control(field, value) {
  const disabled = Boolean(field.readOnly);
  if (field.type === 'bool') {
    const el = h('input', { type: 'checkbox', checked: value === true, disabled });
    return { el, read: () => el.checked };
  }
  if (field.type === 'select' || field.type === 'account') {
    const options = field.type === 'account'
      ? accounts.map((a) => [a.uid, accountName(a.uid)])
      : field.options.map((o) => [o, o]);
    if (value != null && !options.some(([v]) => v === value)) options.unshift([value, `${value} (unknown)`]);
    const el = h('select', { disabled }, h('option', { value: '' }, '—'), options.map(([v, t]) => h('option', { value: v }, t)));
    el.value = value ?? '';
    return { el, read: () => el.value || null };
  }
  if (field.type === 'time') {
    const el = h('input', { type: 'datetime-local', step: 1, disabled, value: value?.$time ? toLocalInput(value.$time) : '' });
    return { el, read: () => (el.value ? { $time: new Date(el.value).toISOString() } : null) };
  }
  if (field.type === 'number') {
    const el = h('input', { type: 'text', inputMode: 'decimal', disabled, value: value ?? '' });
    return {
      el,
      read() {
        const text = el.value.trim().replace(',', '.');
        if (!text) return null;
        if (!Number.isFinite(Number(text))) throw new Error(`"${el.value}" is not a number.`);
        return Number(text);
      },
    };
  }
  if (field.type === 'longtext') {
    const el = h('textarea', { disabled, value: value ?? '' });
    return { el, read: () => el.value };
  }
  const el = h('input', { type: field.type === 'password' ? 'password' : 'text', autocomplete: field.type === 'password' ? 'new-password' : 'off', disabled, value: value ?? '' });
  return { el, read: () => el.value };
}

// ------------------------------------------------------------------ dialog

/** Opens a form. submit() may throw: the message is shown and the form stays. */
function openForm({ title, note, controls, submitLabel, submitClass = 'main', submit, extra, onError }) {
  const error = h('p', { className: 'error', role: 'alert' });
  const button = h('button', { className: `b ${submitClass}`, type: 'submit' }, submitLabel);
  const run = async (work) => {
    error.textContent = '';
    button.disabled = true;
    try {
      const message = await work();
      $('dialog').close();
      toast(message);
      await render();
    } catch (e) {
      error.textContent = e.message;
      onError?.(e);
    } finally {
      button.disabled = false;
    }
  };
  $('dialog').replaceChildren(
    h('h3', {}, title),
    note && h('p', { className: 'sub' }, note),
    h('form', { onsubmit: (e) => { e.preventDefault(); if (!button.disabled) run(submit); } },
      controls.map(({ label, el }) => h('label', {}, h('span', {}, label), el)),
      error,
      h('div', { className: 'foot' },
        extra && h('button', { className: 'b bad', type: 'button', onclick: extra.onclick }, extra.label),
        h('span', { className: 'grow' }),
        h('button', { className: 'b', type: 'button', onclick: () => $('dialog').close() }, 'Cancel'),
        button)),
  );
  if (!$('dialog').open) $('dialog').showModal();
}

const same = (a, b) => JSON.stringify(a ?? null) === JSON.stringify(b ?? null);

/** Create or edit one document. Fields outside the schema are edited as JSON. */
function editDoc(def, path, row) {
  const data = row?.data ?? {};
  const fields = Object.entries(def.fields).filter(([, f]) => row || !f.readOnly);
  const inputs = fields.map(([name, f]) => {
    const start = row ? data[name] : (f.default === '$now' ? null : f.default);
    const c = control(f, start);
    return { name, field: f, label: f.label ?? name, ...c, initial: f.readOnly ? null : c.read() };
  });
  const known = new Set(Object.keys(def.fields));
  const extraData = Object.fromEntries(Object.entries(data).filter(([k]) => !known.has(k)));
  const extra = h('textarea', { value: JSON.stringify(extraData, null, 2), spellcheck: false });
  const id = !row && def.customId ? h('input', { type: 'text', autocomplete: 'off' }) : null;

  const collect = () => {
    const out = {};
    for (const i of inputs) {
      if (i.field.readOnly) continue;
      const value = i.read();
      if (row) {
        // Send only what was touched, so opening an old document changes nothing.
        if (!same(value, i.initial)) out[i.name] = value;
      } else if (value !== null || i.field.default === null) out[i.name] = value;
    }
    let parsed;
    try { parsed = JSON.parse(extra.value.trim() || '{}'); } catch { throw new Error('"Other fields" is not valid JSON.'); }
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) throw new Error('"Other fields" must be a JSON object.');
    for (const k of Object.keys(parsed)) {
      if (known.has(k)) throw new Error(`"${k}" already has its own box.`);
      if (!same(parsed[k], extraData[k]) || !(k in extraData)) out[k] = parsed[k];
    }
    for (const k of Object.keys(extraData)) if (!(k in parsed)) out[k] = { $delete: true };
    return out;
  };

  openForm({
    title: row ? `Edit: ${show(data.title ?? row.id)}` : `New: ${def.label}`,
    note: row?.path,
    controls: [
      ...(id ? [{ label: def.customId, el: id }] : []),
      ...inputs,
      { label: 'Other fields (JSON)', el: extra },
    ],
    submitLabel: row ? 'Save' : 'Create',
    submit: async () => (row
      ? (await api('POST', '/api/update', { path: row.path, data: collect() })).message
      : (await api('POST', '/api/create', { path, id: id?.value.trim(), data: collect() })).message),
    extra: row && def.canDelete !== false && {
      label: 'Delete',
      onclick: () => openForm({
        title: 'Delete this?',
        note: `${show(data.title ?? row.id)} will be removed from the live database. You can undo this in History.`,
        controls: [],
        submitLabel: 'Delete',
        submitClass: 'bad',
        submit: async () => (await api('POST', '/api/delete', { path: row.path })).message,
      }),
    },
  });
}

function openAction(name, uid) {
  const a = meta.actions[name];
  const inputs = (a.inputs ?? []).map((i) => ({
    ...i, ...control(i.type === 'account' ? { ...i } : i, i.type === 'select' ? i.options[0] : null),
  }));
  const typed = a.danger ? h('input', { type: 'text', autocomplete: 'off' }) : null;
  openForm({
    title: a.label,
    note: [uid && accountName(uid), a.confirm].filter(Boolean).join(': '),
    controls: [...inputs, ...(typed ? [{ label: 'Type DELETE to confirm', el: typed }] : [])],
    submitLabel: a.label.replace('…', ''),
    submitClass: a.danger ? 'bad' : 'main',
    submit: async () => {
      if (typed && typed.value.trim() !== 'DELETE') throw new Error('Type DELETE to confirm.');
      const values = Object.fromEntries(inputs.map((i) => [i.name, i.read()]));
      const { message } = await api('POST', '/api/action', { name, uid, inputs: values });
      if (name === 'deleteAccount') location.hash = '#/accounts';
      return message;
    },
  });
}

// ------------------------------------------------------------------- pages

function table(headers, rows, emptyText) {
  if (!rows.length) return h('p', { className: 'empty' }, emptyText);
  return h('div', { className: 'scroll' }, h('table', {},
    h('thead', {}, h('tr', {}, headers.map((t) => h('th', {}, t)))),
    h('tbody', {}, rows.map(({ cells, open }) => h('tr', { onclick: open },
      cells.map((c, i) => h('td', {}, i === 0 ? h('button', { className: 'row', type: 'button' }, c) : c)))))));
}

function accountsPage() {
  const list = h('div');
  const fill = (text) => {
    const q = text.trim().toLowerCase();
    const found = accounts.filter((a) => [a.email, a.name, a.nickname, a.uid].some((v) => v?.toLowerCase().includes(q)));
    list.replaceChildren(table(['Email', 'Name', 'Partner', 'Last sign-in'], found.map((a) => ({
      open: () => { location.hash = `#/accounts/${encodeURIComponent(a.uid)}/users`; },
      cells: [
        h('span', {}, a.email || a.uid, ...accountTags(a)),
        a.nickname || a.name || '—',
        a.linkedWith ? accountName(a.linkedWith) : '—',
        a.lastSignIn ? new Date(a.lastSignIn).toLocaleDateString() : 'never',
      ],
    })), q ? 'No account matches.' : 'No accounts yet.'));
  };
  fill('');
  return [
    h('h2', {}, 'Accounts'),
    h('p', { className: 'sub' }, `${accounts.length} in total`),
    h('div', { className: 'bar' }, h('input', { className: 'search', type: 'search', placeholder: 'Search email, name or id', ariaLabel: 'Search accounts', oninput: (e) => fill(e.target.value) })),
    list,
  ];
}

const accountTags = (a) => [
  a.disabled && 'blocked', !a.hasLogin && 'no login', !a.hasProfile && 'no profile',
].filter(Boolean).map((t) => h('span', { className: 'tag' }, t));

async function collectionView(def, path) {
  const { rows, truncated } = await api('GET', `/api/docs?path=${encodeURIComponent(path)}`);
  const columns = def.columns ?? Object.keys(def.fields).slice(0, 5);
  const withId = def.customId || !columns.length;
  return [
    h('div', { className: 'bar' },
      h('span', { className: 'sub grow' }, `${rows.length}${truncated ? '+ (only the first ones are shown)' : ''} in total`),
      def.canCreate !== false && h('button', { className: 'b main', type: 'button', onclick: () => editDoc(def, path) }, 'Add')),
    table(
      [...(withId ? [def.customId ?? 'Id'] : []), ...columns.map((c) => def.fields[c].label ?? c)],
      rows.map((r) => ({
        open: () => editDoc(def, path, r),
        cells: [...(withId ? [r.id] : []), ...columns.map((c) => show(r.data[c], def.fields[c]))],
      })),
      'Nothing here yet.',
    ),
  ];
}

async function profileView(def, uid) {
  const row = await api('GET', `/api/doc?path=${encodeURIComponent(`users/${uid}`)}`);
  if (!row) return [h('p', { className: 'empty' }, 'This login has no profile document.')];
  return [
    h('div', { className: 'bar' }, h('span', { className: 'grow' }), h('button', { className: 'b main', type: 'button', onclick: () => editDoc(def, null, row) }, 'Edit')),
    h('div', { className: 'scroll' }, h('table', {}, h('tbody', {}, Object.entries(def.fields).map(([name, f]) => h('tr', {},
      h('th', { scope: 'row' }, f.label ?? name), h('td', {}, show(row.data[name], f))))))),
  ];
}

async function accountPage(uid, tab) {
  const account = accounts.find((a) => a.uid === uid);
  if (!account) return [h('p', { className: 'empty' }, 'That account no longer exists.')];
  const tabs = Object.entries(meta.collections).filter(([id, c]) => id === 'users' || c.path.startsWith('users/*/'));
  const current = tabs.find(([id]) => id === tab) ?? tabs[0];
  const def = current[1];
  return [
    h('h2', {}, account.email || account.name || uid, ...accountTags(account)),
    h('p', { className: 'sub' }, `${uid}${account.linkedWith ? ` · paired with ${accountName(account.linkedWith)}` : ''}`),
    h('div', { className: 'bar' }, Object.entries(meta.actions).filter(([, a]) => a.scope === 'account').map(([name, a]) => (
      h('button', { className: `b ${a.danger ? 'bad' : ''}`, type: 'button', onclick: () => openAction(name, uid) }, a.label)))),
    h('div', { className: 'tabs' }, tabs.map(([id, c]) => h('a', { href: `#/accounts/${encodeURIComponent(uid)}/${id}`, className: id === current[0] ? 'on' : '' }, c.label))),
    ...(current[0] === 'users' ? await profileView(def, uid) : await collectionView(def, def.path.replace('*', uid))),
  ];
}

// ----------------------------------------------------------------- history

function askUndo(step, kind) {
  const verb = kind === 'undo' ? 'Undo' : 'Redo';
  const run = (force) => async () => (await api('POST', `/api/${kind}`, { id: step.id, force })).message;
  openForm({
    title: `${verb} this step?`,
    note: step.label,
    controls: [],
    submitLabel: verb,
    submit: run(false),
    onError: (e) => {
      if (!e.canForce) return;
      openForm({
        title: 'Something changed since',
        note: `${e.message}. ${verb} anyway? The newer version of those documents will be lost.`,
        controls: [],
        submitLabel: `${verb} anyway`,
        submitClass: 'bad',
        submit: run(true),
      });
    },
  });
}

function askRollBack(step, steps) {
  const affected = steps.slice(0, steps.indexOf(step) + 1).filter((s) => s.state === 'done');
  openForm({
    title: 'Roll back to before this step?',
    note: `Undoes ${affected.length} step(s), newest first, including "${step.label}". You can redo them afterwards.`,
    controls: [],
    submitLabel: 'Roll back',
    submit: async () => (await api('POST', '/api/rollback', { id: step.id })).message,
  });
}

function differences({ before, after }) {
  if (!before) return ['added'];
  if (!after) return ['deleted'];
  return [...new Set([...Object.keys(before), ...Object.keys(after)])]
    .filter((k) => !same(before[k], after[k]))
    .map((k) => `${k}: ${show(before[k])} → ${show(after[k])}`);
}

async function historyPage() {
  const steps = await api('GET', '/api/history');
  const STATE = { undone: 'undone', failed: 'failed, nothing changed' };
  return [
    h('h2', {}, 'History'),
    h('p', { className: 'sub' }, 'Changes made in this panel, newest first. Changes made by the app are not listed.'),
    steps.length ? h('ol', { className: 'steps' }, steps.map((s) => h('li', { className: s.state },
      h('div', { className: 'bar' },
        h('div', { className: 'grow' }, h('strong', {}, s.label), STATE[s.state] && h('span', { className: 'tag' }, STATE[s.state]),
          h('p', { className: 'sub' }, new Date(s.at).toLocaleString())),
        s.state === 'done' && h('button', { className: 'b', type: 'button', onclick: () => askUndo(s, 'undo') }, 'Undo'),
        s.state === 'undone' && h('button', { className: 'b', type: 'button', onclick: () => askUndo(s, 'redo') }, 'Redo'),
        s.state === 'done' && h('button', { className: 'b', type: 'button', onclick: () => askRollBack(s, steps) }, 'Roll back to before this')),
      h('details', {}, h('summary', {}, `${s.docs.length + s.logins.length} change(s)`),
        h('ul', {},
          s.logins.map((l) => h('li', {}, `Login ${l.email}: ${!l.before ? 'added' : !l.after ? 'deleted' : l.after.disabled ? 'blocked' : 'unblocked'}`)),
          s.docs.map((d) => h('li', {}, d.path, h('ul', {}, differences(d).map((t) => h('li', {}, t)))))))))) : h('p', { className: 'empty' }, 'No changes yet.'),
  ];
}

function drawNav(page) {
  const top = Object.entries(meta.collections).filter(([id, c]) => id !== 'users' && !c.path.includes('/'));
  const link = (id, label) => h('a', { href: `#/${id}`, className: page === id ? 'on' : '' }, label);
  $('nav').replaceChildren(
    h('h1', {}, 'GiftQuest'),
    h('p', { className: 'live' }, `LIVE data: ${meta.projectId}`),
    link('accounts', 'Accounts'),
    ...top.map(([id, c]) => link(id, c.label)),
    link('history', 'History'),
    h('hr'),
    ...Object.entries(meta.actions).filter(([, a]) => a.scope === 'global').map(([name, a]) => h('button', { type: 'button', onclick: () => openAction(name) }, a.label)),
  );
}

let latest = 0;
async function render() {
  const mine = ++latest;
  const [page = 'accounts', id, tab] = location.hash.replace(/^#\/?/, '').split('/').filter(Boolean).map(decodeURIComponent);
  try {
    meta ??= await api('GET', '/api/meta');
    drawNav(page);
    accounts = await api('GET', '/api/accounts');
    const def = meta.collections[page];
    let content;
    if (page === 'history') content = await historyPage();
    else if (def && page !== 'users' && !def.path.includes('/')) content = [h('h2', {}, def.label), ...await collectionView(def, def.path)];
    else content = id ? await accountPage(id, tab) : accountsPage();
    if (mine === latest) $('main').replaceChildren(...content);
  } catch (e) {
    if (mine === latest) $('main').replaceChildren(h('h2', {}, "Couldn't load this"), h('p', { className: 'error' }, e.message), h('button', { className: 'b', type: 'button', onclick: render }, 'Try again'));
  }
}

addEventListener('hashchange', render);
render();
