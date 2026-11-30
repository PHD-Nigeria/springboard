# RC2 B2-B9 diagnostic report (script-generated)

Generated 2026-11-28 by scripts/rc2-release-readiness.ps1 (read-only). Counts: PASS=8, BLOCKED=30, UNVERIFIED=11.
Statuses: PASS verified by checked evidence; FAIL demonstrated defect; BLOCKED needs access, approval or external action; UNVERIFIED evidence insufficient.

## B2 - Rollback readiness

- Exact issue: Rollback and reapply procedures exist but have not been executed on the genuine local stack.
- Root cause: Forward apply and tests came first; the rehearsal was never run.
- Required action: Run migration-rollback-and-rerun.md section 7 locally: M8 rollback, check the expected failing rows, M7R rollback, reapply M7R then M8, final verification.
- Owner/approver: Release owner authorises; migration executor runs; verifier checks
- Dependencies: Local Supabase stack running
- Closable without Preview/Production access: Yes

| Finding | Status | Statement | Evidence inspected |
|---|---|---|---|
| B2-01 | PASS | All six rollback scripts exist. | file existence |
| B2-02 | PASS | M7R forward verification output: 7 rows pass, 0 fail (local disposable Supabase stack, forward state only). | m7r-verification-local.txt |
| B2-03 | PASS | M8 forward verification output: 12 rows pass, 0 fail (local disposable Supabase stack, forward state only). | m8-verification-local.txt |
| B2-04 | UNVERIFIED | No output from an executed M8 rollback, M7R rollback, reapplication or post-reapply verification exists. The procedure is documented (migration-rollback-and-rerun.md section 7) but has not been rehearsed. | search for rollback/reapply output files |
| B2-05 | UNVERIFIED | Rollbacks for migrations 1-7 were not rehearsed on the genuine local Supabase stack. | no execution evidence |
| B2-06 | UNVERIFIED | M7/M7R md5 guards were computed from file text; never compared with a live database prosrc (line endings unknown). | rc2-media-path-contract-and-storage-hardening.md section 3 |
| B2-07 | BLOCKED | M8 lock_timeout line is commented out; D-5 undecided. | M8 migration file |

## B3 - Preview readiness

- Exact issue: No Preview environment, migration-state or credential-separation record; real Storage behaviour untested.
- Root cause: Preview access not authorised; no records created.
- Required action: Authorise Preview stage by stage; record Preview project, migration state and env-var separation; run verification and real-account tests.
- Owner/approver: Release owner; Preview environment owner; executor; verifier
- Dependencies: B4, B7, B8
- Closable without Preview/Production access: No

| Finding | Status | Statement | Evidence inspected |
|---|---|---|---|
| B3-01 | BLOCKED | Preview/Production credential separation is documented as "not verifiable from this session"; no Preview project reference or record of its migration state exists in the repository. | final-release-readiness.md |
| B3-02 | UNVERIFIED | Preview migration state (which of the nine migrations are applied) is unknown. | no record |
| B3-03 | PASS | Read-only M7R and M8 verification scripts exist (usable later against Preview; not run there). | file existence |
| B3-04 | UNVERIFIED | A Preview verification procedure is documented for edition PDFs only; none for media/Gallery uploads, signed-upload tokens or the Storage remove() response shape. | edition-pdf-storage-security.md |
| B3-05 | BLOCKED | Real Storage behaviour (signed upload tokens, remove() response, createSignedUrl authorisation) is untested anywhere. | rc2-media-path-contract-and-storage-hardening.md section 5 |

## B4 - D-15 and D-16

- Exact issue: Stop-procedure text and Production verification method are not approved.
- Root cause: Owner decisions pending.
- Required action: Write both texts and approve them in repository documents.
- Owner/approver: Release owner
- Dependencies: B8 (who executes)
- Closable without Preview/Production access: Decision: yes. Rehearsal: needs Preview

