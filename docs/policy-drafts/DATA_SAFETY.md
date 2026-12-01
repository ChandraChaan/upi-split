# Play Data safety: what to change

A draft for Play Console → App content → Data safety, for the first release
that carries the owner console. Check it against what the form says today; the
form itself is not in this repository, so the "already declared" column is
what the published privacy policy implies, not something read from Play.

## New in this release

| Data type (Play's name) | Collected | Shared | Processed ephemerally | Required or optional | Purposes | What it is |
|---|---|---|---|---|---|---|
| **App activity → App interactions** | Yes | No | No | Required (no switch to turn it off) | Analytics | The day the account last opened Shop, the app version, Android or web, and the language. One record per account, overwritten daily |
| **App activity → Other user-generated content** | Yes | No | No | Optional (only if the user sends feedback) | App functionality | The feedback message and its type |

Both are linked to the user's account (answer "yes" where the form asks
whether the data is tied to identity), encrypted in transit, and deleted when
the user deletes their account.

## Should already be declared for Shop (1.1.0)

| Data type | Why |
|---|---|
| Personal info → Email address, Name | The Shop account and staff list |
| Personal info → Phone number, Address | Shop details and customers the shopkeeper enters |
| Financial info → Purchase history, Other financial info | Bills, dues and payments recorded in Shop |
| Personal info → User IDs | The Firebase account id |

## Still "not collected"

- Location, contacts, photos, files, calendar.
- **Device or other IDs.** The console added no install id, advertising id or
  push token. This is the main thing push notifications would have changed.
- Crash logs and diagnostics. There is no Crashlytics or Analytics SDK.

## Other answers that stay the same

- Data is encrypted in transit: yes.
- Users can request deletion: yes, in the app and at the deletion page.
- No new Android permissions. The manifest is unchanged, so the permissions
  declaration needs no update.
- Bill splitting still collects nothing; these answers are about Shop only.
