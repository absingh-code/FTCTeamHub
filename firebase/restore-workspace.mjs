import { readFile } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';
import { initializeTestEnvironment } from '@firebase/rules-unit-testing';
import { collection, doc, getDoc, getDocs, runTransaction, serverTimestamp } from 'firebase/firestore';

const projectId = 'demo-ftcteamhub';
const kinds = new Set(['task', 'note', 'idea', 'inventory', 'teamEvent', 'matchReport', 'pitReport',
  'scoutAssignment', 'issue', 'checklistTemplate', 'checklistRun', 'matchPlan', 'practiceSession',
  'practiceTrial', 'shortlist', 'scrimmage', 'scrimmageRound']);
const workspaceID = /^[a-z0-9-]{4,64}$/;
const revisionID = /^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$/;

export function validateArchive(value) {
  if (value?.format !== 'Wild Circuits Team Hub workspace' || value.schemaVersion !== 1 ||
      typeof value.workspace !== 'string' || !workspaceID.test(value.workspace) ||
      !Number.isInteger(value.teamNumber) || value.teamNumber < 1 || !Array.isArray(value.records)) {
    throw new Error('This file does not use the supported team workspace export schema.');
  }
  const ids = new Set();
  for (const row of value.records) {
    if (!row || !kinds.has(row.kind) || typeof row.key !== 'string' || !row.key || row.key.length > 240 ||
        row.key.includes('/') || row.id !== `${row.kind}:${row.key}` || ids.has(row.id) ||
        !revisionID.test(row.revision) || !validUID(row.author) || !validUID(row.actor) ||
        !row.data || typeof row.data !== 'object' || Array.isArray(row.data) || Object.keys(row.data).length > 30) {
      throw new Error('The export contains an invalid, duplicate or unsupported team record.');
    }
    ids.add(row.id);
  }
  return value;
}

function validUID(uid) { return typeof uid === 'string' && /^[A-Za-z0-9_-]{1,128}$/.test(uid); }

export async function restoreWorkspace(db, archive, target, apply = false) {
  validateArchive(archive);
  if (typeof target !== 'string' || !workspaceID.test(target) || archive.workspace === target) {
    throw new Error('Choose a separate emulator workspace.');
  }
  const tenant = doc(db, 'workspaces', target);
  const entity = await getDoc(tenant);
  if (!entity.exists() || entity.get('number') !== archive.teamNumber) {
    throw new Error('Create the target emulator workspace and set its team number before restoring.');
  }
  const existing = await getDocs(collection(tenant, 'records'));
  const revisions = new Map(existing.docs.map((row) => [row.id, row.get('revision')]));
  const additions = archive.records.filter((row) => !revisions.has(row.id));
  const same = archive.records.filter((row) => revisions.get(row.id) === row.revision);
  const conflicts = archive.records.filter((row) => revisions.has(row.id) && revisions.get(row.id) !== row.revision);
  const result = { incoming: archive.records.length, new: additions.length, alreadyRestored: same.length,
    conflicts: conflicts.length, written: 0 };
  if (!apply || conflicts.length) return result;

  for (let offset = 0; offset < additions.length; offset += 100) {
    const chunk = additions.slice(offset, offset + 100);
    await runTransaction(db, async (transaction) => {
      const refs = chunk.map((row) => doc(tenant, 'records', row.id));
      const snapshots = await Promise.all(refs.map((ref) => transaction.get(ref)));
      if (snapshots.some((item) => item.exists())) throw new Error('The target changed. Review a new dry run.');
      for (const [index, row] of chunk.entries()) {
        transaction.set(refs[index], { kind: row.kind, key: row.key, author: row.author, actor: row.actor,
          revision: row.revision, prior: '', deleted: false, data: row.data, updatedAt: serverTimestamp() });
      }
    });
    result.written += chunk.length;
  }
  return result;
}

async function main([path, target, flag]) {
  if (!path || !target || (flag && flag !== '--apply')) {
    throw new Error('Usage: node firebase/restore-workspace.mjs <export.json> <emulator-workspace> [--apply]');
  }
  const host = process.env.FIRESTORE_EMULATOR_HOST;
  if (!host || !/^(localhost|127\.0\.0\.1):\d+$/.test(host)) throw new Error('Start the local Firestore emulator first.');
  const archive = validateArchive(JSON.parse(await readFile(path, 'utf8')));
  const environment = await initializeTestEnvironment({ projectId });
  try {
    await environment.withSecurityRulesDisabled(async (context) => {
      const result = await restoreWorkspace(context.firestore(), archive, target, flag === '--apply');
      console.log(JSON.stringify(result));
      if (result.conflicts) process.exitCode = 2;
    });
  } finally { await environment.cleanup(); }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try { await main(process.argv.slice(2)); }
  catch (error) { console.error(error.message); process.exitCode = 1; }
}
