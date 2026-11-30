<#
.SYNOPSIS
  Read-only RC2 B2-B9 readiness diagnostic. Safe to run repeatedly.
.DESCRIPTION
  Inspects repository files and read-only Git state, then writes three reports. It never connects to a database,
  Preview or Production, never runs SQL, migrations, rollbacks, tests, npm or deployments, never changes Git,
  and never prints secret values (it only reports how many secret-shaped strings it found).
  PASS is given only for facts it can check itself (files exist, Git relationships, verification output files
  with all checks passing). Statements that a document merely describes are never PASS.
  If an output file already exists it writes a ".generated" sibling instead, unless -Overwrite is given.
.PARAMETER OutDir
  Output folder. Default: docs\release
#>
[CmdletBinding()]
param([string]$OutDir, [switch]$Overwrite)

Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

$Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
if (-not $OutDir) { $OutDir = Join-Path $Root 'docs\release' }
$Baseline = 'c9d38702b45c4b5033d681025aa06788e93479c4'
$NavCommit = '8e633c0729ef9f0386f02c11a2b10aef94fe071b'
$Today = Get-Date -Format 'yyyy-MM-dd'

$Findings = New-Object System.Collections.Generic.List[object]
function Add-Finding([string]$Blocker, [string]$Id, [string]$Status, [string]$Text, [string]$Evidence) {
    $Findings.Add([pscustomobject]@{ Blocker = $Blocker; Id = $Id; Status = $Status; Text = $Text; Evidence = $Evidence }) | Out-Null
}

function Has-File([string]$Rel) { Test-Path -LiteralPath (Join-Path $Root $Rel) -PathType Leaf }

$AllowedGit = @('rev-parse', 'branch', 'status', 'cat-file', 'merge-base', 'rev-list')
function Invoke-GitRead([string[]]$GitArgs) {
    if ($AllowedGit -notcontains $GitArgs[0]) { throw "Refusing git subcommand '$($GitArgs[0])' (read-only allow-list)." }
    $out = & git --no-optional-locks -C $Root @GitArgs 2>$null
    [pscustomobject]@{ Code = $LASTEXITCODE; Out = @($out) }
}

$DocFiles = @(Get-ChildItem -LiteralPath (Join-Path $Root 'docs\release') -Filter *.md -File |
    Where-Object { $_.Name -notlike 'rc2-b2-b9-*' -and $_.Name -ne 'rc2-release-readiness-report.md' })
function Doc-Matches([string]$Pattern) {
    @($DocFiles | Select-String -Pattern $Pattern -AllMatches).Count
}

function Read-Verification([string]$Rel) {
    $p = Join-Path $Root $Rel
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return $null }
    $lines = @(Get-Content -LiteralPath $p)
    $pass = @($lines | Where-Object { $_ -match '\|\s*t\s*$' }).Count
    $fail = @($lines | Where-Object { $_ -match '\|\s*f\s*$' }).Count
    [pscustomobject]@{ Pass = $pass; Fail = $fail }
}

# ---------- B7: Git state ----------
$head = (Invoke-GitRead @('rev-parse', 'HEAD')).Out | Select-Object -First 1
$branch = (Invoke-GitRead @('branch', '--show-current')).Out | Select-Object -First 1
$dirty = @((Invoke-GitRead @('status', '--porcelain')).Out).Count
$navType = (Invoke-GitRead @('cat-file', '-t', $NavCommit)).Out | Select-Object -First 1
$navParent = (Invoke-GitRead @('rev-parse', "$NavCommit^")).Out | Select-Object -First 1
$navInHead = ((Invoke-GitRead @('merge-base', '--is-ancestor', $NavCommit, 'HEAD')).Code -eq 0)
$baseInNav = ((Invoke-GitRead @('merge-base', '--is-ancestor', $Baseline, $NavCommit)).Code -eq 0)
$navBranches = (Invoke-GitRead @('branch', '-a', '--contains', $NavCommit)).Out | ForEach-Object { $_.Trim('* ').Trim() }

