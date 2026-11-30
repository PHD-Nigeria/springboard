# Final release readiness: Springboard (Preview to springboard.phdnigeria.com)

Status: **ready for review on Preview. Nothing has been merged or deployed, and no migration has been applied to Preview or Production (status at 2026-11-30: RC2 is NO-GO; M7R and M8 have been applied and rolled back only on a local disposable database).**
Branch: `feature/final-release-additions`. The release parent is RC2 commit `c9d38702b45c4b5033d681025aa06788e93479c4`; `origin/main` (as last fetched) is a direct ancestor of it, so the eventual merge is a fast-forward (freshness of `origin/main` to be re-confirmed before merging).
**In RC2 scope (owner decision DEC-07):** the responsive navigation redesign, commit `8e633c0729ef9f0386f02c11a2b10aef94fe071b` (`src/components/layout/Navigation.tsx` and `src/components/layout/ShareIdeasButton.tsx`), a single commit on top of the RC2 parent `c9d3870`. It is preserved unchanged; the checks in this document do not cover it.

## What was added (all extensions of the existing site)
| Phase | Change | Where |
|---|---|---|
| 1 Team | CMS-driven team section at the foot of the homepage; admin-only add / edit / remove / reorder / show-hide at `/admin/team` | `team_members` table, `TeamSection`, `TeamManager` |
| 2 Archive PDFs | Archive cards show Open / Download PDF, newest first (by period, else publish date); editors/admins attach a PDF per edition (private bucket; visitors get a short-lived signed link via `/archive/pdf/<slug>`, only for editions they can already see); PDF-only editions open the PDF directly; Q3 web edition untouched; PDFs are not converted to articles | `publications` new columns, `edition-pdfs` bucket |
| 3 Gallery | `/gallery`: every image in the public media bucket appears automatically (no second upload), grouped by event/category or month, responsive grid, accessible lightbox; editors/admins set description, group, date, visibility; videos excluded by MIME type; private images stay private until an admin promotes them | `media` new columns, view-free query |
| 4 Share Your Ideas | Top-right header button, lightbulb icon, mailto with subject `Springboard – Suggestions & Ideas`; recipient set by an admin in Settings; button is **disabled** until an address exists | `site_settings.ideas_email`, `site_settings_public_ideas()` |
| 5 Navigation | Migration inserts a Gallery item directly after Archive and shifts the `display_order` of the existing top-level items that follow Archive by +1 (order: existing items, Archive, Gallery, Search). The navigation redesign (header layout) is not part of RC2. | `nav_items` rows |

## Missing inputs (nothing was invented)
1. The edition PDFs, with title, period and cover for each. None were uploaded.
2. The Share Your Ideas recipient address. Migration 4 seeds `springboard@phdnigeria.com` where none is set; an admin clearing it in Settings disables the button (intended). The owner confirmed `springboard@phdnigeria.com` as the intended seeded recipient.
3. Gallery event/category names (optional). Without them photos group by month.
4. Gallery rule (updated by the owner-approved Option A): photographs uploaded by contributors and editors are PRIVATE and join the Gallery only when an administrator promotes them. An administrator's intentional direct upload to public counts as publication approval and joins the Gallery automatically. Existing public photographs are not changed and no media is moved by this release (an inventory-based decision is separate; see `docs/release/rc2-media-path-contract-and-storage-hardening.md`). To be checked on Preview.
5. The old "People" contributor block was removed as instructed.

