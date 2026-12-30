# Frozen template and Focus Queue correction acceptance

- Existing real workflow must still create a local saved reply, insert exactly
  once into the unchanged draft prefix, survive a cold launch, show no sent
  message and preserve inserted draft after removing the template. Renamed UI
  labels are selectors only; expected behavior unchanged.
- Create two distinct templates whose first 80 characters are identical.
  The picker must distinguish them by stable numbered rows/identity. Choosing
  either long preview must show its full, exact text before insertion.
  Cancel full-text confirmation: no change to current draft, no send. Confirm
  the intended other row: only its exact complete suffix appears once.
  In management, verify full exact template before removal. Cancel confirmation
  and verify both records remain; delete one and verify only correct identity is
  removed, other same-prefix item remains, draft unchanged. Remove synthetic
  remaining template afterward.
- On a fresh fixture account, Focus Queue first-open contextual tip appears
  inline without obscuring primary action. Dismiss explicitly, leave and reopen;
  it stays dismissed for that account. Existing unread/drafts filtering and
  exact destination are unchanged, protected/secret never shown. Refresh
  explicitly obtains current metadata while preserving selected filter.
  Native verification uses already-created offline account and fixture chats,
  no personal account or network. No extra polling, no previews.
- Reminder accepted result and reopened menu both show the localized scheduled
  date; cancel removes scheduled date/active action before the original
  Go to message and Done assertions. Exact date formatting is locale dependent;
  check existence, not a hardcoded date.
