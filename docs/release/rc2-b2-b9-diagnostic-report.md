# RC2 B2-B9 diagnostic report

Date: 2026-11-28. Produced by Claude from direct inspection of the repository, read-only Git state and the two saved verification outputs. `scripts/rc2-release-readiness.ps1` performs the same checks and regenerates equivalent files; because these files already exist it writes `.generated` siblings unless `-Overwrite` is given. The script has not been executed (no PowerShell was available to the author), so its syntax is untested.

Statuses: PASS verified by checked evidence; FAIL demonstrated defect; BLOCKED needs access, approval or an external action; UNVERIFIED evidence insufficient. Documentation that describes an intended action is never PASS. Nothing here touched a database, Preview, Production or Git state.

## Consolidated status

| Blocker | Status | Closable without Preview/Production |
|---|---|---|
| B2 Rollback readiness | UNVERIFIED (scripts exist; never executed) | Yes (local rehearsal) |
| B3 Preview readiness | BLOCKED | No |
| B4 D-15, D-16 | BLOCKED | Decision yes; rehearsal needs Preview |
| B5 Open decisions | BLOCKED | Yes |
| B6 F-01 window | UNVERIFIED / BLOCKED | Partly |
| B7 Release SHA | BLOCKED | Yes |
| B8 Release roles | BLOCKED | Yes |
| B9 Edition PDFs and media | UNVERIFIED / BLOCKED | Partly |

No FAIL (demonstrated defect) was found. A new evidence gap was found in B9: the edition PDF tests ran only on scratch PostgreSQL 16 with stubs, never on the genuine local Supabase stack.

## B2 Rollback readiness

- Issue: rollback and reapply are documented but not rehearsed.
- Evidence inspected: six rollback scripts; M7R and M8 verification outputs; `migration-rollback-and-rerun.md` section 7; M8 migration.
- Findings: PASS, all six rollback scripts exist. PASS, M7R verification output 7 rows pass, 0 fail; M8 12 rows pass, 0 fail (forward state, local Supabase 17.6; counted from the saved outputs). UNVERIFIED, no output from any executed rollback, reapply or post-reapply verification. UNVERIFIED, rollbacks for migrations 1 to 7 not run on the genuine stack. UNVERIFIED, md5 guards never compared with a live `prosrc`. BLOCKED (D-5), M8 `lock_timeout` is commented out.
- Root cause: rehearsal never run.
- Action: run section 7 locally (M8 rollback, expected failing rows, M7R rollback, reapply M7R then M8, final verification).
- Owner/approver: release owner authorises; migration executor runs; verifier checks.
- Dependencies: local stack running. Closable without Preview/Production: yes.

## B3 Preview readiness

- Issue: no record of the Preview project, its migration state or credential separation; real Storage behaviour untested.
- Evidence: `final-release-readiness.md` ("not verifiable from this session"); `edition-pdf-storage-security.md`; path-contract document section 5.
- Findings: BLOCKED credential separation. UNVERIFIED Preview migration state. PASS read-only M7R and M8 verification scripts exist. UNVERIFIED, the only documented Preview procedure covers edition PDFs; none covers media uploads, signed-upload tokens or the `remove()` response shape. BLOCKED real Storage behaviour.
- Root cause: Preview access not authorised.
- Action: authorise Preview stage by stage; record project, migration state and env-var separation; run verification and real-account tests.
- Owner: release owner; Preview environment owner; executor; verifier. Dependencies: B4, B7, B8. Closable without Preview/Production: no.

## B4 D-15 and D-16

- Issue: D-15 (stop-procedure text for an expired F-01 window) and D-16 (Production verification method) are recorded as open and not written as approved.
- Evidence: path-contract document section 4.
- Findings: BLOCKED both. Root cause: owner decisions pending.
- Action: write both texts in repository documents and approve them. Documents needing approval: `rc2-media-path-contract-and-storage-hardening.md` section 4 and the release steps in `final-release-readiness.md`.
- Owner: release owner. Dependencies: B8. Closable without Preview/Production: the decision yes; rehearsal no.

## B5 Open decisions

The repository records question text only for some. Where it does not, the question is not in the repository and the owner must state it; I have not invented it.

| Decision | What the repository says | Consequence while open | Minimum decision to close |
|---|---|---|---|
| D-3 | Administrator default bucket and confirmation. Behaviour unchanged: admins' public preference honoured, default private | Admin uploads keep today's behaviour | Accept current behaviour for RC2, or specify the change |
| D-5 | Includes the M8 `lock_timeout` (commented out) and execution channel | M8 could wait on locks during live use | Choose a value, or approve leaving it unset |
| D-21 | Warn on contributor draft saves; not implemented | Warning only on publish, schedule and live-content saves | Accept as post-RC2, or authorise implementation |
| D-22 | Acknowledgement tied to a content version, repeated on later edits; not implemented | Acknowledgement tied only to the set of private media at that moment | Same |
| D-23 | Audit-log record of the acknowledgement; not implemented | Acknowledgements not logged | Same |
| D-7/D-11, D-8, D-10, D-12, D-13, D-25 | Listed as "unchanged" or absent; no question text in the repository | Unknown | Owner states each question and decision, or defers it in writing |

