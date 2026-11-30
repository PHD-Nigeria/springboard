# RC2 Stage 1 decision-and-roles record

Date prepared: 2026-11-28. **Every decision is OPEN and every role is UNASSIGNED.** The "Recommendation" in each entry is Claude's technical view for the owner to weigh; it is not a decision, and nothing here is approved until the "Your decision" and "Approval/status" fields are completed by the release owner. No implementation file (including M8) has been modified in preparing this record. Overall release status: NO-GO.

**Update 2026-11-30:** DR-00 (DEC-03 kept), DR-19 (roles) and the Stage 2 / A1 row are recorded below from the release owner's statements in chat on 2026-11-30. Every other decision is still OPEN; the owner has said items not closed before release may be closed afterwards, and each of those is to be listed as an accepted risk under the owner's name at the go/no-go. Overall release status remains NO-GO.

How to use: for each entry, write your choice in "Your decision", then set "Approval/status" to APPROVED, DEFERRED (with a named condition) or REJECTED, with approver and date.

Original questions are quoted from the repository where it records them. Where it does not, the entry says so and the owner must state the question; I have not invented any.

## Already recorded (reference only, not reopened here)

D-1 (public write admin-only, no path test), D-2 (four-hour F-01 bound), D-18 (path contract, Option A), D-19 (private-media warning), D-20 (usage checker not extended for RC2), DEC-03 (application first, then M7R, verify, M8, verify), DEC-07 (navigation redesign in RC2 scope).

## Part 0: release order (decide first; it changes what else must be decided)

### DR-00 / DEC-03: application first, or database first?

- **Original question (repository, DEC-03):** application first, then M7R, verify, M8, verify. That order creates the F-01 window (bounded at four hours, D-2) because the old policies stay in force until M8 is verified.
- **Options:** (a) Keep DEC-03: application first, with the F-01 window, D-15 and the timed rehearsal. (b) Database first: M7R, verify, M8, verify, then promote the application immediately after, with an editorial upload pause across the gap. (c) Decide after the Preview pre-checks and the Preview rehearsal.
- **Recommendation:** lean (b), conditional on Preview confirming the old build fails closed. Reasoning: the repository's own analysis says an old build run after M7R and M8 cannot write images to `media-public` for non-admins, so uploads fail rather than leak. Option (b) trades a short, announced upload outage for no security exposure window, and would remove D-15, the timed four-hour rehearsal and most of blocker B6. That behaviour is documented reasoning only; it has not been observed. The path contract (D-18) also binds administrators on public rows, so an old build's uploads might fail for administrators too, not only contributors.
- **Consequences and risks:** (b) means the application must be promoted promptly after M8 verification. If promotion fails, uploads stay failing (closed) until it is fixed or the migrations are rolled back, which restores the weaker policies. (a) means that if the window overruns, F-01 stays open. The release notes say the application must never be rolled back while M7R or M8 is applied; that rule holds under both options.
- **Local behavioural evidence (added 2026-11-28; local disposable Supabase stack with M7R and M8 applied; NOT Preview, NOT Production):** run `98b9c6bc` of `scripts/rc2-local-storage-behavioural-test.mjs`, exit code 0, cleanup verified (no test-created object, row or identity remains; seven objects removed from `media-public`, three from `media-private`, every removal response confirmed). It reproduces the baseline application's Storage and database calls with the real supabase-js client; it does not run the application, a browser or the Server Actions.
  - **Observed, administrator, baseline flow on `media-public`:** A1 `.jpg`, A2 `.png`, A3 `.webp` (matching type): upload accepted, media row inserted. A4 `.JPG`, A5 `.jpeg`, A6 `.PNG`, A7 `.jpg` declared image/png, A8 `.png` declared image/jpeg: upload accepted by Storage, then the media row insert was **rejected by the database (23514, "Media must be stored as uploads/<lowercase-uuid>.<jpg|png|webp>, with the extension matching the file type")**. The object remained after the failed completion; the baseline's own rollback (`remove` as the administrator) removed it every time (`removalConfirmed=true`; absent afterwards). A9 `.mp4`/video/mp4 (Storage layer only): accepted. A10 `.jpg`/text/plain: rejected by the bucket (415, "mime type text/plain is not supported").
  - **Observed, contributor, editor, viewer:** N1, N4, N7 (contributor, editor, viewer; `media-public`, baseline): signed-URL creation denied, 403 "new row violates row-level security policy", no token issued. N2, N5 (contributor, editor; `media-private`, contract name): token issued, upload accepted. N8 (viewer, same request): denied. N3, N6, N9 (`media-private`, old-style `.JPG` name): denied for all three.
  - **Observed, tokens:** C1: a token issued while the user was an administrator was used after that user was demoted to viewer; the upload was accepted. C2: an administrator's token used by a client with no session: accepted. C3: the same token a second time: rejected, 409 "The resource already exists".
  - **Observed, existing media (seeded by the test with the service role):** D1 anon GET of a public object by its public URL: HTTP 200. D2 anon sees the public media row: 1 row. D3 anon GET of a private object through the public URL: HTTP 400. D4 anon sees the private media row: 0 rows. D5 contributor `createSignedUrl` on the private object: issued. D6 viewer: denied, 404 "Object not found".
  - **Inferences (reasoning from the observations and the source, not observed):** (i) a token that survives a role change, while the same viewer role is refused at URL creation (N7), suggests the token is accepted at upload without re-checking the INSERT policy; this is **not yet proof that a token issued before M8 survives M8**, because no policy was changed and no token issued before M8 was tested. (ii) If such a token does survive, a non-administrator holding one could place an object in `media-public` after M8; the baseline completion would then be refused by the trigger and its rollback would be refused by the delete policy, leaving an unreferenced public object that, per the repository's documentation (not tested here), only the existing cleanup cron removes. (iii) Real phone and camera files may often carry uppercase or `.jpeg` extensions, so administrator uploads from the baseline build could commonly fail at the save step during a database-first gap; how common is not known.
  - **Remains unverified:** survival of a token issued before M8 across the M8 policy change (needs the rollback rehearsal, action A5); the actual signed-upload token lifetime (not measured; not inferred from any repository comment); behaviour on Preview; behaviour of the real browser and Server Actions.
  - This evidence does not change the recommendation above, does not approve option (b), and does not alter DEC-03. The Preview pre-check results are still outstanding and are not marked complete.
