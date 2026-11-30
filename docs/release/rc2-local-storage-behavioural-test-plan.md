# RC2 local Storage behavioural test plan (DR-00 evidence)

Prepared 2026-11-28. **Status: preparation approved, execution NOT authorised.** DR-00 stays OPEN; Production NOT AUTHORISED. Nothing here has been run against any database. The only execution so far was the script's offline `--dry-run` (no network, no files written), which passed its nine self-checks.

Script: `scripts/rc2-local-storage-behavioural-test.mjs` (Node, not PowerShell, because the test must make the same `@supabase/supabase-js` calls the baseline application makes, including `uploadToSignedUrl`, and that client is already a project dependency; no dependency was added).

## Purpose

Observe, on the genuine local Supabase Auth, PostgREST and Storage HTTP API with M7R and M8 already applied, how the baseline upload flow behaves, to give DR-00 behavioural evidence. This is the local stack, not Preview, and does not replace a Preview behaviour test.

## Prerequisites (all must hold before the owner authorises a run)

1. The local stack is running (API at `127.0.0.1:20321`) with M7R and M8 applied. No reset, reapply, rollback or policy change is performed or needed.
2. Dependencies are installed (`node_modules` present). Nothing is installed.
3. Environment variables, set by the owner for that PowerShell session only (values are never printed by the script):
   - `RC2_LOCAL_CONFIRM=yes`
   - `RC2_LOCAL_ANON_KEY` and `RC2_LOCAL_SERVICE_KEY`, from `npx supabase status -o env`. First print only the variable names (`npx supabase status -o env | ForEach-Object { ($_ -split '=')[0] }`) to confirm which names your CLI version uses; then assign the two values without displaying them. Remove all three variables when finished (`Remove-Item Env:RC2_*`).
4. Three assumptions the first run will confirm or refute (a refutation stops the run before any test and runs cleanup): creating an auth user creates a `public.profiles` row automatically; the service role may update `profiles.role` through PostgREST; the service role may insert `media` rows (trusted context). If the second assumption fails the script stops with a message beginning "LIMITATION", cleans up, and exits with code 4. It has no SQL fallback and none will be added.
5. No existing object carries the marker `d1a60000` (UUID collisions are not credible, but the cleanup safeguard below depends on the marker being unique to this test).

## Safety and refusal rules built into the script

- The target is hard-coded to `http://127.0.0.1:20321`; there is no URL override. The keys must be JWT-shaped and issued by the local development stack (`iss` equals `supabase-demo`); anything else is refused, as is a missing `RC2_LOCAL_CONFIRM=yes`.
- Disposable identities only: five users `rc2-diag-<run>-<role>@invalid.example` (admin, editor, contributor, viewer, and a "demotee" created as admin). Passwords are random per run and never printed or stored.
- Every object name has the form `uploads/d1a60000-xxxx-4xxx-8xxx-xxxxxxxxxxxx.<ext>`: it is lowercase-UUID shaped so the path contract applies exactly as for real uploads, and the fixed first group marks it as this test's. The marker keeps the contract tests honest (no foreign prefix confounds the path rule).
- No existing media, publication record, PDF or user content is read for modification, moved or deleted.

## Test cases and expected outcomes

"Expected" comes from the repository's SQL tests and documents; "unknown" means the repository records no observation and the test is meant to find out. Observed outcomes are recorded as observations, not pass or fail.

### A. Administrator, baseline flow on `media-public` (signed URL, upload, existence check, media row insert with the baseline's fields, baseline rollback on failure)

