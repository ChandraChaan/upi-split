#!/usr/bin/env node
// Grants or revokes the owner-console admin claim for UPI Split's Shop.
// Run by the app owner only, on a trusted computer:
//
//   gcloud auth application-default login     # once, as an owner of kirana-mitra-chandra
//   cd tools/admin && npm install
//   node set-admin-claim.mjs --email you@example.com            # grant
//   node set-admin-claim.mjs --email you@example.com --revoke   # revoke
//   node set-admin-claim.mjs --list                             # who has it
//
// The account must already exist: sign up in Shop with that email first.
// After a grant, open the console and tap "Check again" (the app asks for a
// fresh token). Fixed to project kirana-mitra-chandra, so it can never be
// pointed at another app by mistake. See docs/ADMIN.md.
import { applicationDefault, initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';

const PROJECT = 'kirana-mitra-chandra';
const args = process.argv.slice(2);
const value = (flag) => (args.includes(flag) ? args[args.indexOf(flag) + 1] : undefined);
const email = value('--email');
const uid = value('--uid');
const revoke = args.includes('--revoke');
const list = args.includes('--list');

if (!list && !email && !uid) {
  console.error('Usage: node set-admin-claim.mjs (--email you@example.com | --uid UID) [--revoke]');
  console.error('       node set-admin-claim.mjs --list');
  process.exit(1);
}

initializeApp({ credential: applicationDefault(), projectId: PROJECT });
const auth = getAuth();

if (list) {
  let pageToken;
  let found = 0;
  do {
    const page = await auth.listUsers(1000, pageToken);
    for (const user of page.users) {
      if (user.customClaims?.admin === true) {
        found++;
        console.log(`${user.uid}  ${user.email ?? '(no email)'}`);
      }
    }
    pageToken = page.pageToken;
  } while (pageToken);
  console.log(found === 0 ? 'No account has the admin claim.' : `${found} admin account(s).`);
  process.exit(0);
}

let user;
try {
  user = uid ? await auth.getUser(uid) : await auth.getUserByEmail(email);
} catch (e) {
  if (e.code !== 'auth/user-not-found') throw e;
  console.error(`No account for ${uid ?? email} on ${PROJECT}. Sign up in Shop with that email first.`);
  process.exit(1);
}
const claims = { ...(user.customClaims ?? {}) };
if (revoke) delete claims.admin;
else claims.admin = true;
await auth.setCustomUserClaims(user.uid, claims);
// Stops the account getting new tokens. The one it already holds still works
// until it expires, within the hour.
if (revoke) await auth.revokeRefreshTokens(user.uid);
console.log(`${revoke ? 'Revoked' : 'Granted'} admin for ${user.uid} (${user.email ?? 'no email'}) on ${PROJECT}`);