- **Update 2026-11-30, environment findings (read-only):**
  - **Production** (Supabase project "SPRINGBOARD PROJECT", org PHD NIGERIA LIMITED, eu-west-1, Free plan, so no scheduled backups; Postgres 17.6, matching the local stack): the read-only pre-check and storage-detail queries show it at the original baseline. M1 to M9 are absent. No `edition-pdfs` bucket exists, so the edition-PDF exposure fixed by M5 exists on Preview only. The eight media policies are in their original form, so F-01 is live in principle. Counts: 42 public media rows and 1 private, no orphans; bucket settings match the intended ones. `profiles` holds 2 accounts, both administrators, so F-01 has no practical exposure today. `prevent_media_bucket_change` carries hash `5af0e33e...` from migration `20260814010000`, which is expected.
  - **Preview** (separate project `springboard-preview`, separate organisation, eu-north-1, Postgres 17.11): Vercel Preview `NEXT_PUBLIC_SUPABASE_URL` was confirmed to point at the Preview project; the live site embeds the Production reference. The earlier Preview pre-check results belong to the Preview project. Preview apply of M5 to M9 and the real-browser tests have NOT been done.
  - **Known defect:** row 7 of `supabase/verification/rc2_preview_precheck_readonly.sql` gives a false "consistent with M5"; use the storage-detail query for the real M5 state. Not fixed.
- **Your decision:** (a) Keep DEC-03: application first, then M7R, verify, M8, verify, with the F-01 window bounded at four hours (D-2) and the timed rehearsal. Chosen by the release owner in chat, 2026-11-30.
- **Approval/status:** APPROVED | Approver: Uche Obilom (release owner), stated in chat | Date: 2026-11-30. Approval covers the order only; it authorises no write to Preview or Production.

## Part A: process decisions

### DR-01 / D-15: F-01 stop procedure

- **Original question (repository):** what is the pre-agreed stop procedure if the four-hour window from promotion of the approved SHA to a passing M8 verification expires? Recorded constraints: the release is declared incomplete, F-01 stays open, no new execution channel, no automatic rollback. The procedure text "is still an open decision" (path-contract document section 4).
- **Options:** (a) Hold: remain in the current state, keep F-01 open, notify named people, resume in a later authorised window. (b) Rollback in the documented order (M8 rollback, M7R rollback, application last) on the rollback authority's written instruction. (c) Hold plus a compensating operational control, such as asking contributors and editors to stop uploading, with no technical change.
- **Recommendation:** (a), with (c) as an announcement only, and any rollback only on explicit written instruction from the rollback authority. Reasoning: rolling back M8 restores the original, weaker Storage policies, so it widens the F-01 exposure rather than closing it; completing forward is the only path that closes F-01. The text should also fix who decides, when the next decision point is, and who is notified.
- **Consequences and risks:** F-01 (contributor-and-above UPDATE in both media buckets and INSERT into `media-public`) can remain open past four hours. Without the text, the people running the window must improvise under time pressure.
- **Your decision:** ______________________
- **Approval/status:** OPEN | Approver: ________ | Date: ________

