# RC2 Preview pre-check: instructions for the Preview owner

Prepared 2026-11-28. Authorisation (release owner): (1) preparation and execution of the 19-check pre-check as a **READ-ONLY** assessment; (2) extended on 2026-11-28 to also run, read-only and on Preview only, the existing M8 verification script and a Storage-detail query (complete policy definitions, bucket settings including allowed MIME types). Both are subject to an authorised Preview database owner independently confirming the target project reference. The Preview owner, not Claude, runs the SQL. **Not authorised:** any Preview mutation, migration, configuration change, object operation, or any Production access. Do not run this against any other environment. DR-00 (release order) stays open.

Query files and their reviewed SHA-256 values (check each one before use, and stop if any differs):

| File | SHA-256 |
|---|---|
| `supabase/verification/rc2_preview_precheck_readonly.sql` (19 rows) | `81907bbc2524ddc5176fbb3f0a760d5a88fa915a127d4062af6f1e875c961d8b` |
| `supabase/verification/rc2_preview_storage_detail_readonly.sql` (state, policies, buckets) | `b4dff273e4448eeeb29b651901dc943f2e0f809a9615a22c0d5f369648f7bc25` |
| `supabase/verification/20261126040000_m8_verification.sql` (existing M8 script) | `1e8b0de4ce670eec1a10fc19d2473e605acae618fde49ea2d2bcafc1bfbfdd49` |

Check on Windows from the project root: `Get-FileHash .\supabase\verification\<file> -Algorithm SHA256`. If a hash differs, stop and ask for the current file; do not run a changed query.

## Step 1: confirm the target is Preview (two independent sources)

1. In the Supabase dashboard, open the project you believe is Preview. Under Project Settings, General, read the project name and **Reference ID**. The browser address also contains it (`.../dashboard/project/<reference>`).
2. In Vercel, open the project's Environment Variables for the **Preview** environment only and read the hostname part of `NEXT_PUBLIC_SUPABASE_URL` (`https://<reference>.supabase.co`). Read the hostname only. Do not open, copy or paste any key or secret.
3. The two references must be identical, and must differ from the reference in Vercel's **Production** environment (read the hostname only there too).
4. If any of the three comparisons fails or is unclear, stop. Do nothing and report.
5. Record the confirmation in the sign-off block below. The full reference stays in your private record. In anything shared with Claude, show only the first four and last four characters.

## Step 2: where to execute

Use the **SQL Editor in that project's Supabase dashboard** (project confirmed in Step 1, reference visible in the address bar). Do not use a connection string, a local `psql`, or any other tool, so no password is handled.

## Step 3: confirm the query is read-only

- It is one `SELECT` statement (ending with a single semicolon). The author's static check found no `insert`, `update`, `delete`, `drop`, `alter`, `create`, `grant`, `revoke`, `truncate`, `copy`, `call`, `do`, `set`, `begin` or `commit` in the code, 19 numbered rows, and no semicolon inside any string.
- It reads catalogue views, `storage.buckets`, `storage.objects`, `public.media` and `public.publications`, and one internal `query_to_xml` call that itself runs a `SELECT` count. It calls no function that changes anything.
- Before running, read the file yourself. The SQL Editor runs as a privileged role that bypasses row-level security, so read-only rests on the content of the query, not on the connection. Do not add, remove or edit any line.
- Not yet executed anywhere. If it errors, copy only the error text and stop.

## Step 4: run

Paste the entire file, click Run once. Do not run it again unless it errored.

## Step 5: capture all 19 results

The result grid has three columns (`check_name`, `observed`, `note`) and **19 rows**, in the order of the numbers below. Count the rows. Capture with the grid's CSV download, or copy the grid as text. A screenshot is acceptable only if all 19 rows are visible without truncation. If fewer than 19 rows appear, report that instead of guessing.

1 database/role/server, 2 migration versions, 3 team_members, 4 pdf_path column, 5 gallery_visible column, 6 ideas_email column, 7 edition_pdfs_read policy, 8 unique index, 9 duplicate pdf_path groups, 10 trigger function hash, 11 to 13 helper hashes, 14 storage.objects policy fingerprints, 15 media policies, 16 bucket configuration, 17 media rows by bucket, 18 storage objects by bucket, 19 media-bucket objects with no media row.

