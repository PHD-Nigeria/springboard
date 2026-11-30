# RC2 closure plan

Date: 2026-11-28. Overall status: **NO-GO** until every required gate below is satisfied. This plan authorises nothing; each stage needs the release owner's explicit approval.

Basis: the script diagnostic (`rc2-b2-b9-diagnostic-report.generated.md`: PASS 8, BLOCKED 30, UNVERIFIED 11) compared with the manual report (`rc2-b2-b9-diagnostic-report.md`). Statuses agree on every shared item. The 41 non-PASS items reduce to six root causes, and Stage 1 is deliberately done first because its outcomes can change what Stage 2 runs.

## Revised strategy (agreed 2026-11-28)

Front-load the unknowns instead of the paperwork.

- **Track P, starts now, runs in parallel with Stage 1:** the read-only Preview pre-checks, using `supabase/verification/rc2_preview_precheck_readonly.sql` (one SELECT; credential separation is evidenced separately by the Preview owner from the Vercel and Supabase settings). Needs only the owner's authorisation and one person with Preview access. It reports migration and object state, live trigger and helper hashes, duplicate `pdf_path` groups, policy fingerprints, bucket configuration and counts. The script has not been executed yet.
- **Stage 1 as one timed session**, with `rc2-stage1-decision-record.md` as the agenda. DR-00 (release order, DEC-03) is decided first, because choosing database-first removes D-15, the timed four-hour rehearsal and most of B6.
- Then Stage 2 (freeze SHA, local rehearsal), Stage 3 (Preview apply and verify, behaviour tests; the pre-checks have moved to Track P), Stage 4 (Production).
- From here the deliverables are your recorded decisions and evidence runs, not further analysis.

## Comparison notes

- Granularity differs: the script has one row per role (8) and per decision (12); the manual report consolidates.
- Uncommitted paths: 43 in the script run, 39 earlier (new files were added in between).
- The script calls D-7, D-8, D-10, D-12 and D-13 "open" because they appear once in an "unchanged" list. The repository gives no question text for them. D-25 is not mentioned at all.
- The secret-pattern scan passed for two narrow patterns in release documents and verification outputs. It is not a security audit.

## Root causes and dependencies

| Root cause | Items it explains |
|---|---|
| Owner decisions | B4-01, B4-02, B6-03, B2-07, B5 (D-3, D-5, D-7, D-8, D-10, D-11, D-12, D-13, D-21, D-22, D-23, D-25), B9-04, B9-05, B9-06 |
| No named roles | B8-01 to B8-08, B6-04 |
| No frozen release SHA | B7-03, B7-04 |
| Local rehearsal never run | B2-04, B2-05, B9-02 |
| No Preview evidence | B3-01, B3-02, B3-04, B3-05, B2-06, B9-03, B6-01, B6-02 |

Ordering constraints: D-5 first (un-commenting `lock_timeout` changes the M8 file, so the SHA and rehearsal must follow it); roles before Preview; D-15 and roles before the timed rehearsal; SHA frozen before the rehearsal so evidence ties to the release code.

## Stage 1: one decision-and-roles record (no access needed; closes 28 of 41)

Produce one repository document containing:

1. D-15 stop-procedure text and D-16 Production verification method.
2. D-5, including the M8 `lock_timeout` (a value, or approval to leave it unset).
3. D-3, D-21, D-22, D-23: accept as is for RC2, defer, or authorise implementation.
4. For D-7/D-11, D-8, D-10, D-12, D-13, D-25: the owner states the question and the decision, or defers in writing (the repository does not hold the questions).
5. B9 reclassifications, the owner's call: public-media inventory (D-17), RR-01 retention limitation and edition PDF supply become recorded post-release conditions or remain gates. RC2 moves and deletes no media, and RR-01 is already accepted.
6. Eight named roles: release approver, migration executor, independent verifier, rollback authority, Preview environment owner, Production environment owner, service-key custodian (RR-03), content owner. The owner decides whether any person may hold more than one role; executor and verifier independence is the owner's decision.
7. The navigation-commit and release-SHA plan (how `8e633c0` and the RC2 work become one commit).

Closes: B4 (2), B5 (12), B6-03, B6-04, B8 (8), B2-07, B9-04, B9-05, B9-06.

## Stage 2: local execution (owner authorisation; no Preview)

1. Freeze the release SHA (Git action by the owner or repository maintainer; not performed by Claude).
2. Repeat the clean-checkout validation on it: `npx next typegen`, `npm run lint`, `npm run typecheck`, `npm run build`.
3. Run the rollback and reapply rehearsal on the local stack (`migration-rollback-and-rerun.md` section 7): M8 rollback, expected failing rows, M7R rollback, reapply M7R then M8, final verification.
4. Optionally rerun the edition PDF and PDF-path-unique SQL tests on the genuine local Supabase stack.

Closes: B7-03, B7-04, B2-04, B2-05, B9-02.

## Stage 3: one Preview authorisation (named executor and verifier from Stage 1)

1. Read-only pre-checks (moved to Track P and run earlier): credential separation (Vercel and Supabase settings, supplied by the Preview owner), migration state, live `prosrc` md5 hashes, duplicate `pdf_path` query. Re-run immediately before applying anything.
2. Apply and verify in the DEC-03 order (migrations 1 to 7, approved build, M7R then verify, M8 then verify).
3. Real-account tests: signed-upload token behaviour, Storage `remove()` response shape, `createSignedUrl` authorisation, signed-out pass.
4. Timed M7R-then-M8 rehearsal against the four-hour F-01 window, using the D-15 procedure.

Closes: B3-01, B3-02, B3-04, B3-05, B2-06, B9-03, B6-01, B6-02.

## Stage 4: Production (not one of the 41 items)

Separate written approval by the release approver; execution and verification per D-16. Earliest possible GO is after this approval, and only if Stages 1 to 3 closed cleanly.

## What each item needs

| Needs | Items |
|---|---|
| Owner approval only | Stage 1 decisions and reclassifications; authorisation of Stages 2 to 4 |
| Named personnel | The eight roles; a Preview owner to evidence credential separation; the content owner for PDFs and the inventory |
| Local work after authorisation | B2-04, B2-05, B9-02, B7-03, B7-04 |
| Preview access | B3-01, B3-02, B3-04, B3-05, B2-06, B9-03, B6-01, B6-02 |
| Production access | None of the 41 items |