| Finding | Status | Statement | Evidence inspected |
|---|---|---|---|
| B4-01 | BLOCKED | D-15 (F-01 stop-procedure text) is recorded as open and not approved. | rc2-media-path-contract-and-storage-hardening.md section 4 |
| B4-02 | BLOCKED | D-16 (Production verification method) is recorded as open and not approved. | rc2-media-path-contract-and-storage-hardening.md section 4 |

## B5 - Open decisions

- Exact issue: Twelve further decisions are unresolved; several have no question text in the repository.
- Root cause: Owner decisions pending.
- Required action: Decide or defer each in writing.
- Owner/approver: Release owner
- Dependencies: None
- Closable without Preview/Production access: Yes

| Finding | Status | Statement | Evidence inspected |
|---|---|---|---|
| B5-D-3 | BLOCKED | D-3 is open; the repository mentions it 1 time(s). | docs/release |
| B5-D-5 | BLOCKED | D-5 is open; the repository mentions it 1 time(s). | docs/release |
| B5-D-7 | BLOCKED | D-7 is open; the repository mentions it 1 time(s). | docs/release |
| B5-D-8 | BLOCKED | D-8 is open; the repository mentions it 1 time(s). | docs/release |
| B5-D-10 | BLOCKED | D-10 is open; the repository mentions it 1 time(s). | docs/release |
| B5-D-11 | BLOCKED | D-11 is open; the repository mentions it 1 time(s). | docs/release |
| B5-D-12 | BLOCKED | D-12 is open; the repository mentions it 1 time(s). | docs/release |
| B5-D-13 | BLOCKED | D-13 is open; the repository mentions it 1 time(s). | docs/release |
| B5-D-21 | BLOCKED | D-21 is open; the repository mentions it 1 time(s). | docs/release |
| B5-D-22 | BLOCKED | D-22 is open; the repository mentions it 1 time(s). | docs/release |
| B5-D-23 | BLOCKED | D-23 is open; the repository mentions it 1 time(s). | docs/release |
| B5-D-25 | UNVERIFIED | D-25 is not mentioned in the release documents; its question and status are not recorded in the repository. | docs/release |

## B6 - F-01 four-hour window

- Exact issue: Window procedure, stop conditions and staffing are not proven.
- Root cause: Depends on B4, B8 and a rehearsal.
- Required action: Rehearse timed M7R+M8 apply and verify on Preview; fix staffing and stop procedure.
- Owner/approver: Release owner; executor; verifier
- Dependencies: B3, B4, B8
- Closable without Preview/Production access: Partly (local timing only)

| Finding | Status | Statement | Evidence inspected |
|---|---|---|---|
| B6-01 | UNVERIFIED | Four-hour bound and sequence are recorded (promotion, M7R, verify, M8, verify) only as a decision record; nothing proves the sequence fits. | rc2-media-path-contract-and-storage-hardening.md section 4 |
| B6-02 | UNVERIFIED | No timed rehearsal exists for M7R apply + verify + M8 apply + verify. | no evidence |
| B6-03 | BLOCKED | Stop conditions beyond "declare incomplete, F-01 stays open, no new channel, no automatic rollback" depend on D-15, which is not approved. | section 4 |
| B6-04 | BLOCKED | Staffing (executor, verifier, approver reachable for the whole window) cannot be confirmed: no role is assigned (see B8). | B8 |

## B7 - Release SHA

- Exact issue: HEAD is the baseline with 43 uncommitted paths; the navigation commit is on another branch.
- Root cause: Work not committed; commit sequence undecided.
- Required action: Owner decides how the nav commit and RC2 work form one commit; freeze the SHA; repeat Windows validation on it.
- Owner/approver: Release owner decides; repository maintainer performs
- Dependencies: None
- Closable without Preview/Production access: Yes