## Step 6: redaction before sharing

The output carries no secrets and no row data, only names, hashes, booleans and counts. Even so:
- Always redact: any API key, JWT, service-role key, database password, connection string, and any signed URL. None should appear; if one does, remove it and tell the release owner.
- Redact in shared copies: the full project reference (keep first four and last four characters), and any email address or personal name should one appear.
- Do not redact: row numbers, hashes, policy names, bucket names, counts, and the PostgreSQL version.

## Step 7: return

Send the 19 rows (redacted as above) and the sign-off block to the release owner, who will pass them to Claude. Do not apply anything in response to the results.

## Sign-off (to be completed by the Preview owner; left blank)

| Item | Entry |
|---|---|
| Preview database owner (name) | ______ |
| Supabase reference confirmed equal in dashboard and Vercel Preview (yes/no) | ______ |
| Differs from Vercel Production reference (yes/no) | ______ |
| File SHA-256 matched (yes/no) | ______ |
| Rows returned (expect 19) | ______ |
| Date and time run | ______ |

## Extended read-only checks (authorised 2026-11-28)

Run these after the 19-row check, in the same confirmed Preview project, using the same SQL Editor. Same rules: read every file first, edit nothing, nothing in them changes data. Not yet executed anywhere.

### E1. Storage detail query and "has M8 been applied?"

Run `rc2_preview_storage_detail_readonly.sql` once (one SELECT). The first row (`state`, `M8 applied?`) says whether the M8 policy markers are present: public write admin-only and a path test on private write. Rows follow for every policy on `storage.objects` with its complete USING and WITH CHECK text, then three bucket rows (`media-public`, `media-private`, `edition-pdfs`) with public flag, size limit and allowed MIME types. The number of rows varies with the number of policies, so report the count you see rather than expecting a fixed number.

### E2. The existing M8 verification script, in five separate runs

The script holds five statements, and the SQL Editor shows only the result of the last statement it runs. Run each block separately by selecting exactly the lines below in the editor and clicking Run (the line numbers are valid only for the file whose hash is listed above):

| Block | Lines | Contents |
|---|---|---|
| S1 | 8 to 60 | PART 1: the eight media policies and the extra-policy guard (columns `check_name`, `observed_cmd`, `pass`) |
| S2 | 66 to 95 | PART 2: the four `edition_pdfs` policies exist and match their definitions |
| S3 | 98 to 101 | PART 2b: per-policy fingerprints |
| S4 | 103 to 108 | PART 2b: aggregate fingerprint |
| S5 | 111 to 114 | PART 3: bucket configuration |

Each block is a single SELECT. A static search of the script found no insert, update, delete, drop, alter, create, grant or similar write keyword outside comments.

### E3. Reading the results: pre-M8 differences versus defects

Decide which table applies from the E1 state row.

| Block | If M8 is NOT applied (expected pre-M8) | If M8 IS applied |
|---|---|---|
| S1 rows for `media_public_write`, `media_public_update`, `media_public_delete`, `media_private_write`, `media_private_update` | `pass = false` is expected: these five are what M8 replaces | Every row must be true. A false row is a defect |
| S1 all other rows (the three unchanged policies and the extra-policy guard) | Must be true. A false row is a pre-existing defect or drift | Must be true |
| S2 (`edition_pdfs` policies) | Must be true if migrations 2 and 5 are applied. False means those migrations are not applied there, which is a migration-state finding, not an M8 defect | Must be true |
| S3, S4 | Record as the pre-M8 reference | Compare with the pre-M8 reference if one exists. They must be identical |
| S5 and bucket rows in E1 | Must equal the intended settings below. Any difference is pre-existing configuration drift (M8 does not change buckets) | Same |

