# Owner console

A hidden screen for the app's owner, modelled on Devalay's admin screen and cut
down to what UPI Split can honestly support. It lives in Shop, because Shop is
the only part of the app with accounts and a server.

**Bill splitting is not touched.** It has no account, sends nothing anywhere,
and the console knows nothing about it: no installs, no splits, no amounts. The
privacy policy promises that, so the console does not count it.

Not to be confused with the **web admin** (`apps/admin`), which is for shop
owners and managers to run their own shop.

## Opening it

Shop → More → Settings → tap the version line at the bottom seven times.

The account already signed in to Shop is checked, with a fresh token, for either:

- the custom claim `admin: true`, or
- a Firestore document `admins/{uid}`.

Anyone else sees "not an admin" and their account id. Hiding the entry is
tidiness, not the control: `firestore.rules` (`isAdmin()`) allows every read
and write below only for such an account, and no app can grant either one.

## What it shows

| Tab | What | Read from |
|---|---|---|
| **Overview** | People in a shop; opened today, in 7 days, in 30 days. Shops; used in 7 days; new in 7 and 30 days; new shops per day for 14 days. Shops waiting to be erased, with a warning when the 30 days promised are nearly up. Splits by app version, platform, language and shop size | `usage`, `users`, `businesses` |
| **Shops** | Every shop by name: people, last opened, version. Search, and filters for used in 7 days, quiet for 30 days and to erase. A flagged shop shows the date it must be erased by and the command to do it | the same three |
| **Notice** | One short message, in English and optionally Telugu, with an optional https link. Published, it appears as a strip above Shop's tabs for every signed-in user until they dismiss it. Preview, take down, edit a copy | `config/notice` |
| **Feedback** | What people sent from Settings → Send feedback: new, replied, fixed, a note per item, delete. Shows the sender's shop name, language, version and platform | `feedback` |

One refresh reads at most 5,000 documents from each of `businesses`, `users`
and `usage`, from the server (never the offline cache). On the free Spark plan
that is well inside the 50,000 reads a day.

### What the console cannot see

The rules give an admin the top-level `businesses/{id}` document (name, owner
id, created date, deletion request) and nothing under it. Stores (which hold
the shop's address, phone and **UPI ID**), members (names and emails),
customers, khata, bills, products, suppliers, expenses and daily totals stay
readable only by the shop's own staff. So the console has no sales figures, no
amounts and no bill counts, by design. `firebase_tests/rules.test.mjs` proves
each of those reads is refused, and that an admin cannot change a business or a
user profile.

## What Shop sends for it (new in this version)

| Where | What | When |
|---|---|---|
| `usage/{uid}` | `lastSeen` (server time), `v` app version, `os` android / ios / web, `lang` en / te | Once a day per account when Shop opens signed in, and again if the version or language changes. One document per account, overwritten; no history, no screens, no device model |
| `feedback/{auto}` | `uid`, `at`, `kind` idea / problem / praise, `text` up to 2,000 characters, `lang`, `v`, `os`, `done` | Only when the user sends feedback |

The rules accept exactly these fields and nothing else. Deleting the account in
the app deletes the account's `usage` document and its feedback. Code:
`lib/kirana/usage.dart`, `lib/kirana/screens/feedback_screen.dart`,
`SessionController.deleteAccount`.

The version is the build's own: the Android app reports UPI Split's
(`pubspec.yaml`), and the Shop web app reports its own
(`apps/shop_web/pubspec.yaml`, with `os` `web`), so the two never mix.

Reading `config/notice` sends nothing about the user.

## Left out, and why

| Devalay has | Here |
|---|---|
| Google sign-in | The console uses the email and password account already signed in to Shop. The project has only that provider enabled; Google sign-in would need the provider turned on, an OAuth client and every signing certificate's SHA-1 registered. The claim is tied to the account id either way. Use a strong, unique password for the admin account |
| Push notifications (FCM through a Cloud Function, with dry run and quiet hours) | **Not built.** It needs Cloud Functions, so the paid Blaze plan this project deliberately avoids (`docs/KIRANA.md`), plus `firebase_messaging`, the Android notification permission and a device token stored per user. The Notice tab is the stand-in: it reaches people when they next open Shop, costs nothing and collects nothing. Dry run and quiet hours do not apply to a banner |
| Force update, remote settings | The app has neither, and none was added. Blocking a shop's billing screen until it updates is the wrong trade for a counter app that works offline. A notice with a Play Store link asks instead |
| Live presence, per-user timelines, events | Would need a Realtime Database and a log of what each person does. Not collected |
| Users tab | People are counted, never listed. The Shops tab is the useful list here |
| Support chat | Not built |

## Granting and revoking

1. Sign up in Shop with the admin email and set up any small shop (the console
   opens from Shop's settings).
2. Open the console. It shows "not an admin" and the account id.
3. Grant, from a trusted computer:

   ```bash
   gcloud auth application-default login
   ```

   ```bash
   cd tools/admin && npm install
   ```

   ```bash
   node set-admin-claim.mjs --email you@example.com
   ```

   Or, in the Firebase console, add a Firestore document `admins/{uid}` with
   any field.
4. Tap **Check again**.

`--revoke` removes the claim, `--list` shows who has it, `--uid` works where an
email does not. A revoked account's current token still works until it expires,
within the hour. The script is fixed to project `kirana-mitra-chandra`.

## Deploying

The rules must be live **before** a build with this code reaches users.
Until then the app still works: usage reports, the notice and the feedback
deletion fail quietly. But feedback that a user sends is rejected by the old
rules, and they see "The server rejected a change: feedback".

```bash
firebase deploy --only firestore:rules --project kirana-mitra-chandra
```

No new indexes, no Cloud Functions, no new Firebase products.

Then publish the privacy policy and update Play's Data safety form
(`docs/policy-drafts/`) before the release that carries this code.

## Trying it locally

Needs Java 21 or newer for the emulators.

```bash
firebase emulators:start --only auth,firestore --project demo-kirana
```

```bash
cd firebase_tests && npm ci && npm run seed
```

```bash
flutter run --dart-define=USE_EMULATOR=true
```

Sign in to Shop as `admin@demo.test` (the password is in
`firebase_tests/seed.mjs`). The seed gives that account the admin claim, a
shop of its own, another shop with usage, one waiting to be erased, and two
pieces of feedback. `owner@demo.test` shows what a non-admin sees.

## How it was checked

Besides the tests below, the Shop web app was built with `USE_EMULATOR=true`
and driven by hand against the Auth and Firestore emulators with the seed
above: the seven taps, the gate, all four tabs, publishing a notice and seeing
it above Shop's tabs, and sending feedback. The usage record, the feedback and
the notice all passed the real rules. It has not been run on an Android phone.

## Tests

- `test/kirana/owner_stats_test.dart`: the counting, as pure functions.
- `test/kirana/owner_console_test.dart`: the gate and each tab.
- `test/kirana/owner_hooks_test.dart`: usage reporting, the feedback form and
  the notice strip in Shop.
- `firebase_tests/rules.test.mjs`, "owner console": who is an admin, what an
  admin can and cannot read, and the shape of every new document.
