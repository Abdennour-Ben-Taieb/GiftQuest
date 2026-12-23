// Converts between Firestore values and the JSON the browser sees.
// Times travel as {"$time": "2026-12-24T00:00:00.000Z"}.
import { DocumentReference, FieldValue, GeoPoint, Timestamp } from 'firebase-admin/firestore';

export class BadInput extends Error {}

const isPlain = (v) => v !== null && typeof v === 'object' && [Object.prototype, null].includes(Object.getPrototypeOf(v));

export function toJson(v) {
  if (v instanceof Timestamp) return { $time: v.toDate().toISOString() };
  if (Array.isArray(v)) return v.map(toJson);
  if (isPlain(v)) return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, toJson(x)]));
  if (v !== null && typeof v === 'object') return { $unsupported: v.constructor.name };
  return v;
}

export function fromJson(v) {
  if (Array.isArray(v)) return v.map(fromJson);
  if (!isPlain(v)) return v;
  if ('$time' in v) {
    const date = new Date(v.$time);
    if (Number.isNaN(date.getTime())) throw new BadInput('That is not a valid date.');
    return Timestamp.fromDate(date);
  }
  if ('$unsupported' in v) throw new BadInput(`The panel can't edit ${v.$unsupported} values.`);
  return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, fromJson(x)]));
}

/** Exact, lossless form used by the history (keeps full time precision). */
export function pack(v) {
  if (v instanceof Timestamp) return { $: 'time', s: v.seconds, n: v.nanoseconds };
  if (v instanceof GeoPoint) return { $: 'geo', lat: v.latitude, lng: v.longitude };
  if (v instanceof DocumentReference) return { $: 'ref', path: v.path };
  if (v instanceof Uint8Array) return { $: 'bytes', b64: Buffer.from(v).toString('base64') };
  if (typeof v === 'number' && !Number.isFinite(v)) return { $: 'num', v: String(v) };
  if (Array.isArray(v)) return v.map(pack);
  if (isPlain(v)) {
    const entries = Object.entries(v).map(([k, x]) => [k, pack(x)]);
    return '$' in v ? { $: 'map', entries } : Object.fromEntries(entries);
  }
  if (v === undefined || (v !== null && typeof v === 'object')) throw new BadInput("This document has a value the panel can't save safely.");
  return v;
}

export function unpack(v, db) {
  if (Array.isArray(v)) return v.map((x) => unpack(x, db));
  if (v === null || typeof v !== 'object') return v;
  switch (v.$) {
    case 'time': return new Timestamp(v.s, v.n);
    case 'geo': return new GeoPoint(v.lat, v.lng);
    case 'ref': return db.doc(v.path);
    case 'bytes': return Buffer.from(v.b64, 'base64');
    case 'num': return Number(v.v);
    case 'map': return Object.fromEntries(v.entries.map(([k, x]) => [k, unpack(x, db)]));
    default: return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, unpack(x, db)]));
  }
}

const TYPES = {
  text: (v) => typeof v === 'string',
  longtext: (v) => typeof v === 'string',
  account: (v) => typeof v === 'string',
  number: (v) => typeof v === 'number' && Number.isFinite(v),
  bool: (v) => typeof v === 'boolean',
  select: (v, f) => f.options.includes(v),
  time: (v) => v instanceof Timestamp,
};

/** Turns submitted JSON into Firestore values, checked against the schema. */
export function readFields(def, input, { creating }) {
  const out = {};
  for (const [name, raw] of Object.entries(input ?? {})) {
    const field = def.fields[name];
    if (!/^[A-Za-z_][A-Za-z0-9_]*$/.test(name)) throw new BadInput(`"${name}" is not a valid field name.`);
    if (isPlain(raw) && raw.$delete === true) {
      if (field) throw new BadInput(`${name} is part of the app's schema, so it can't be removed.`);
      if (!creating) out[name] = FieldValue.delete();
      continue;
    }
    if (field?.readOnly) throw new BadInput(`${name} can't be edited here.`);
    const value = fromJson(raw);
    if (field && value !== null && !TYPES[field.type](value, field)) {
      throw new BadInput(`${name} should be a ${field.type}.`);
    }
    out[name] = value;
  }
  if (creating) {
    for (const [name, field] of Object.entries(def.fields)) {
      if (name in out || !('default' in field)) continue;
      out[name] = field.default === '$now' ? Timestamp.now() : field.default;
    }
  }
  for (const [name, field] of Object.entries(def.fields)) {
    if (!field.required || (!creating && !(name in out))) continue;
    if (out[name] == null || out[name] === '') throw new BadInput(`${name} is required.`);
  }
  return out;
}