### DR-02 / D-16: Production verification method

- **Original question (repository):** how are M7R and M8 verified on Production? Recorded: the read-only verification scripts must run in the same environment the migrations were applied to, by the executor and checked by a second person. They prove catalogue state, not behaviour (the SQL editor bypasses RLS and the trigger), so they do not replace the real-account behaviour tests planned for Preview (path-contract document section 7).
- **Options:** (a) Executor runs the read-only scripts in the same channel used to apply; an independent verifier checks every row for pass and the output is saved, with secrets excluded. (b) Executor and verifier each run them separately. (c) Verifier observes live without a saved output.
- **Recommendation:** (a) or (b), never (c). Reasoning: the scripts are read-only and already produce an explicit pass column; a saved output is the only evidence that survives the window, and independence is what makes it a check.
- **Consequences and risks:** depends on DR-19 (executor and verifier being different people) and on the Production channel existing and being named. Unsaved verification cannot support a later audit.
- **Your decision:** ______________________
- **Approval/status:** OPEN | Approver: ________ | Date: ________

### DR-03 / D-5: M8 lock timeout (and execution channel)

- **Original question (repository, M8 header):** whether to add `set local lock_timeout` to M8 is an open execution-channel decision; a commented line `-- set local lock_timeout = '5s';` is left "NOT ACTIVE: decide under D-5 after a Preview rehearsal."
- **Options:** (a) Leave unset permanently. (b) Enable `5s` now. (c) Enable a different value. (d) Keep M8 unchanged until the Preview rehearsal, then decide.
- **Recommendation:** (b), decided now. Reasoning: M8 runs in one transaction, so a lock timeout makes a blocked run abort with no change and can simply be retried, which is safer inside a four-hour exposure window than waiting indefinitely. Option (d) is what the file itself says, but it would change M8 after the SHA is frozen and after the local rehearsal, forcing another freeze and rehearsal. I have not verified the exact lock level these statements take on `storage.objects`; the Preview rehearsal can measure it.
- **Consequences and risks:** (b) requires an authorised edit to M8 (currently frozen), then re-running the M8 local tests, rollback rehearsal and verification before Stage 2 evidence counts. A timeout abort during the window consumes time. (a) risks an unbounded wait. (d) adds an extra cycle.
- **Your decision:** ______________________
- **Approval/status:** OPEN | Approver: ________ | Date: ________

### DR-04 / D-3: Administrator default bucket and confirmation

- **Original question (repository):** "administrator default bucket and confirmation". Current behaviour: the upload screens send a `public` preference, which the server honours only for administrators; with no preference the server uses private.
- **Options:** (a) Keep as is for RC2. (b) Make private the admin default, with an explicit confirmed step to publish. (c) Keep public default but add a confirmation dialog.
- **Recommendation:** (a) for RC2, revisit (b) later. Reasoning: it needs no code change, matches the approved rule that an administrator's direct public upload counts as publication approval, and changing it now would restart application validation.
- **Consequences and risks:** an administrator can publish a photograph to the public Gallery by accident, with no confirmation. Limited to administrators.
- **Your decision:** ______________________
- **Approval/status:** OPEN | Approver: ________ | Date: ________

### DR-05 / D-21: Warn on contributor draft saves
### DR-06 / D-22: Acknowledgement tied to a content version
### DR-07 / D-23: Audit-log record of the acknowledgement

- **Original questions (repository):** D-21, warn on contributor draft saves; D-22, tie the acknowledgement to a content version and repeat it on later edits; D-23, record the acknowledgement in the audit log. All three are "not decided and not implemented". Today the acknowledgement is tied to the exact set of private media referenced at that moment, and is not logged.
- **Options (each):** (a) Accept the current behaviour for RC2 and defer. (b) Authorise implementation before release. (c) Authorise implementation after release.
- **Recommendation:** (a) or (c) for all three; consider D-23 first if you need a record of who confirmed publishing content that references private media. Reasoning: the D-19 warning is an editorial aid, not a security control; it never blocks publishing; adding any of these means application changes and a new validation cycle.
- **Consequences and risks:** D-21, a contributor's draft can reference private media without a warning (the warning still appears when the content is published). D-22, an acknowledgement is not tied to a version, though a changed set of private media triggers a new warning. D-23, acknowledgements are unlogged.
- **Your decisions:** D-21 ______ | D-22 ______ | D-23 ______
- **Approval/status:** OPEN | Approver: ________ | Date: ________