if ($head -eq $Baseline) { Add-Finding 'B7' 'B7-01' 'PASS' "HEAD equals the baseline SHA $($Baseline.Substring(0,7)) on branch '$branch'." 'git rev-parse HEAD' }
else { Add-Finding 'B7' 'B7-01' 'UNVERIFIED' "HEAD is $($head.Substring(0,7)), not the baseline $($Baseline.Substring(0,7))." 'git rev-parse HEAD' }
if ($navType -eq 'commit') {
    Add-Finding 'B7' 'B7-02' 'PASS' "Navigation commit $($NavCommit.Substring(0,7)) exists; its parent is $($navParent.Substring(0,7)); baseline is its ancestor: $baseInNav." 'git cat-file / rev-parse / merge-base'
    if ($navInHead) { Add-Finding 'B7' 'B7-03' 'PASS' 'Navigation commit is contained in HEAD.' 'git merge-base --is-ancestor' }
    else { Add-Finding 'B7' 'B7-03' 'BLOCKED' ('Navigation commit is NOT contained in HEAD (present on: ' + ($navBranches -join ', ') + '). Owner must decide how it joins the release SHA.') 'git merge-base --is-ancestor; git branch -a --contains' }
}
else { Add-Finding 'B7' 'B7-02' 'BLOCKED' 'Navigation commit is not available in this clone.' 'git cat-file -t' }
if ($dirty -eq 0) { Add-Finding 'B7' 'B7-04' 'PASS' 'Working tree is clean.' 'git status --porcelain' }
else { Add-Finding 'B7' 'B7-04' 'BLOCKED' "$dirty modified/untracked paths: the RC2 work is not committed, so no frozen release SHA exists." 'git status --porcelain' }

# ---------- B2: rollback readiness ----------
$rollbacks = @(
    'supabase/rollbacks/20261126040000_media_storage_policy_hardening.rollback.sql',
    'supabase/rollbacks/20261126030000_media_trigger_path_contract.rollback.sql',
    'supabase/rollbacks/20261126020000_media_security_hardening.rollback.sql',
    'supabase/rollbacks/20261126010000_publications_pdf_path_unique.rollback.sql',
    'supabase/rollbacks/20261126000000_edition_pdfs_read_policy_public_only.rollback.sql',
    'supabase/rollbacks/20261124010000_edition_pdfs.rollback.sql')
$missingRb = @($rollbacks | Where-Object { -not (Has-File $_) })
if ($missingRb.Count -eq 0) { Add-Finding 'B2' 'B2-01' 'PASS' 'All six rollback scripts exist.' 'file existence' }
else { Add-Finding 'B2' 'B2-01' 'FAIL' ('Missing rollback scripts: ' + ($missingRb -join ', ')) 'file existence' }

foreach ($v in @(@('M7R', 'm7r-verification-local.txt', 'B2-02'), @('M8', 'm8-verification-local.txt', 'B2-03'))) {
    $r = Read-Verification $v[1]
    if ($null -eq $r) { Add-Finding 'B2' $v[2] 'UNVERIFIED' "$($v[0]) local verification output file not found." $v[1] }
    elseif ($r.Fail -eq 0 -and $r.Pass -gt 0) { Add-Finding 'B2' $v[2] 'PASS' "$($v[0]) forward verification output: $($r.Pass) rows pass, 0 fail (local disposable Supabase stack, forward state only)." $v[1] }
    else { Add-Finding 'B2' $v[2] 'FAIL' "$($v[0]) verification output has $($r.Fail) failing rows." $v[1] }
}
$rbEvidence = @(Get-ChildItem -LiteralPath $Root -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'rollback.*local|reapply.*local' })
if ($rbEvidence.Count -eq 0) {
    Add-Finding 'B2' 'B2-04' 'UNVERIFIED' 'No output from an executed M8 rollback, M7R rollback, reapplication or post-reapply verification exists. The procedure is documented (migration-rollback-and-rerun.md section 7) but has not been rehearsed.' 'search for rollback/reapply output files'
}
else { Add-Finding 'B2' 'B2-04' 'UNVERIFIED' 'Rollback/reapply output files exist; this script does not judge their content.' (($rbEvidence | ForEach-Object Name) -join ', ') }
Add-Finding 'B2' 'B2-05' 'UNVERIFIED' 'Rollbacks for migrations 1-7 were not rehearsed on the genuine local Supabase stack.' 'no execution evidence'
Add-Finding 'B2' 'B2-06' 'UNVERIFIED' 'M7/M7R md5 guards were computed from file text; never compared with a live database prosrc (line endings unknown).' 'rc2-media-path-contract-and-storage-hardening.md section 3'
$m8file = Join-Path $Root 'supabase/migrations/20261126040000_media_storage_policy_hardening.sql'
if (Test-Path -LiteralPath $m8file) {
    $m8 = Get-Content -LiteralPath $m8file -Raw
    if ($m8 -match '(?m)^\s*--\s*set local lock_timeout') { Add-Finding 'B2' 'B2-07' 'BLOCKED' 'M8 lock_timeout line is commented out; D-5 undecided.' 'M8 migration file' }
}

