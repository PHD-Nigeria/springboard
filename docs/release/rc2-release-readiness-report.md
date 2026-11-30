# RC2 release-readiness report (consolidated)

Date: 2026-11-28. Branch `release/rc2-security-remediation`. This report consolidates evidence already in the repository and from the local validation sessions. As of 2026-11-30 no migration has been applied to, and no behaviour test run on, Preview or Production; the only remote work has been read-only pre-checks (see the 2026-11-30 update below). It authorises nothing.

## Update 2026-11-30

- **Status:** still NO-GO. Production is not authorised for any write.
- **Release order:** DR-00 recorded: DEC-03 kept (application first, then M7R, verify, M8, verify), by the release owner in chat. Roles: the release owner and Claude together are executor, verifier and approver; this is an accepted risk, so every verification below is self-verified, not independently verified.
- **A1, local rollback and reapply rehearsal (executed by the owner in PowerShell, local stack only, Postgres 17.6, DB `127.0.0.1:20322`):** baseline all pass; after M8 rollback exactly the five M8 rows fail; after M7R rollback exactly the one M7R row fails; after M7R reapply all seven pass; after M8 reapply all pass; final outputs are byte-identical to the baseline. Every step ended with exit code 0 (recorded in the console output; the evidence files do not contain exit codes). Evidence: `docs/release/evidence/a1-20261130/` (11 files). A1 does not cover Preview, running the same migration twice, a token issued before M8 surviving M8, or uploads through the real application.
- **Production read-only pre-check (executed 2026-11-30, SELECT only):** Production is at the original baseline; M1 to M9 absent; no `edition-pdfs` bucket (the PDF exposure is Preview-only); the eight media policies are original, so F-01 is live in principle; 42 public and 1 private media rows, no orphans; 2 profile accounts, both administrators, so no practical F-01 exposure today. Free plan: no scheduled backups, so an export before any change is required and has not been taken.
- **Environment identity:** Production and Preview are separate Supabase projects (different organisations and regions); Vercel Preview points at the Preview project, the live site at the Production project.
- **Application diff review:** the 13 modified application files were reviewed against the baseline (real changes about 430 lines; the rest is line-ending noise, see below). Uploads derive the extension from the validated MIME type, so an uppercase `.JPG` or `.jpeg` filename no longer reaches the path contract. Open before commit: nine of these files have Windows line endings in the working tree against LF in Git, and must be normalised so the commit shows only real changes.
- **Still outstanding:** release SHA not frozen (HEAD is the baseline; work uncommitted; `8e633c0` not on this branch); Windows lint, typecheck and build on the frozen commit; Preview apply of M5 to M9 with real-account and real-browser tests; Production export; upload pause; Production window with the owner's written approval; owner decisions D-3, D-5, D-7/D-11, D-8, D-10, D-12, D-13, D-15, D-16, D-21 to D-23, D-25, D-17 and RR-01 (to be closed or listed as accepted risks); the Gallery effect of M3 hiding all 42 existing public photos until promoted.

## Recommendation: NO-GO

Local Storage, database and Windows application evidence is complete. The release is blocked by unexecuted rollback evidence, zero Preview evidence, open owner decisions, no frozen release SHA and no recorded release roles or approvals. See section 5.

## 1. Verified facts

| Item | Evidence |
|---|---|
| Baseline SHA | `c9d38702b45c4b5033d681025aa06788e93479c4` (RC2 parent); local HEAD of this branch is that commit. All RC2 remediation work is uncommitted: the 2026-11-28 diagnostic script run counted 43 modified or untracked paths (it was 39 earlier; the count grows as reports are added until a SHA is frozen). |
| Secret-pattern scan (script run, 2026-11-28) | PASS for its narrow scope only: no JWT-shaped strings (`eyJ...`, 20+ characters) and no password-bearing PostgreSQL connection strings (`postgres://user:password@`) in `docs/release/*.md` or the two `*-verification-local.txt` outputs. Counts only; nothing was printed. This is **not** a security audit: see the scope note below. |
| Approved navigation commit | `8e633c0729ef9f0386f02c11a2b10aef94fe071b` exists in the repository and is on `feature/final-release-additions` (local and origin). It is not on this branch. DEC-07 puts it in RC2 scope; how it reaches the release SHA is not yet defined. |
| M7R and M8 (local disposable Supabase 17.6; database 127.0.0.1:20322, API 127.0.0.1:20321) | Both read-only verification scripts passed (all rows pass). Outputs are saved at the repo root as `m7r-verification-local.txt` and `m8-verification-local.txt` (UTF-16, untracked). |
| SQL behavioural tests (same local stack) | `gallery_media_security.test.sql` PASS; `gallery_media_replacement.test.sql` PASS; guarded runner exit code 0. |
| Offline Node tests | Six pass: media-bucket, media-replace, media-upload-contract, private-media-warning, media-removal-honesty, gallery-media-policy-guard. |
| Test harness note | Local Supabase's `storage.protect_delete()` refuses direct deletes unless `storage.allow_delete_query` is set; the tests set it to reproduce the Storage API path. This is a harness correction, not a policy change. |
| Line endings | Both SQL test files are LF. |
| Lockfile | `package-lock.json` is unchanged. `package.json` has six added `test:*` script entries and no dependency changes. |
| Windows application validation (project root, installed dependencies, unchanged lockfile) | `npm run lint` PASS (exit 0); `npm run typecheck` PASS (exit 0, also after `npx next typegen`); `npm run build` PASS (exit 0, real build, no workaround). `npx next typegen` completed successfully. Exit codes as reported by the owner. |
| Earlier non-Windows checks (scratch copy, Linux) | eslint clean; `tsc --noEmit` clean after `next typegen`; `next build` passed only with Google Fonts stubbed in a scratch copy. These are superseded by the Windows results above. |

