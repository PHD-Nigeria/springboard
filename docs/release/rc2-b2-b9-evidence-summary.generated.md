# RC2 B2-B9 evidence summary (script-generated)

Generated 2026-11-28. Branch 'release/rc2-security-remediation', HEAD c9d3870, 43 uncommitted paths.

## Checked evidence (PASS)
- B7-01: HEAD equals the baseline SHA c9d3870 on branch 'release/rc2-security-remediation'. [git rev-parse HEAD]
- B7-02: Navigation commit 8e633c0 exists; its parent is c9d3870; baseline is its ancestor: True. [git cat-file / rev-parse / merge-base]
- B2-01: All six rollback scripts exist. [file existence]
- B2-02: M7R forward verification output: 7 rows pass, 0 fail (local disposable Supabase stack, forward state only). [m7r-verification-local.txt]
- B2-03: M8 forward verification output: 12 rows pass, 0 fail (local disposable Supabase stack, forward state only). [m8-verification-local.txt]
- B3-03: Read-only M7R and M8 verification scripts exist (usable later against Preview; not run there). [file existence]
- B9-01: M8 verification shows the four edition_pdfs policies present and matching their repository definitions after M8 on the local stack. [m8-verification-local.txt]
- S-01: No JWT-shaped strings or password-bearing connection strings found in release documents or verification output. [regex scan (counts only)]

## Not evidence (UNVERIFIED, BLOCKED, FAIL)
- B7-03 BLOCKED: Navigation commit is NOT contained in HEAD (present on: feature/final-release-additions, remotes/origin/feature/final-release-additions). Owner must decide how it joins the release SHA.
- B7-04 BLOCKED: 43 modified/untracked paths: the RC2 work is not committed, so no frozen release SHA exists.
- B2-04 UNVERIFIED: No output from an executed M8 rollback, M7R rollback, reapplication or post-reapply verification exists. The procedure is documented (migration-rollback-and-rerun.md section 7) but has not been rehearsed.
- B2-05 UNVERIFIED: Rollbacks for migrations 1-7 were not rehearsed on the genuine local Supabase stack.
- B2-06 UNVERIFIED: M7/M7R md5 guards were computed from file text; never compared with a live database prosrc (line endings unknown).
- B2-07 BLOCKED: M8 lock_timeout line is commented out; D-5 undecided.
- B3-01 BLOCKED: Preview/Production credential separation is documented as "not verifiable from this session"; no Preview project reference or record of its migration state exists in the repository.
- B3-02 UNVERIFIED: Preview migration state (which of the nine migrations are applied) is unknown.
- B3-04 UNVERIFIED: A Preview verification procedure is documented for edition PDFs only; none for media/Gallery uploads, signed-upload tokens or the Storage remove() response shape.
- B3-05 BLOCKED: Real Storage behaviour (signed upload tokens, remove() response, createSignedUrl authorisation) is untested anywhere.
- B4-01 BLOCKED: D-15 (F-01 stop-procedure text) is recorded as open and not approved.
- B4-02 BLOCKED: D-16 (Production verification method) is recorded as open and not approved.
- B5-D-3 BLOCKED: D-3 is open; the repository mentions it 1 time(s).
- B5-D-5 BLOCKED: D-5 is open; the repository mentions it 1 time(s).
- B5-D-7 BLOCKED: D-7 is open; the repository mentions it 1 time(s).
- B5-D-8 BLOCKED: D-8 is open; the repository mentions it 1 time(s).
- B5-D-10 BLOCKED: D-10 is open; the repository mentions it 1 time(s).
- B5-D-11 BLOCKED: D-11 is open; the repository mentions it 1 time(s).
- B5-D-12 BLOCKED: D-12 is open; the repository mentions it 1 time(s).
- B5-D-13 BLOCKED: D-13 is open; the repository mentions it 1 time(s).
- B5-D-21 BLOCKED: D-21 is open; the repository mentions it 1 time(s).
- B5-D-22 BLOCKED: D-22 is open; the repository mentions it 1 time(s).
- B5-D-23 BLOCKED: D-23 is open; the repository mentions it 1 time(s).
- B5-D-25 UNVERIFIED: D-25 is not mentioned in the release documents; its question and status are not recorded in the repository.
- B6-01 UNVERIFIED: Four-hour bound and sequence are recorded (promotion, M7R, verify, M8, verify) only as a decision record; nothing proves the sequence fits.
- B6-02 UNVERIFIED: No timed rehearsal exists for M7R apply + verify + M8 apply + verify.
- B6-03 BLOCKED: Stop conditions beyond "declare incomplete, F-01 stays open, no new channel, no automatic rollback" depend on D-15, which is not approved.
- B6-04 BLOCKED: Staffing (executor, verifier, approver reachable for the whole window) cannot be confirmed: no role is assigned (see B8).
- B8-01 BLOCKED: Release approver (GO/NO-GO): no assignment or approval record exists in the repository.
- B8-02 BLOCKED: Migration executor: no assignment or approval record exists in the repository.
- B8-03 BLOCKED: Independent verifier: no assignment or approval record exists in the repository.
- B8-04 BLOCKED: Rollback authority: no assignment or approval record exists in the repository.
- B8-05 BLOCKED: Preview environment owner (Vercel + Supabase): no assignment or approval record exists in the repository.
- B8-06 BLOCKED: Production environment owner: no assignment or approval record exists in the repository.
- B8-07 BLOCKED: Service-key custodian (RR-03): no assignment or approval record exists in the repository.
- B8-08 BLOCKED: Content owner (edition PDFs, Gallery inventory): no assignment or approval record exists in the repository.
- B9-02 UNVERIFIED: Edition PDF policy and PDF-path-unique tests are documented as run on scratch PostgreSQL 16 with stubs only, not on the genuine local Supabase stack.
- B9-03 UNVERIFIED: The duplicate pdf_path pre-check has not been run on Preview data.
- B9-04 BLOCKED: Read-only public-media inventory (D-17) not performed; mandatory before any media demotion, movement or deletion. RC2 performs none.
- B9-05 UNVERIFIED: RR-01 accepted: no PDF versioning or retention guarantee; replaced or detached PDFs stay in Storage only by observed behaviour.
- B9-06 BLOCKED: Edition PDFs with title, period and cover have not been supplied.