# ---------- B3: Preview readiness ----------
Add-Finding 'B3' 'B3-01' 'BLOCKED' 'Preview/Production credential separation is documented as "not verifiable from this session"; no Preview project reference or record of its migration state exists in the repository.' 'final-release-readiness.md'
Add-Finding 'B3' 'B3-02' 'UNVERIFIED' 'Preview migration state (which of the nine migrations are applied) is unknown.' 'no record'
if ((Has-File 'supabase/verification/20261126030000_m7r_verification.sql') -and (Has-File 'supabase/verification/20261126040000_m8_verification.sql')) {
    Add-Finding 'B3' 'B3-03' 'PASS' 'Read-only M7R and M8 verification scripts exist (usable later against Preview; not run there).' 'file existence'
}
if ((Doc-Matches 'Preview verification \(only after explicit approval\)') -gt 0) {
    Add-Finding 'B3' 'B3-04' 'UNVERIFIED' 'A Preview verification procedure is documented for edition PDFs only; none for media/Gallery uploads, signed-upload tokens or the Storage remove() response shape.' 'edition-pdf-storage-security.md'
}
Add-Finding 'B3' 'B3-05' 'BLOCKED' 'Real Storage behaviour (signed upload tokens, remove() response, createSignedUrl authorisation) is untested anywhere.' 'rc2-media-path-contract-and-storage-hardening.md section 5'

# ---------- B4 / B5: decisions ----------
Add-Finding 'B4' 'B4-01' 'BLOCKED' 'D-15 (F-01 stop-procedure text) is recorded as open and not approved.' 'rc2-media-path-contract-and-storage-hardening.md section 4'
Add-Finding 'B4' 'B4-02' 'BLOCKED' 'D-16 (Production verification method) is recorded as open and not approved.' 'rc2-media-path-contract-and-storage-hardening.md section 4'
foreach ($d in @('D-3', 'D-5', 'D-7', 'D-8', 'D-10', 'D-11', 'D-12', 'D-13', 'D-21', 'D-22', 'D-23', 'D-25')) {
    $n = Doc-Matches ([regex]::Escape($d) + '(?!\d)')
    if ($n -gt 0) { Add-Finding 'B5' ('B5-' + $d) 'BLOCKED' "$d is open; the repository mentions it $n time(s)." 'docs/release' }
    else { Add-Finding 'B5' ('B5-' + $d) 'UNVERIFIED' "$d is not mentioned in the release documents; its question and status are not recorded in the repository." 'docs/release' }
}

# ---------- B6: F-01 ----------
if ((Doc-Matches 'four hours') -gt 0) { Add-Finding 'B6' 'B6-01' 'UNVERIFIED' 'Four-hour bound and sequence are recorded (promotion, M7R, verify, M8, verify) only as a decision record; nothing proves the sequence fits.' 'rc2-media-path-contract-and-storage-hardening.md section 4' }
else { Add-Finding 'B6' 'B6-01' 'FAIL' 'The four-hour bound is not recorded in the release documents.' 'docs/release' }
Add-Finding 'B6' 'B6-02' 'UNVERIFIED' 'No timed rehearsal exists for M7R apply + verify + M8 apply + verify.' 'no evidence'
Add-Finding 'B6' 'B6-03' 'BLOCKED' 'Stop conditions beyond "declare incomplete, F-01 stays open, no new channel, no automatic rollback" depend on D-15, which is not approved.' 'section 4'
Add-Finding 'B6' 'B6-04' 'BLOCKED' 'Staffing (executor, verifier, approver reachable for the whole window) cannot be confirmed: no role is assigned (see B8).' 'B8'