## Database migrations (additive, idempotent; not applied to Preview or Production)
Apply in order on Preview first, then Production at release time:
1. `20261124000000_team_members.sql`: new table, RLS (public sees visible rows; admin writes), seeds the five members only if the table is empty, adds the `TEAM` audit type.
2. `20261124010000_edition_pdfs.sql`: nullable columns on `publications`, **private** `edition-pdfs` bucket (PDF only, 50 MiB), four storage policies (read, write, update, delete). The read policy described here (editors/admins, or anyone for a file attached to an edition they can see) is superseded by item 5.
3. `20261124020000_gallery_media_metadata.sql`: nullable columns on `media`, `gallery_visible` (existing rows hidden, new rows visible), trigger so contributors cannot change curation fields.
4. `20261124030000_ideas_email_and_gallery_nav.sql`: `site_settings.ideas_email`, narrow SECURITY DEFINER read function, Gallery nav row (inserted after Archive; the `display_order` of existing top-level nav items after Archive is increased by 1).
5. `20261126000000_edition_pdfs_read_policy_public_only.sql`: replaces the `edition_pdfs_read` Storage policy so contributors cannot sign unpublished edition PDFs (see `docs/release/edition-pdf-storage-security.md`; rollback in `supabase/rollbacks/`). **Not yet applied to Preview; requires approval.**
6. `20261126010000_publications_pdf_path_unique.sql`: partial unique index on `publications.pdf_path` (non-null); aborts with a clear message, changing nothing, if two editions already share a path (see `docs/release/edition-pdf-storage-security.md`). **Not yet applied to Preview; requires approval.**
7. `20261126020000_media_security_hardening.sql`: media SELECT policy (no private rows for visitors), contributor edit scope, Gallery curation on insert, narrower trigger exemption (see `docs/release/gallery-media-remediation.md`; rollback in `supabase/rollbacks/`). **Not yet applied to Preview; requires approval.** The table-privileges hardening (G5) is deferred and excluded from this release: no proposal file or test is included, and it is not part of the migration order.

8. `20261126030000_media_trigger_path_contract.sql` (**M7R**): replaces only `media_enforce_contributor_scope()` (Option A, path contract, admins bound on public rows; rollback in `supabase/rollbacks/`; read-only verification in `supabase/verification/`). **Not applied to Preview or Production; requires approval. Applied, rolled back and reapplied on a local disposable database only (A1, 2026-11-30).**
9. `20261126040000_media_storage_policy_hardening.sql` (**M8**): replaces five `media-public`/`media-private` Storage policies (admin-only public INSERT/UPDATE/DELETE, admin-only private UPDATE, private INSERT bound to the path contract; `edition-pdfs` untouched; rollback and verification as above). **Not applied to Preview or Production; requires approval. Applied, rolled back and reapplied on a local disposable database only (A1, 2026-11-30).**

**Order for migrations 8 and 9 (owner decision DEC-03, application-first):** migrations 1 to 7, then the approved application build, then M7R, verify, then M8, verify. M7R and M8 must not be applied before the build is live. Never roll the application back while M7R or M8 remains applied (an old build routes images to the public bucket, which non-admins can no longer write; it fails closed). Reverse order if a rollback is separately authorised: M8 rollback, M7R rollback, application last.

**Rerun dependency:** do not rerun migration 2 alone after migration 5, or migration 3 alone after migration 7, without then rerunning the later migration; doing so restores the earlier, weaker policy/trigger bodies. Rollback goes in reverse order (details in `docs/release/migration-rollback-and-rerun.md`).

The app fails soft if any of migrations 1 to 7 is missing (team section hidden, no PDF links, Gallery lists public images, button disabled), so for those the code and database can be released in either order; **migrations 8 and 9 are the exception (application first, see above)**. Migrations 1 to 4 add objects and rows, with one change to existing data: migration 4 shifts the `display_order` of existing top-level navigation items that follow Archive by +1. Migrations 5 to 7 replace the `edition_pdfs_read` and `media_select` policies and two media trigger functions. Migration 8 replaces one trigger function; migration 9 replaces five Storage policies. No role or auth setting is altered.

**Rollback** (data-safe; run only if needed): drop the `TEAM` rows/table; drop the four Storage policies (`edition_pdfs_read`, `edition_pdfs_write`, `edition_pdfs_update`, `edition_pdfs_delete`) before the five columns, then empty and delete the bucket through the Storage dashboard or API (see `supabase/rollbacks/20261124010000_edition_pdfs.rollback.sql` and `docs/release/migration-rollback-and-rerun.md`); drop the gallery trigger, function and four `media` columns; drop `site_settings_public_ideas()`, the `ideas_email` column and the `/gallery` nav row (the +1 `display_order` shift on existing nav items is not reversed and leaves a cosmetic gap). Code rollback is reverting the merge, but only while M7R and M8 are not applied (see the order above); uploaded PDF files are never deleted by the app.