All BLOCKED. Owner: release owner. Dependencies: none. Closable without Preview/Production: yes.

## B6 F-01 four-hour window

- Recorded sequence (path-contract document section 4, decision D-2): migrations 1 to 7, approved build promoted, M7R then verify, M8 then verify. F-01 (contributor-and-above UPDATE in both media buckets and INSERT into `media-public`) is open from promotion until M8 verification passes, bounded at four hours. On expiry: release declared incomplete, F-01 stays open, pre-agreed stop procedure, no new execution channel, no automatic rollback. If a rollback is separately authorised: M8 rollback, M7R rollback, application last; never roll the application back while M7R or M8 is applied.
- Findings: UNVERIFIED, bound and sequence are a decision record only. UNVERIFIED, no timed rehearsal. BLOCKED, stop conditions beyond the above depend on D-15. BLOCKED, staffing (at minimum an executor and an independent verifier reachable for the whole window, plus the approver and rollback authority) cannot be confirmed because no role is assigned.
- Timing dependencies: build promotion time, M7R and M8 apply and verify durations, and the owner's ability to act within the window.
- Action: rehearse timed on Preview; settle D-15 and roles first. Dependencies: B3, B4, B8. Closable without Preview/Production: partly (local timing only, which proves little about Preview).

## B7 Release SHA

- Evidence (read-only Git): branch `release/rc2-security-remediation`; HEAD equals baseline `c9d3870` (PASS). Navigation commit `8e633c0` exists, its parent is `c9d3870`, so baseline is its ancestor (PASS), but it is not contained in HEAD (BLOCKED); it is present only on `feature/final-release-additions` and its `origin` copy, which is exactly one commit ahead of HEAD. The working tree has 39 modified or untracked paths (BLOCKED): the RC2 work is uncommitted, so no release SHA exists. Other local branches (`rc2-verification`, `rc2/import`) were not examined.
- Root cause: work not committed; commit sequence undecided.
- Action: owner decides how the navigation commit and RC2 work form one commit; freeze the SHA; repeat the Windows validation on it (`npx next typegen`, `npm run lint`, `npm run typecheck`, `npm run build`).
- Owner: release owner decides; repository maintainer performs. Closable without Preview/Production: yes.

## B8 Release roles

No roles or approvals record exists in `docs/release`. Required roles, each BLOCKED (no person assigned): release approver (GO/NO-GO); migration executor; independent verifier; rollback authority; Preview environment owner (Vercel and Supabase); Production environment owner; service-key custodian (RR-03); content owner (edition PDFs and Gallery inventory). Action: the owner names a person per role in a recorded document. Closable without Preview/Production: yes.

## B9 Edition PDFs and existing media

- Findings: PASS, M8 verification shows the four `edition_pdfs` policies present and matching their repository definitions after M8, bucket private, PDF-only, 50 MiB (local stack, forward state). UNVERIFIED, edition PDF policy and PDF-path-unique SQL tests ran only on scratch PostgreSQL 16 with stubs; not run on the genuine stack. UNVERIFIED, duplicate `pdf_path` pre-check not run on Preview data. UNVERIFIED, RR-01 accepted: no PDF versioning or retention guarantee; replaced or detached PDFs remain in Storage only by observed behaviour. BLOCKED, the public-media inventory (D-17) is not performed and is mandatory before any media demotion, movement or deletion (RC2 performs none). BLOCKED, edition PDFs with title, period and cover not supplied.
- Root cause: earlier edition PDF evidence predates the genuine local stack; the inventory was approved only as future work.
- Action: optionally rerun the two edition PDF SQL tests on the local stack (needs your approval); run the duplicate pre-check on Preview; supply PDFs; schedule the inventory.
- Owner: release owner; content owner; executor. Dependencies: B3 for Preview checks. Closable without Preview/Production: partly.

## Remediation plan

A. Resolvable locally now: B2 rehearsal (needs your go-ahead for the run); optional rerun of the edition PDF SQL tests on the local stack; run the new script and review `.generated` output; move the two UTF-16 verification outputs into `docs/release/evidence/` (a move of untracked files; not done).
B. Decisions requiring you: D-15, D-16, D-5 (`lock_timeout`), D-3, D-21 to D-23, D-7/D-11, D-8, D-10, D-12, D-13, D-25; how the navigation commit and RC2 work form the release SHA; whether to rerun the edition PDF SQL tests locally.
C. Named people or sign-off: the eight roles in B8; written approval for each Preview stage and for Production.
D. Needs separately authorised Preview/Production access: B3; the timed F-01 rehearsal (B6); real signed-upload token, `remove()` and `createSignedUrl` behaviour; duplicate `pdf_path` pre-check; live `prosrc` hash comparison; credential separation.

## GO/NO-GO

**NO-GO.** Eight blockers remain open and none is a demonstrated code defect. Local tests passing does not close rollback evidence, Preview evidence, decisions, roles or a frozen SHA.