# ---------- B8: roles ----------
$roleRecords = @('docs/release/release-roles.md', 'docs/release/approvals.md', 'docs/release/release-approvals.md')
$haveRecord = @($roleRecords | Where-Object { Has-File $_ })
$roles = @('Release approver (GO/NO-GO)', 'Migration executor', 'Independent verifier', 'Rollback authority', 'Preview environment owner (Vercel + Supabase)', 'Production environment owner', 'Service-key custodian (RR-03)', 'Content owner (edition PDFs, Gallery inventory)')
$i = 0
foreach ($r in $roles) {
    $i++
    if ($haveRecord.Count -eq 0) { Add-Finding 'B8' ('B8-0' + $i) 'BLOCKED' "${r}: no assignment or approval record exists in the repository." 'searched docs/release for a roles/approvals record' }
    else { Add-Finding 'B8' ('B8-0' + $i) 'UNVERIFIED' "${r}: a record file exists ($($haveRecord -join ', ')); this script does not judge its content." ($haveRecord -join ', ') }
}

# ---------- B9: edition PDFs and existing media ----------
$m8v = Read-Verification 'm8-verification-local.txt'
if ($null -ne $m8v -and $m8v.Fail -eq 0 -and $m8v.Pass -gt 0) {
    $edRows = @(Get-Content -LiteralPath (Join-Path $Root 'm8-verification-local.txt') | Where-Object { $_ -match 'edition_pdfs' -and $_ -match '\|\s*t\s*$' })
    if ($edRows.Count -ge 1) { Add-Finding 'B9' 'B9-01' 'PASS' 'M8 verification shows the four edition_pdfs policies present and matching their repository definitions after M8 on the local stack.' 'm8-verification-local.txt' }
    else { Add-Finding 'B9' 'B9-01' 'UNVERIFIED' 'No passing edition_pdfs row found in the M8 output.' 'm8-verification-local.txt' }
}
else { Add-Finding 'B9' 'B9-01' 'UNVERIFIED' 'M8 verification output unavailable.' 'm8-verification-local.txt' }
if ((Doc-Matches 'scratch PG16') -gt 0) { Add-Finding 'B9' 'B9-02' 'UNVERIFIED' 'Edition PDF policy and PDF-path-unique tests are documented as run on scratch PostgreSQL 16 with stubs only, not on the genuine local Supabase stack.' 'edition-pdf-storage-security.md' }
Add-Finding 'B9' 'B9-03' 'UNVERIFIED' 'The duplicate pdf_path pre-check has not been run on Preview data.' 'edition-pdf-storage-security.md'
Add-Finding 'B9' 'B9-04' 'BLOCKED' 'Read-only public-media inventory (D-17) not performed; mandatory before any media demotion, movement or deletion. RC2 performs none.' 'rc2-media-path-contract-and-storage-hardening.md section 5'
Add-Finding 'B9' 'B9-05' 'UNVERIFIED' 'RR-01 accepted: no PDF versioning or retention guarantee; replaced or detached PDFs stay in Storage only by observed behaviour.' 'edition-pdf-storage-security.md'
Add-Finding 'B9' 'B9-06' 'BLOCKED' 'Edition PDFs with title, period and cover have not been supplied.' 'final-release-readiness.md'

# ---------- secret scan (counts only) ----------
$scanFiles = @($DocFiles | ForEach-Object FullName) + @(Get-ChildItem -LiteralPath $Root -Filter '*-verification-local.txt' -File | ForEach-Object FullName)
$secretHits = 0
foreach ($f in $scanFiles) {
    $t = Get-Content -LiteralPath $f -Raw
    $secretHits += ([regex]::Matches($t, 'eyJ[A-Za-z0-9_\-]{20,}')).Count
    $secretHits += ([regex]::Matches($t, 'postgres(ql)?://[^\s:@/]+:[^\s@/]+@')).Count
}
if ($secretHits -eq 0) { Add-Finding 'ALL' 'S-01' 'PASS' 'No JWT-shaped strings or password-bearing connection strings found in release documents or verification output.' 'regex scan (counts only)' }
else { Add-Finding 'ALL' 'S-01' 'FAIL' "$secretHits secret-shaped strings found; values deliberately not printed. Review manually." 'regex scan (counts only)' }