Owner-reported results with no artefact in the repository (SQL suites, Windows lint/typecheck/build) are not counted here.

## Local Storage behavioural test (added 2026-11-28; local disposable stack only)

- **Scope:** `scripts/rc2-local-storage-behavioural-test.mjs`, run `98b9c6bc`, against the local Supabase API at `127.0.0.1:20321` with M7R and M8 applied. This is **not** a Preview or Production test, and Preview pre-check results have not been received.
- **Exit code:** 0 (complete). Console output and results are saved under `docs/release/evidence/` (`rc2-local-storage-behavioural-console-20261128-154451.txt`, `rc2-local-storage-behavioural-results-98b9c6bc.json`); a scan of both found no key- or password-shaped strings.
- **Cleanup:** verified, no test-created object, row or identity remains. Seven objects removed from `media-public` and three from `media-private`, each removal response confirmed; the results file records no leftovers.

### Observed results (exactly as reported)

| Case | Observed |
|---|---|
| A1, A2, A3 | Administrator `.jpg`, `.png`, `.webp`: upload accepted, media row inserted |
| A4 `.JPG`, A5 `.jpeg`, A6 `.PNG`, A7 `.jpg`/image/png, A8 `.png`/image/jpeg | **Upload accepted by Storage, media row rejected by the database, 23514** (path/extension contract). Object remained after the failed completion, then removed by the baseline rollback (`removalConfirmed=true`, absent afterwards) |
| A9 | Administrator `.mp4`/video/mp4, Storage layer only: accepted |
| A10 | Administrator `.jpg`/text/plain, Storage layer only: rejected, 415 "mime type text/plain is not supported" |
| N1, N4, N7 | Contributor, editor, viewer, `media-public` signed URL: denied, 403 row-level security, no token |
| N2, N5 | Contributor, editor, `media-private` contract name: token issued, upload accepted |
| N8 | Viewer, `media-private` contract name: denied, 403 |
| N3, N6, N9 | `media-private` old-style `.JPG` name: denied, 403, all three roles |
| C1 | Token issued while administrator, used after demotion to viewer: upload accepted |
| C2 | Administrator's token used with no session: upload accepted |
| C3 | Same token a second time: rejected, 409 "The resource already exists" |
| D1 | Anon GET of a public object by public URL: HTTP 200 |
| D2 | Anon sees the public media row: 1 row |
| D3 | Anon GET of a private object by public URL: HTTP 400 |
| D4 | Anon sees the private media row: 0 rows |
| D5 | Contributor `createSignedUrl` on the private object: issued |
| D6 | Viewer `createSignedUrl` on the private object: denied, 404 "Object not found" |

Highlights: the administrator completion failures for uppercase extensions, `.jpeg` and MIME mismatches (A4 to A8) are database-trigger rejections after a successful Storage upload; and a token issued before demotion remained usable (C1).

### Inferences (not observed)

- A token accepted after a role change, while that role is refused at URL creation (N7), suggests no INSERT policy check at upload. This is **not proof that a token issued before M8 survives M8**: no policy was changed and no pre-M8 token was tested.
- If such tokens survive, a non-administrator could place an unreferenced object in `media-public` after M8 (completion and its rollback would both be refused); only the existing cleanup cron, per documentation, would remove it.

### Limitations and still unverified

- Survival of a token issued before M8 across the M8 policy change (needs the rollback rehearsal, action A5).
- Actual signed-upload token lifetime: not measured and not inferred.
- Preview behaviour; Preview pre-check results (not received, not complete).
- Behaviour of the real browser and Server Actions: the script reproduces the baseline's Storage and database calls with a real supabase-js client, not the application.
- Local Storage service version may differ from hosted. The seeded "existing media" had no before-and-after M8 comparison.

DR-00 remains OPEN and the release remains NO-GO. Nothing here approves database-first or changes the application-first decision (DEC-03).