## 2. Windows application validation

Status: **COMPLETE, all PASS** (results from the owner's Windows run).

| Command | Result |
|---|---|
| `npx next typegen` | completed successfully |
| `npm run lint` | PASS, exit 0 |
| `npm run typecheck` | PASS, exit 0 (also after typegen) |
| `npm run build` | PASS, exit 0 |

An earlier typecheck failure (`RouteContext` and `LayoutProps` not found, exit 2) was not a code defect. In Next 16.3.0 those are generated global types (`.next/types/routes.d.ts`, imported by `next-env.d.ts`); a fresh checkout has not generated them until typegen or a build has run. `tsconfig.json` already includes the generated paths. No code was changed.

**Clean-checkout validation sequence (record for the release steps):**

1. `npx next typegen`
2. `npm run lint`
3. `npm run typecheck`
4. `npm run build`

The build requires network access to Google Fonts; a failure there is environmental and must not be worked around inside the project.

**Secret-scan scope note.** The scan checked two regular-expression patterns in the release documents and the two saved verification outputs. It did not check: source code, migrations, SQL tests, scripts, `.env*` files, Git history, `node_modules`, Vercel or Supabase settings, API keys in other formats (for example `sb_secret_`/`service_role` strings that are not JWT-shaped), shorter tokens, or anything on Preview or Production. A PASS means those two patterns were absent from those files, nothing more. It is not evidence of credential hygiene, key custody (RR-03) or environment separation (B3-01).

## 3. Unverified assumptions

- The real Storage `remove()` response shape is `{ data: FileObject[] | null, error }`; `removalConfirmed` relies on it.
- Behaviour of a still-valid signed upload token for `media-public` after M8, for a non-admin.
- Live `prosrc` line endings and md5 hashes (M7 `84c57f13...`, M7R `cf664366...`) match a real Preview or Production database; hashes were computed from file text only.
- Rollback and re-apply (M8 rollback, M7R rollback, forward reapply, final verification) have been reviewed but not executed locally, and rerunnability is unproven.
- Preview and Production credentials are separated (Vercel and the two Supabase projects); not verifiable from here.
- Real RLS, real PDF upload, real photo upload into the Gallery, the Q3 photos and a signed-out pass on a deployed URL are untested. The earlier axe and mock-Supabase passes predate the remediation.
- Orphan cleanup cron behaviour for non-contract names and in-flight uploads (documented in section 5 of the path-contract document).

## 4. Outstanding owner decisions (not decided here)

D-3 (administrator default bucket), D-21, D-22, D-23 (draft-save warning, acknowledgement versioning, audit record), D-5 (including `lock_timeout`, currently commented out in M8), D-7/D-11, D-8, D-10, D-12, D-13, D-15 (stop-procedure text), D-16 (Production verification method), D-25. The inventory-based decision on existing public media is also separate and open. Edition PDFs, titles, periods and covers, and optional Gallery category names, have not been supplied.

## 5. Release blockers

| # | Blocker | Why it blocks | Evidence or approval needed |
|---|---|---|---|
| B1 | **CLOSED.** Windows lint, typecheck and build all pass | n/a | Closed by the owner-reported exit codes in section 2. Re-run the sequence on the frozen release SHA (see B7) |
| B2 | M8 and M7R rollbacks and reapplication not executed | A rollback path that has never run is not evidence; the F-01 stop procedure depends on it | Local run of section 7 of `migration-rollback-and-rerun.md` with verification output, authorised and run by the owner |
| B3 | No Preview evidence | Real RLS, real uploads and signed tokens, credential separation and the `remove()` shape are all unproven | Preview apply and test, authorised stage by stage by the owner, with executor and verifier evidence |
| B4 | Open decisions D-15 and D-16 | F-01 window procedure and the Production verification method are undefined | Owner decisions written into the repository |
| B5 | Other open decisions (section 4) | They affect behaviour and scope | Owner decision on each, or written deferral |
| B6 | F-01 four-hour constraint unproven in practice | F-01 (contributor-and-above UPDATE in both media buckets, INSERT into `media-public`) stays open from application promotion until M8 verification passes; the approved bound is four hours (D-2); on expiry the release is declared incomplete | Named executor and verifier, a rehearsed M7R and M8 apply and verify within the window, and the approved stop procedure |
| B7 | No release SHA | All work is uncommitted; the navigation commit is on a different branch; the SHA to promote does not exist | Owner-approved commit sequence and a frozen release SHA (Git actions are not part of this session) |
| B8 | Release roles and approvals not recorded | No role assignments or approvals for release approver, migration executor, verifier or rollback authority were found in the repository documents reviewed | Named people and written approvals for each Preview and Production stage |
| B9 | Missing content inputs | Edition PDFs and the Gallery inventory decision | Owner-supplied material or decision |

Deployment order if later approved (DEC-03): migrations 1 to 7, approved build live, M7R then verify, M8 then verify. Never roll the application back while M7R or M8 is applied.

### Blocker reconciliation against existing evidence

| # | Status | Reconciliation |
|---|---|---|
| B1 | Closed | Windows lint, typecheck and build pass. |
| B2 | Open | The local stack, runner and verification scripts exist and passed for forward apply and tests; only the rollback, reapply and final verification sequence (section 7 of `migration-rollback-and-rerun.md`) remains to be run locally. No new investigation needed. |
| B3 | Open | Nothing has been run on Preview. Cannot be closed by local work; needs Preview authorisation. |
| B4 | Open | D-15 and D-16 are documented as undecided; they are prerequisites for B6. |
| B5 | Open | Decisions are documented as not decided; none is implemented as approved. |
| B6 | Open, dependent | Not independently closable: it needs B4 (stop procedure and verification method), B8 (named executor and verifier) and a Preview rehearsal (B3). |
| B7 | Open | Still true: HEAD is `c9d3870`, 43 paths are uncommitted (diagnostic run), and `8e633c0` is on another branch. The Windows results should be repeated on the frozen SHA. |
| B8 | Open | No role or approval record found in the repository. |
| B9 | Open | Content inputs not supplied; the inventory decision is separate and open. |

## Action register (minimum to reach a release decision)

Roles are labels; the owner names the people. Nothing here is authorised by this report.

| # | Action | Responsible role | Closes | Evidence or approval produced |
|---|---|---|---|---|
| A1 | Authorise and run the local rollback, reapply and final-verification sequence | Release owner authorises; migration executor runs; verifier checks | B2 | Command log and verification output, with M8 and M7R passing after reapply |
| A2 | Decide D-15 (stop-procedure text) and D-16 (Production verification method) and write them into the repository | Release owner | B4, part of B6 | Approved decision text |
| A3 | Decide or explicitly defer D-3, D-5 (including `lock_timeout`), D-7/D-11, D-8, D-10, D-12, D-13, D-21 to D-23, D-25 | Release owner | B5 | Decision record per item |
| A4 | Name the release approver, migration executor, verifier and rollback authority | Release owner | B8, part of B6 | Written role assignment |
| A5 | Decide how `8e633c0` and the RC2 work reach one commit and freeze the release SHA; repeat the Windows sequence on it | Release owner decides; repository maintainer performs | B7 | Frozen SHA and a repeated Windows result |
| A6 | Authorise Preview stage by stage; apply, verify and test (RLS, uploads, signed token behaviour, `remove()` response shape, signed-out pass, credential separation) | Release owner authorises; executor applies; verifier checks | B3 | Preview evidence per stage |
| A7 | Rehearse M7R then M8 apply and verify against the four-hour window on Preview | Executor and verifier | B6 | Timed rehearsal record |
| A8 | Supply edition PDFs (title, period, cover) and decide the existing-media inventory question | Content owner and release owner | B9 | Files and decision record |
| A9 | Production authorisation, only after A1 to A8 | Release approver | Final GO | Separate written approval |

## 6. Residual risks

- Application-first order leaves F-01 open for the bounded window.
- An old application build after M8 fails closed for non-admins on uploads.
- In-flight uploads at the M8 moment, and orphaned objects waiting on the daily 06:30 cron with a 24-hour grace.
- The `nav_items` `display_order` shift (+1) is not reversed by rollback; the `TEAM` enum value cannot be removed.
- The two verification output files at the repo root are untracked, UTF-16 and unreviewed for inclusion.
- Preview and Production: read-only pre-checks only (2026-11-30). No migration, test, deployment, environment-variable change or other write has occurred on either.