### DR-08 to DR-13: D-7/D-11, D-8, D-10, D-12, D-13, D-25

- **Original question:** **not recorded in the repository.** The documents list D-7/D-11, D-8, D-10, D-12 and D-13 only as "unchanged" and do not mention D-25.
- **Options / recommendation / consequences:** cannot be stated without the question. I will not guess.
- **What the owner provides for each:** the question in one line, the decision, or a written deferral with a named condition.

| ID | Question (owner states) | Your decision | Status |
|---|---|---|---|
| D-7 / D-11 | ______ | ______ | OPEN |
| D-8 | ______ | ______ | OPEN |
| D-10 | ______ | ______ | OPEN |
| D-12 | ______ | ______ | OPEN |
| D-13 | ______ | ______ | OPEN |
| D-25 | ______ | ______ | OPEN |

## Part B: release scope and content decisions

### DR-14 / D-17: Public-media inventory

- **Original question (repository):** when is the read-only inventory of public media done? Recorded: it is "approved as a future activity (D-17)" and mandatory before any media demotion, movement or deletion. RC2 moves and deletes nothing.
- **Options:** (a) Not an RC2 gate; recorded as a condition before any media change, plus a read-only look for objects without a `media` row after M8. (b) Make it an RC2 gate.
- **Recommendation:** (a). Reasoning: RC2 changes no existing media, so the inventory protects future actions, not this release.
- **Consequences and risks:** existing public photographs stay public and Gallery visibility is unchanged. Someone must remember the condition before any later media change.
- **Your decision:** ______________________
- **Approval/status:** OPEN | Approver: ________ | Date: ________

### DR-15 / RR-01: PDF retention and versioning

- **Original question (repository):** accept no formal PDF versioning or guaranteed retention in RC2 (M9 versioning deferred by owner decision). Replaced or detached PDFs remain in Storage by observed behaviour only.
- **Options:** (a) Accept for RC2 and record the sign-off. (b) Require an interim control before release.
- **Recommendation:** (a). Reasoning: the repository already records it as an accepted limitation; nothing technical stops an administrator deleting an old object, which the sign-off should state.
- **Consequences and risks:** historical PDFs are not guaranteed to be retained.
- **Your decision:** ______________________
- **Approval/status:** OPEN | Approver: ________ | Date: ________

### DR-16: Edition PDFs and release gating

- **Original question (repository):** the edition PDFs (title, period, cover) have not been supplied; are they a release gate? Upload must not happen before migration 5 is applied.
- **Options:** (a) Content task after release, not a gate. (b) Gate: no GO until supplied and uploaded.
- **Recommendation:** (a). Reasoning: they are content, not a security control, and uploading before migration 5 is unsafe.
- **Consequences and risks:** the Archive launches without PDFs until they are uploaded.
- **Your decision:** ______________________
- **Approval/status:** OPEN | Approver: ________ | Date: ________

### DR-17: Editorial upload pause around promotion

- **Original question (repository, recommendation only):** whether to announce a short editorial pause on uploads around application promotion (at least the signed-URL lifetime; two hours is described as a safe minimum, though that lifetime is a code comment, not a verified value).
- **Options:** (a) Announce the pause. (b) No pause; uploads that fail are retried.
- **Recommendation:** (a). Reasoning: it reduces in-flight uploads that would otherwise fail or leave an unreferenced object, without any permission or code change.
- **Consequences and risks:** a short interruption for contributors and editors. Without it, in-flight uploads can fail or leave objects the daily cleanup does not cover.
- **Your decision:** ______________________
- **Approval/status:** OPEN | Approver: ________ | Date: ________

## Part C: release SHA and role rules

### DR-18: Release SHA plan (B7)