Intended bucket settings (from the repository's migrations):

| Bucket | public | Size limit | Allowed MIME types |
|---|---|---|---|
| `media-public` | true | 26214400 | image/jpeg, image/png, image/webp, video/mp4, video/webm |
| `media-private` | false | 26214400 | image/jpeg, image/png, image/webp, video/mp4, video/webm |
| `edition-pdfs` | false | 52428800 | application/pdf |

The policy text in E1 can be compared by Claude with the M8 migration. The two will not match character for character, because PostgreSQL re-formats stored expressions; the markers (admin helper, bucket id, path test) are what is compared.

### E4. Capture and redaction for the extended checks

Capture each result separately as CSV or text and label it E1, S1, S2, S3, S4, S5. State the row count of each. The same redaction rules apply (no keys, tokens, connection strings, signed URLs; project reference abbreviated to first four and last four characters). Policy text, bucket settings and hashes are not secret. Do not run anything else, and do not act on a result.

### Additional sign-off rows (Preview owner completes; left blank)

| Item | Entry |
|---|---|
| SHA-256 of the storage detail file and of the M8 verification script matched (yes/no) | ______ |
| E1 state row (copy the text) | ______ |
| Blocks S1 to S5 each run once, separately (yes/no) | ______ |
| Row count of E1 | ______ |

No Preview evidence exists until the owner supplies the results and the completed sign-off.

## Comparison key (what Claude will compare against)

| Rows | Reference | Meaning of a difference |
|---|---|---|
| 3 to 8 | Migrations 1 to 6 are expected before M7R and M8. Presence or absence is recorded, not judged | Missing items show which migrations still have to be applied |
| 7 | Expected "no contributor helper" once M5 is applied | "OLD text" means M5 is not applied; contributors can sign unpublished edition PDFs |
| 9 | Must be 0 before M6 | A non-zero count blocks M6 until the duplicates are resolved (not by deletion without approval) |
| 10 | M7 body `84c57f13f7dbfa59fca465906644eadb`, M7R body `cf66436728281cca08fe7f4af63c1e92` | UNKNOWN means the live function differs, so M7R's guard would abort; capture and review |
| 11 to 13 | M7 helper hashes `a32979...`, `5bdb15...`, `4f8779...` (as in the row text) | "DIFFERS" means the helper was edited outside the repository |
| 14 | No baseline fingerprint is recorded in the repository. This is recorded as the pre-M8 reference. After M8, compare with the M8 verification script | Recorded for rollback reference, not judged |
| 15 | After M7: a media SELECT policy with no private rows for visitors | A missing policy means M7 is not applied |
| 16 | `edition-pdfs` must be `public=false` | `public=true` is a defect against the M2 design |
| 17 to 19 | Informational | Sizes the blast radius. Row 19 is a D-17 read-only look and triggers no action |

## Evidence for DR-00, available before any Preview result

Analysis of the **baseline** build (`git show HEAD:src/lib/admin/media-actions.ts` and `media-constants.ts`), read-only. It is reasoning from source, not an observed test.
- The old build allows only `image/jpeg`, `image/png` and `image/webp`, and `bucketForMimeType` sends every one of them to `media-public` regardless of role. The storage path is `uploads/<uuid>.<extension taken from the filename as typed>`.
- **Contributors and editors, database-first (after M8):** the signed-upload URL is requested on `media-public`, where INSERT is now administrator-only. The old code's own comment says creating the URL needs the INSERT permission, so the upload should fail at the first step. Unverified: whether the check happens at URL creation or at use, and whether an already-issued token is still honoured after M8 (the repository lists both as untested). If honoured, an object lands in `media-public` with no `media` row, which the 24-hour cleanup covers only for flat `uploads/` paths.
- **Administrators, database-first:** the upload goes through, but completion inserts a `public` row whose path must match `uploads/<lowercase-uuid>.(jpg|png|webp)` and whose extension must agree with the MIME type (M7R, D-18, administrators included). A file named `photo.JPG`, `.jpeg` or `.PNG`, or whose MIME type disagrees with its extension, fails with a check violation and leaves an orphaned object. A lowercase `.jpg`, `.png` or `.webp` of matching type succeeds.
- Reads, the Gallery and published pages are unaffected by the old build in either order.

So database-first looks fail-closed for the three non-admin roles, with a partial administrator-upload failure by file extension, which fits an announced upload pause (DR-17). What it still needs, none of which is authorised: observing this on Preview, how fast the application can be promoted after M8, and the owner's tolerance for a short upload outage.

## What the pre-check can and cannot tell DR-00

It can tell: which migrations Preview already has, whether the trigger and helper functions match the repository, whether M6 can apply, the starting policy fingerprints, and the amount of media involved. It cannot tell: whether the old build fails closed, whether an issued token survives M8, or how long a promotion takes. Those need a Preview behaviour test, which is a separate authorisation.