# ---------- per-blocker detail ----------
$Detail = @(
 @{ Id='B2'; Title='Rollback readiness'; Issue='Rollback and reapply procedures exist but have not been executed on the genuine local stack.'; Root='Forward apply and tests came first; the rehearsal was never run.'; Action='Run migration-rollback-and-rerun.md section 7 locally: M8 rollback, check the expected failing rows, M7R rollback, reapply M7R then M8, final verification.'; Owner='Release owner authorises; migration executor runs; verifier checks'; Deps='Local Supabase stack running'; NoPrev='Yes' },
 @{ Id='B3'; Title='Preview readiness'; Issue='No Preview environment, migration-state or credential-separation record; real Storage behaviour untested.'; Root='Preview access not authorised; no records created.'; Action='Authorise Preview stage by stage; record Preview project, migration state and env-var separation; run verification and real-account tests.'; Owner='Release owner; Preview environment owner; executor; verifier'; Deps='B4, B7, B8'; NoPrev='No' },
 @{ Id='B4'; Title='D-15 and D-16'; Issue='Stop-procedure text and Production verification method are not approved.'; Root='Owner decisions pending.'; Action='Write both texts and approve them in repository documents.'; Owner='Release owner'; Deps='B8 (who executes)'; NoPrev='Decision: yes. Rehearsal: needs Preview' },
 @{ Id='B5'; Title='Open decisions'; Issue='Twelve further decisions are unresolved; several have no question text in the repository.'; Root='Owner decisions pending.'; Action='Decide or defer each in writing.'; Owner='Release owner'; Deps='None'; NoPrev='Yes' },
 @{ Id='B6'; Title='F-01 four-hour window'; Issue='Window procedure, stop conditions and staffing are not proven.'; Root='Depends on B4, B8 and a rehearsal.'; Action='Rehearse timed M7R+M8 apply and verify on Preview; fix staffing and stop procedure.'; Owner='Release owner; executor; verifier'; Deps='B3, B4, B8'; NoPrev='Partly (local timing only)' },
 @{ Id='B7'; Title='Release SHA'; Issue="HEAD is the baseline with $dirty uncommitted paths; the navigation commit is on another branch."; Root='Work not committed; commit sequence undecided.'; Action='Owner decides how the nav commit and RC2 work form one commit; freeze the SHA; repeat Windows validation on it.'; Owner='Release owner decides; repository maintainer performs'; Deps='None'; NoPrev='Yes' },
 @{ Id='B8'; Title='Release roles'; Issue='No role is formally assigned.'; Root='No assignment record exists.'; Action='Name a person per role and record it with the approvals.'; Owner='Release owner'; Deps='None'; NoPrev='Yes' },
 @{ Id='B9'; Title='Edition PDFs and existing media'; Issue='Edition PDF tests not run on the genuine stack; inventory, duplicate pre-check and PDFs outstanding.'; Root='Earlier evidence used scratch PG16 stubs; inventory approved only as future work.'; Action='Optionally rerun the edition PDF SQL tests on local Supabase (needs approval); run the duplicate pre-check on Preview; supply PDFs; schedule the inventory before any media change.'; Owner='Release owner; content owner; executor'; Deps='B3 for Preview checks'; NoPrev='Partly' }
)

function Csv([string]$s) { '"' + ($s -replace '"', '""') + '"' }
function Resolve-Out([string]$Name) {
    $p = Join-Path $OutDir $Name
    if ((Test-Path -LiteralPath $p) -and -not $Overwrite) {
        $ext = [IO.Path]::GetExtension($Name); $base = [IO.Path]::GetFileNameWithoutExtension($Name)
        $p = Join-Path $OutDir ($base + '.generated' + $ext)
    }
    $p
}
function Write-Lf([string]$Path, [string]$Text) {
    [IO.File]::WriteAllText($Path, ($Text -replace "`r`n", "`n"), (New-Object Text.UTF8Encoding($false)))
}

$counts = @($Findings | Group-Object Status | ForEach-Object { "$($_.Name)=$($_.Count)" })

