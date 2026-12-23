// Connects to the live project with the admin key.
import { existsSync, readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { cert, initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { getFirestore } from 'firebase-admin/firestore';

const EXPECTED_PROJECT = 'gift-guess-app';
const keyPath = process.env.GIFTQUEST_KEY ?? join(homedir(), '.giftquest', 'service-account.json');

if (!existsSync(keyPath)) {
  console.error(`No admin key at ${keyPath}`);
  console.error('If Windows added a second extension, rename service-account.json.json.');
  process.exit(1);
}
const key = JSON.parse(readFileSync(keyPath, 'utf8'));
if (key.project_id !== EXPECTED_PROJECT) {
  console.error(`That key belongs to "${key.project_id}", not "${EXPECTED_PROJECT}".`);
  process.exit(1);
}

const app = initializeApp({ credential: cert(key) });
export const projectId = key.project_id;
export const auth = getAuth(app);
export const db = getFirestore(app);

/** Where the panel keeps its history: next to the key, outside the repo. */
export const stateDir = dirname(keyPath);