| ID | Extension / declared MIME | Expected |
|---|---|---|
| A1 | `.jpg` / image/jpeg | Storage accepts, row inserted |
| A2 | `.png` / image/png | Storage accepts, row inserted |
| A3 | `.webp` / image/webp | Storage accepts, row inserted |
| A4 | `.JPG` / image/jpeg | Storage accepts (public write has no path test, D-1); media row rejected, 23514 (path contract) |
| A5 | `.jpeg` / image/jpeg | Storage accepts; row rejected, 23514 |
| A6 | `.PNG` / image/png | Storage accepts; row rejected, 23514 |
| A7 | `.jpg` / image/png | Storage accepts; row rejected, 23514 (extension and MIME disagree) |
| A8 | `.png` / image/jpeg | Storage accepts; row rejected, 23514 |
| A9 | `.mp4` / video/mp4 (Storage layer only; the baseline client would refuse this type) | unknown (the bucket allows video/mp4) |
| A10 | `.jpg` / text/plain (Storage layer only) | Storage rejects (not in the bucket's allowed list), unverified |

For every failed completion the script records whether the object remains **before** the baseline's own rollback, then performs the baseline rollback (`remove` as the administrator), checks `removalConfirmed`, and records whether the object remains **after**.

### N. Contributor, editor and viewer

For each role, three signed-URL requests: `media-public` with a baseline name (`.jpg`); `media-private` with a contract name (`.jpg`); `media-private` with an old-style name (`.JPG`). If a token is issued the script tries the upload with it and records whether an object was created.

| ID | Role and request | Expected |
|---|---|---|
| N1, N4, N7 | contributor, editor, viewer on `media-public` | URL creation denied (M8 makes public INSERT admin-only). Whether denial happens at URL creation or only at use is **unknown**; the test records both |
| N2, N5 | contributor, editor on `media-private`, contract name | token issued, upload accepted (the new build's path) |
| N8 | viewer on `media-private`, contract name | denied |
| N3, N6, N9 | contributor, editor, viewer on `media-private`, `.JPG` name | denied (the policy's path test is case-sensitive), unverified |

### C. Signed-upload tokens (post-M8 only)

| ID | Test | Expected |
|---|---|---|
| C1 | Token issued while the user is an administrator; the user is then demoted to viewer by changing the disposable test profile; upload with that token from that user's client | **unknown**, the point of the test: shows whether authorisation is re-evaluated at use |
| C2 | An administrator's token used by a client with no session | unknown: shows whether the token alone is sufficient |
| C3 | The same token used a second time | unknown, probably rejected |

### D. Existing media (seeded with the service role, then read by other roles)

| ID | Test | Expected |
|---|---|---|
| D1 | anon GET of a public object by its public URL | HTTP 200 |
| D2 | anon sees the public `media` row | 1 row (public row without content, per the SQL tests) |
| D3 | anon GET of a private object through the public URL | not 200 |
| D4 | anon sees the private `media` row | 0 rows |
| D5 | contributor `createSignedUrl` on the private object | issued |
| D6 | viewer `createSignedUrl` on the private object | denied |

## Cleanup (constrained to test-created objects)

1. Before each creation the entry is written to a manifest in the OS temp folder (`rc2-diag-<run>.manifest.json`: object bucket and path, media row ids, user ids and emails; no passwords or keys).
2. Cleanup runs in a `finally`, in this order: media rows, then Storage objects, then identities. Each phase is attempted even if an earlier one failed, and every phase failure is listed.
   - Media rows: the ids in the manifest plus any row whose `storage_path` equals a manifest object path (this catches a row whose id was never saved), deleted through the API as the administrator and then, for survivors, with the service role by id, always with the second filter `storage_path like 'uploads/d1a60000-%'`. Absence is verified by a fresh query.
   - Storage objects: only names that are in the manifest **and** match the exact marker pattern are eligible. Each is first checked to exist; removal is `remove()` through the Storage API as the administrator (never SQL DELETE); the response is checked with the same rule as `removalConfirmed` (an empty list is not confirmation); then each is re-checked for absence.
   - Identities: an identity whose id was not saved is found by its exact test email only. Before deleting, the user is fetched and must have exactly the manifest email and match `rc2-diag-<8 hex>-<role>@invalid.example`; otherwise it is not deleted and is reported. The profile row is removed by id only if it survives that user's deletion. Absence is verified.
3. Exit code 3 and a `LEFTOVERS` list if anything remains; exit code 4 if the run stopped early (for example the role limitation) but cleanup verified clean. An interrupt (Ctrl+C) prints the manifest path and the exact `--cleanup-only` command and exits 130 without cleaning. `--cleanup-only <manifest>` repeats cleanup from a saved manifest (it creates one extra disposable administrator, which it also removes).
4. Self-checks (already passing in the dry-run) prove the marker pattern accepts the test's own names and rejects an existing fixture name, another UUID, a traversal and a nested path.

## Outcome layers (what a failure means)

Each recorded step carries a `layer` field, derived from the step, so the three kinds of rejection are never mixed:

| Step | Layer | Rejection means |
|---|---|---|
| `create URL` | policy decision at signed-URL creation | A Storage RLS policy (for example `media_public_write`) refused the request. No token exists |
| `upload` (with a token) | token or Storage rule at upload | The token was refused, or a bucket rule (allowed MIME type, size) refused the upload. Tests N and C |
| `complete (media row)` | database completion | The `media` row insert was refused by the M7R trigger (23514, path contract or extension and MIME agreement) or by RLS (42501). The Storage object already exists. Tests A4 to A8 |
| `baseline rollback remove` | removal (delete policy) | The administrator's `remove` was refused or returned nothing |

In the expected-outcome tables, "denied" at `create URL` is a policy rejection, "rejected" at `upload` is a token or Storage-rule rejection, and "row rejected, 23514" is a completion failure. Where the layer is unknown it is stated.

## Failure handling

An infrastructure error (an unmet assumption, a stack that is not reachable, an unexpected API failure) stops the run, runs cleanup, writes whatever results exist, and reports leftovers. Individual test outcomes never abort a run, because a denial is an observation. If cleanup leaves anything, do not delete it with SQL; report the list and run `--cleanup-only`.

## Evidence collected

Per case, in the console and in `docs/release/evidence/rc2-local-storage-behavioural-results-<run>.json` (a new, untracked file): acting role; the step; HTTP-style status and message where the API gave one; whether a token was issued (a boolean, never the token); whether the object was created; whether it remained after a failed completion and after the baseline rollback; the removal confirmation. No keys, tokens, passwords or signed URLs are recorded.

## Limits and unresolved assumptions

- **Tokens issued before M8 cannot be tested here.** M8 is already applied, and the brief forbids rollback or reapplication. The question "does a token issued before M8 survive it" needs the rollback rehearsal (action A5): after the M8 rollback, issue contributor and editor tokens; reapply M8; then use them. C1 is only an inference (it tests re-evaluation at use after a role change, not a policy change). I recall that Supabase checks the permission when the URL is created and verifies only the token when it is used, but I have not confirmed that; the test is meant to decide it.
- The script reproduces the baseline application's Storage and database calls with a real client; it does not run the baseline application itself, a browser, or the Server Actions. Role-based behaviour in the application (for example `getAdminSession`) is out of scope.
- It runs on the local stack's Storage service version, which may differ from the hosted one. It does not replace a Preview test.
- "Existing media" is seeded by the test, because the local database has no pre-existing media; there is no before and after comparison with M8.
- Tiny placeholder file bytes are used. Storage reads the declared content type, not the content, so image validity is not tested.
- The script has not run against a database. The first execution may expose script defects; if so it will be fixed and rerun, not worked around.

## Not authorised

Executing this test, resetting or migrating the local database, changing policies, and anything on Preview or Production.