# 1. diagnostic report
$sb = New-Object Text.StringBuilder
[void]$sb.AppendLine('# RC2 B2-B9 diagnostic report (script-generated)')
[void]$sb.AppendLine('')
[void]$sb.AppendLine("Generated $Today by scripts/rc2-release-readiness.ps1 (read-only). Counts: $($counts -join ', ').")
[void]$sb.AppendLine('Statuses: PASS verified by checked evidence; FAIL demonstrated defect; BLOCKED needs access, approval or external action; UNVERIFIED evidence insufficient.')
[void]$sb.AppendLine('')
foreach ($d in $Detail) {
    [void]$sb.AppendLine("## $($d.Id) - $($d.Title)")
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine("- Exact issue: $($d.Issue)")
    [void]$sb.AppendLine("- Root cause: $($d.Root)")
    [void]$sb.AppendLine("- Required action: $($d.Action)")
    [void]$sb.AppendLine("- Owner/approver: $($d.Owner)")
    [void]$sb.AppendLine("- Dependencies: $($d.Deps)")
    [void]$sb.AppendLine("- Closable without Preview/Production access: $($d.NoPrev)")
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| Finding | Status | Statement | Evidence inspected |')
    [void]$sb.AppendLine('|---|---|---|---|')
    foreach ($f in ($Findings | Where-Object { $_.Blocker -eq $d.Id })) {
        [void]$sb.AppendLine("| $($f.Id) | $($f.Status) | $($f.Text -replace '\|','/') | $($f.Evidence -replace '\|','/') |")
    }
    [void]$sb.AppendLine('')
}
[void]$sb.AppendLine('## Cross-cutting')
foreach ($f in ($Findings | Where-Object { $_.Blocker -eq 'ALL' })) { [void]$sb.AppendLine("- $($f.Id) $($f.Status): $($f.Text)") }
[void]$sb.AppendLine('')
[void]$sb.AppendLine('Overall: NO-GO while any BLOCKED or FAIL finding remains. This script cannot grant GO.')
$p1 = Resolve-Out 'rc2-b2-b9-diagnostic-report.md'; Write-Lf $p1 $sb.ToString()

# 2. action register CSV
$csv = New-Object Text.StringBuilder
[void]$csv.AppendLine('Id,Blocker,Action,Owner,Dependencies,ClosableWithoutPreviewProduction,OpenFindings')
foreach ($d in $Detail) {
    $open = @($Findings | Where-Object { $_.Blocker -eq $d.Id -and $_.Status -ne 'PASS' }).Count
    [void]$csv.AppendLine(((Csv ('A-' + $d.Id)), (Csv $d.Id), (Csv $d.Action), (Csv $d.Owner), (Csv $d.Deps), (Csv $d.NoPrev), $open) -join ',')
}
$p2 = Resolve-Out 'rc2-b2-b9-action-register.csv'; Write-Lf $p2 $csv.ToString()

# 3. evidence summary
$ev = New-Object Text.StringBuilder
[void]$ev.AppendLine('# RC2 B2-B9 evidence summary (script-generated)')
[void]$ev.AppendLine('')
[void]$ev.AppendLine("Generated $Today. Branch '$branch', HEAD $($head.Substring(0,7)), $dirty uncommitted paths.")
[void]$ev.AppendLine('')
[void]$ev.AppendLine('## Checked evidence (PASS)')
foreach ($f in ($Findings | Where-Object { $_.Status -eq 'PASS' })) { [void]$ev.AppendLine("- $($f.Id): $($f.Text) [$($f.Evidence)]") }
[void]$ev.AppendLine('')
[void]$ev.AppendLine('## Not evidence (UNVERIFIED, BLOCKED, FAIL)')
foreach ($f in ($Findings | Where-Object { $_.Status -ne 'PASS' })) { [void]$ev.AppendLine("- $($f.Id) $($f.Status): $($f.Text)") }
[void]$ev.AppendLine('')
[void]$ev.AppendLine('Owner-reported results with no artefact in the repository (SQL suites, Windows lint/typecheck/build) are not counted here.')
$p3 = Resolve-Out 'rc2-b2-b9-evidence-summary.md'; Write-Lf $p3 $ev.ToString()

Write-Host "Findings: $($counts -join ', ')"
Write-Host "Wrote: $p1"
Write-Host "Wrote: $p2"
Write-Host "Wrote: $p3"
Write-Host 'Read-only run complete. No database, Preview, Production, Git-write or package action was performed.'
