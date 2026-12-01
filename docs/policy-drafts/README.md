# Policy drafts for the owner console

Drafts only. Nothing here is published. They cover the two things Shop newly
sends when the owner console ships (see [../ADMIN.md](../ADMIN.md)): the daily
usage record and feedback.

| File | Replaces |
|---|---|
| `privacy.html` | `upi-split/privacy.html` in the `app-policies` repository |
| `delete-account.html` | `upi-split/delete-account.html` in the same repository |
| `DATA_SAFETY.md` | Answers to change in Play Console → App content → Data safety |

Before publishing:

1. In `privacy.html`, replace `[DATE THIS IS PUBLISHED]` and both `[VERSION]`
   marks with the first version that carries the console.
2. Read the paragraph about the developer's private screen and check you are
   happy to say it publicly. It describes exactly what the console shows.
3. Copy the two HTML files into `app-policies/upi-split/` and publish them
   before the release goes out, then update the Data safety form in the same
   release.

## What changed against the published policy (20 November 2026)

- **Information we collect:** two new items, "When you last used Shop" and
  "Feedback you send".
- The line "Shop has no ads or analytics" became "no ads, no third-party
  analytics and no push notifications", because the usage record is a small
  first-party statistic.
- **How the data is used:** new lines on the developer's private screen and on
  the in-app notice. "Only people you invite to your shop can see its data"
  gained "in the app".
- **Keeping and deleting:** the usage record and feedback are deleted with the
  account. The same line was added to the deletion page.
- Bill splitting: unchanged. It still collects nothing.