## Environment variables
No new variables. The app uses `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `CRON_SECRET`, `NEXT_PUBLIC_SITE_URL`. The ideas recipient lives in the database setting, not an env var. For production, `NEXT_PUBLIC_SITE_URL` should be `https://springboard.phdnigeria.com` (this also enables the sitemap, which now lists Archive and Gallery).

## Preview and Production credential separation
Not verifiable from this session (no access to Vercel or either Supabase project). Before release, confirm in Vercel that Preview env vars point at the staging Supabase project and Production at the live one, that migrations are applied to staging first, and that no Preview secret is copied to Production.

## Test results
Automated, run here:
- `eslint`: clean. `tsc --noEmit`: clean. `next build`: passes (Google Fonts stubbed because this sandbox cannot reach Google; the real build on Vercel is unaffected).
- Unit tests: YouTube, visibility, contrast, home helpers, team (validation, reorder, missing-table detection), ideas (mailto building and rejection of bad addresses): all pass.
- axe (WCAG 2.0/2.1 A and AA) on `/`, `/archive`, `/gallery`: no violations.

Visual / behavioural, run against a **mock Supabase with fictional data** (no real database):
- Desktop 1440, tablet 820, mobile 390: no horizontal overflow on home, Archive, Gallery. Header button fits next to Menu on mobile.
- Gallery: hidden photo, video and private image excluded; lightbox opens, arrow keys move, Escape closes, focus returns.
- Team: hidden member not shown publicly; admin sees all five; edit/reorder/hide/add send the expected requests; remove asks for confirmation and Escape cancels.
- Roles: editor and contributor are redirected from `/admin/team` and cannot edit the ideas address; contributors do not see the PDF panel; signed-out visitors see only public pages.
- Button: disabled with no address; real `mailto:` link with the exact subject once an address exists.

**Not yet tested (needs the real Preview database after migrations):** real RLS enforcement of the new policies, real PDF upload to Storage, real photo upload appearing in the Gallery, the Q3 photos on Preview, and a signed-out pass on the deployed Preview URL. Existing story, edition and video pages were not changed, and `/issues/*`, search and the video player were not part of the mock pass beyond the homepage.

## Release steps (when you approve)
1. Apply the nine migrations, in version order (with the application build live before migration 8), to Preview only after the owner has authorised each stage (nothing is authorised by this document), then run the "not yet tested" checks on Preview. Production receives them only after separate approval.
   - **Original migrations 1–4:** `20261124000000_team_members`, `20261124010000_edition_pdfs`, `20261124020000_gallery_media_metadata`, `20261124030000_ideas_email_and_gallery_nav`.
   - **Remediation migrations 5–7:** `20261126000000_edition_pdfs_read_policy_public_only`, `20261126010000_publications_pdf_path_unique`, `20261126020000_media_security_hardening`.
   - **Media hardening migrations 8–9:** `20261126030000_media_trigger_path_contract` (M7R), `20261126040000_media_storage_policy_hardening` (M8). Each needs its own authorisation, verification and rollback evidence.
   - **Dependencies and rerun restrictions:** migration 7 requires migration 3. Do not rerun migration 2 on its own after migration 5, and do not rerun migration 3 on its own after migration 7. Do not rerun migration 4 by hand after an administrator has cleared the ideas email (it seeds `ideas_email` only where NULL, and shifts navigation `display_order` of items after Archive). Do not upload edition PDFs before migration 5 is applied. Rollbacks run in reverse order (roll back 7 before 3); the `TEAM` enum value cannot be removed by rollback. Full detail: `docs/release/migration-rollback-and-rerun.md`.
2. Supply the PDFs and recipient address; upload via the admin.
3. Approve; fast-forward merge to `main`; apply migrations to production; set `NEXT_PUBLIC_SITE_URL`; deploy; smoke test.