- **Question:** how do navigation commit `8e633c0` and the RC2 work become one release SHA? Facts (read-only Git): HEAD of the RC2 branch is the baseline `c9d3870`; `8e633c0` has the baseline as its parent and exists only on `feature/final-release-additions`; DEC-07 says it is preserved unchanged. Git actions are performed by you or the repository maintainer, not by Claude.
- **Options:** (a) Advance the RC2 branch to `8e633c0` first (no rewrite is needed because its parent is the baseline), then commit the RC2 work on top in reviewable groups: application code, migrations with rollbacks and verification, tests and scripts, documentation. (b) Commit the RC2 work first, then merge the feature branch. (c) Cherry-pick `8e633c0`.
- **Recommendation:** (a). Reasoning: it keeps the navigation commit unchanged and makes the RC2 diff reviewable against it. Also decide whether the two UTF-16 verification outputs at the repository root are committed under `docs/release/evidence/` or excluded, and repeat the clean-checkout validation on the final SHA.
- **Consequences and risks:** the existing Windows results do not cover the navigation commit (the readiness document says its checks exclude it), so they must be repeated on the frozen SHA.
- **Status note 2026-11-30:** HEAD is still the baseline `c9d3870` and all RC2 work is uncommitted. The owner chose "I prepare the commit, you review": Claude prepares a local commit (no push) and the owner reviews it before any Git write is made. The release SHA is not frozen yet.
- **Your decision:** ______________________
- **Approval/status:** OPEN | Approver: ________ | Date: ________

### DR-19: Role independence rules

- **Question:** may one person hold more than one role?
- **Options:** (a) Executor and verifier must be different people; other roles may be combined. (b) All roles held by different people. (c) No restriction.
- **Recommendation:** (a) at minimum. Reasoning: independent verification is what turns the verification output into a check.
- **Consequences and risks:** (c) leaves the same person applying and approving their own work; (b) may exceed available staff for a four-hour window.
- **Your decision:** (c) No restriction, by the owner's decision of 2026-11-30: the release owner and Claude together act as migration executor, verifier and release approver (Claude advises and prepares; the owner approves each write and enters all credentials and 2FA codes). The evidence is therefore self-verified, not independently verified.
- **Approval/status:** APPROVED as an ACCEPTED RISK | Approver: Uche Obilom (release owner), stated in chat | Date: 2026-11-30. Residual risk: no second person has checked the work; the same people apply and approve it.

## Part D: roles (R-01 to R-04 held jointly per DR-19; others unassigned)

| ID | Role | Responsibility | Assigned person | Status |
|---|---|---|---|---|
| R-01 | Release approver | GO/NO-GO and stage authorisations | Uche Obilom, with Claude advising | ASSIGNED 2026-11-30 (self-verified, see DR-19) |
| R-02 | Migration executor | Applies migrations in the approved order | Uche Obilom, with Claude advising | ASSIGNED 2026-11-30 (self-verified, see DR-19) |
| R-03 | Independent verifier | Checks verification output and behaviour tests | Uche Obilom, with Claude advising | ASSIGNED 2026-11-30 (self-verified, see DR-19) |
| R-04 | Rollback authority | Gives written rollback instruction if one is ever authorised | Uche Obilom, with Claude advising | ASSIGNED 2026-11-30 (self-verified, see DR-19) |
| R-05 | Preview environment owner | Vercel and staging Supabase; evidences credential separation | ______ | UNASSIGNED |
| R-06 | Production environment owner | Vercel and live Supabase | ______ | UNASSIGNED |
| R-07 | Service-key custodian (RR-03) | Custody of service-role keys and restricted dashboard access | ______ | UNASSIGNED |
| R-08 | Content owner | Edition PDFs, Gallery inventory input | ______ | UNASSIGNED |

## Part E: stage authorisations (Stage 2 partly given; Stages 3 and 4 not given)

| Stage | Scope | Authorised by | Date | Status |
|---|---|---|---|---|
| Stage 2 | Freeze SHA; repeat Windows validation; local rollback/reapply rehearsal; optional edition PDF test rerun | Uche Obilom (chat) | 2026-11-30 | PARTLY DONE: local rollback/reapply rehearsal (A1) executed and passed 2026-11-30, evidence in `docs/release/evidence/a1-20261130/`; SHA freeze and Windows re-validation pending |
| Stage 3 | Preview: read-only pre-checks, apply and verify, behaviour tests, timed rehearsal | ______ | ______ | NOT AUTHORISED |
| Stage 4 | Production | ______ | ______ | NOT AUTHORISED |

## Ordering note

DR-00 first. If you choose option (b), DR-01 (D-15), the timed rehearsal and blocker B6 largely fall away, and the Preview rehearsal instead checks that the old build fails closed.

If DR-03 is decided in favour of enabling a lock timeout, M8 must be edited under a specific authorisation before Stage 2, and its local tests, rollback rehearsal and verification repeated. If DR-03 is decided as option (d), M8 stays frozen, and a later change reopens Stage 2.