| Finding | Status | Statement | Evidence inspected |
|---|---|---|---|
| B7-01 | PASS | HEAD equals the baseline SHA c9d3870 on branch 'release/rc2-security-remediation'. | git rev-parse HEAD |
| B7-02 | PASS | Navigation commit 8e633c0 exists; its parent is c9d3870; baseline is its ancestor: True. | git cat-file / rev-parse / merge-base |
| B7-03 | BLOCKED | Navigation commit is NOT contained in HEAD (present on: feature/final-release-additions, remotes/origin/feature/final-release-additions). Owner must decide how it joins the release SHA. | git merge-base --is-ancestor; git branch -a --contains |
| B7-04 | BLOCKED | 43 modified/untracked paths: the RC2 work is not committed, so no frozen release SHA exists. | git status --porcelain |

## B8 - Release roles

- Exact issue: No role is formally assigned.
- Root cause: No assignment record exists.
- Required action: Name a person per role and record it with the approvals.
- Owner/approver: Release owner
- Dependencies: None
- Closable without Preview/Production access: Yes

| Finding | Status | Statement | Evidence inspected |
|---|---|---|---|
| B8-01 | BLOCKED | Release approver (GO/NO-GO): no assignment or approval record exists in the repository. | searched docs/release for a roles/approvals record |
| B8-02 | BLOCKED | Migration executor: no assignment or approval record exists in the repository. | searched docs/release for a roles/approvals record |
| B8-03 | BLOCKED | Independent verifier: no assignment or approval record exists in the repository. | searched docs/release for a roles/approvals record |
| B8-04 | BLOCKED | Rollback authority: no assignment or approval record exists in the repository. | searched docs/release for a roles/approvals record |
| B8-05 | BLOCKED | Preview environment owner (Vercel + Supabase): no assignment or approval record exists in the repository. | searched docs/release for a roles/approvals record |
| B8-06 | BLOCKED | Production environment owner: no assignment or approval record exists in the repository. | searched docs/release for a roles/approvals record |
| B8-07 | BLOCKED | Service-key custodian (RR-03): no assignment or approval record exists in the repository. | searched docs/release for a roles/approvals record |
| B8-08 | BLOCKED | Content owner (edition PDFs, Gallery inventory): no assignment or approval record exists in the repository. | searched docs/release for a roles/approvals record |

## B9 - Edition PDFs and existing media

- Exact issue: Edition PDF tests not run on the genuine stack; inventory, duplicate pre-check and PDFs outstanding.
- Root cause: Earlier evidence used scratch PG16 stubs; inventory approved only as future work.
- Required action: Optionally rerun the edition PDF SQL tests on local Supabase (needs approval); run the duplicate pre-check on Preview; supply PDFs; schedule the inventory before any media change.
- Owner/approver: Release owner; content owner; executor
- Dependencies: B3 for Preview checks
- Closable without Preview/Production access: Partly

| Finding | Status | Statement | Evidence inspected |
|---|---|---|---|
| B9-01 | PASS | M8 verification shows the four edition_pdfs policies present and matching their repository definitions after M8 on the local stack. | m8-verification-local.txt |
| B9-02 | UNVERIFIED | Edition PDF policy and PDF-path-unique tests are documented as run on scratch PostgreSQL 16 with stubs only, not on the genuine local Supabase stack. | edition-pdf-storage-security.md |
| B9-03 | UNVERIFIED | The duplicate pdf_path pre-check has not been run on Preview data. | edition-pdf-storage-security.md |
| B9-04 | BLOCKED | Read-only public-media inventory (D-17) not performed; mandatory before any media demotion, movement or deletion. RC2 performs none. | rc2-media-path-contract-and-storage-hardening.md section 5 |
| B9-05 | UNVERIFIED | RR-01 accepted: no PDF versioning or retention guarantee; replaced or detached PDFs stay in Storage only by observed behaviour. | edition-pdf-storage-security.md |
| B9-06 | BLOCKED | Edition PDFs with title, period and cover have not been supplied. | final-release-readiness.md |

## Cross-cutting
- S-01 PASS: No JWT-shaped strings or password-bearing connection strings found in release documents or verification output.

Overall: NO-GO while any BLOCKED or FAIL finding remains. This script cannot grant GO.
