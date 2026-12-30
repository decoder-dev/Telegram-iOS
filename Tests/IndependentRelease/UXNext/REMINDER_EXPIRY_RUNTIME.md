# Frozen reminder expiry and route acceptance

- Create 24 distinct account-scoped reminder records at valid future times, then
  advance fixture time beyond their fire dates. The next explicit authorized
  schedule succeeds without deleting bookmarks or evicting an unexpired reminder.
  A genuinely full set of 24 live distinct reminders keeps the cap; changing an
  existing live reminder must work. Expired reminders do not remain "scheduled"
  forever in the bookmark menu.
- Expiry cleanup is event-driven (existing account lifecycle/startup, explicit
  reminder action or bounded notification reconciliation), never a new timer or
  polling loop. Do not prune an in-flight interrupted stage based on date alone
  before considering its OS snapshot and busy key. Cancellation/recovery still
  preserves the latest intent, tombstones survive crash/restart until confirmed
  absent, and the new schedule cannot resurrect cancelled expired UUIDs.
- Old Codable record/envelope data upgrades without dropping valid live records.
  Normal notifications outside the feature's UUID namespace stay untouched.
- A generic notification tap routes only after the foreground app is ready,
  unlocked and active with the expected authenticated account. Logged-out,
  switched, stale, unknown or invalid identities must not reveal another
  account's Focus Queue/bookmarks or private data. Notification itself contains
  only opaque UUID, generic text and no message preview. One explicit tap opens
  the intended generic route exactly once, no automatic navigation on delivery,
  no send, no record marked Done on tap. Use disposable simulator notifications;
  native notification delivery and lock/privacy behavior are not host-only pass.
