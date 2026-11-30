# RC2 B2-B9 evidence summary

Date: 2026-11-28. What is evidence, what is not.

## Checked evidence (PASS)

- Git (read-only): branch `release/rc2-security-remediation`, HEAD equals baseline `c9d38702b45c4b5033d681025aa06788e93479c4`. Navigation commit `8e633c0729ef9f0386f02c11a2b10aef94fe071b` exists with the baseline as its parent.
- All six rollback scripts exist in `supabase/rollbacks/`.
- M7R verification output (`m7r-verification-local.txt`): 7 check rows pass, 0 fail. M8 (`m8-verification-local.txt`): 12 check rows pass, 0 fail. Both on the local disposable Supabase 17.6 stack, forward state.
- M8 output shows the four `edition_pdfs` policies present and matching their repository definitions, and the `edition-pdfs` bucket private (PDF only, 50 MiB).
- Read-only M7R and M8 verification scripts exist.

## Owner-reported, no artefact in the repository (not counted as checked evidence)

- `gallery_media_security.test.sql` and `gallery_media_replacement.test.sql` PASS, runner exit 0.
- Windows `npm run lint`, `npm run typecheck`, `npm run build` PASS; `npx next typegen` completed.
- Six offline Node test scripts PASS (run in this session; no saved output).

## Not evidence

- Rollback, reapply and post-reapply verification: never executed. Rollbacks for migrations 1 to 7: never executed on the genuine stack.
- Edition PDF policy and PDF-path-unique SQL tests: scratch PostgreSQL 16 with stubs only.
- Anything on Preview or Production: nothing has been run there. Real Storage behaviour, signed-upload tokens, `remove()` shape, `createSignedUrl` authorisation, credential separation, live `prosrc` hashes: unverified.
- Decisions D-3, D-5, D-7/D-11, D-8, D-10, D-12, D-13, D-15, D-16, D-21 to D-23, D-25: undecided. Roles: none assigned. Release SHA: none; 39 uncommitted paths; navigation commit not in HEAD.
- Secret-pattern scan: the script run (2026-11-28) found no JWT-shaped strings or password-bearing connection strings in `docs/release/*.md` and the two verification outputs. That is a narrow two-pattern check, not a security audit (it did not cover code, migrations, `.env*` files, Git history, other key formats, or any hosted environment). Uncommitted paths at that run: 43.
