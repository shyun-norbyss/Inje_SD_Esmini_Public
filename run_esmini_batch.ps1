<#
.SYNOPSIS
    esmini 로 Cut-In 테스트케이스(Experiment_1 ~ Experiment_50)를 일괄 실행하고 PASS/FAIL 을 집계한다.

.EXAMPLE
    # 기본: headless + 고정 타임스텝 0.05초 로 50개 전부 실행
    powershell -ExecutionPolicy Bypass -File .\run_esmini_batch.ps1

.EXAMPLE
    # 뷰어 창을 띄우고 실시간으로 1~5번만 실행
    .\run_esmini_batch.ps1 -ShowWindow -Realtime -StartIndex 1 -EndIndex 5
#>
[CmdletBinding()]
param(
    # esmini.exe 경로. 생략하면 프로젝트 안에서 자동 탐색.
    [string]$EsminiExe,

    # .xosc 들이 있는 폴더
    [string]$ScenarioDir = "Projects\Cut-In-TestCases",

    # 결과 출력 폴더 (생략 시 <ScenarioDir>\results)
    [string]$OutputDir,

    [int]$StartIndex = 1,
    [int]$EndIndex   = 50,

    # 파일명 패턴 ({0} 자리에 인덱스)
    [string]$NamePattern = "Experiment_{0}.xosc",

    # 뷰어 창 표시 (기본은 headless)
    [switch]$ShowWindow,

    # 실시간 실행 (기본은 고정 타임스텝으로 빠르게)
    [switch]$Realtime,

    [double]$FixedTimeStep = 0.05,

    # 시나리오 1개당 최대 실행 시간(초). 초과 시 강제 종료 후 TIMEOUT 처리.
    [int]$TimeoutSec = 120
)

$ErrorActionPreference = "Stop"
$BaseDir = Split-Path -Parent $MyInvocation.MyCommand.Path

# ---------------------------------------------------------------- 경로 확인
function Resolve-UnderBase {
    param([string]$PathValue)
    if ([System.IO.Path]::IsPathRooted($PathValue)) { return $PathValue }
    return (Join-Path $BaseDir $PathValue)
}

$ScenarioDir = Resolve-UnderBase $ScenarioDir
if (-not (Test-Path -LiteralPath $ScenarioDir)) {
    throw "시나리오 폴더를 찾을 수 없습니다: $ScenarioDir"
}

if (-not $EsminiExe) {
    $found = Get-ChildItem -Path $BaseDir -Filter "esmini.exe" -Recurse -File -ErrorAction SilentlyContinue |
             Select-Object -First 1
    if (-not $found) {
        throw "esmini.exe 를 찾지 못했습니다. -EsminiExe 로 직접 지정하세요."
    }
    $EsminiExe = $found.FullName
}
else {
    $EsminiExe = Resolve-UnderBase $EsminiExe
}

if (-not (Test-Path -LiteralPath $EsminiExe)) {
    throw "esmini.exe 가 없습니다: $EsminiExe"
}

if (-not $OutputDir) { $OutputDir = Join-Path $ScenarioDir "results" }
else { $OutputDir = Resolve-UnderBase $OutputDir }

$DatDir     = Join-Path $OutputDir "dat"
$LogDir     = Join-Path $OutputDir "logs"
$SummaryDir = Join-Path $OutputDir "summary"
foreach ($d in @($OutputDir, $DatDir, $LogDir, $SummaryDir)) {
    New-Item -ItemType Directory -Force -Path $d | Out-Null
}

# .xosc 안의 LogicFile 이 임시경로를 가리키는 경우가 있어 검색경로를 넉넉히 준다.
$searchPaths = @($ScenarioDir)
$esminiRoot = Split-Path -Parent (Split-Path -Parent $EsminiExe)   # ...\esmini-demo
$resourceDir = Join-Path $esminiRoot "resources"
if (Test-Path -LiteralPath $resourceDir) {
    $searchPaths += @(
        $resourceDir,
        (Join-Path $resourceDir "xodr"),
        (Join-Path $resourceDir "models")
    )
}
$searchPaths = $searchPaths | Where-Object { Test-Path -LiteralPath $_ }

Write-Host "=== esmini 배치 실행 ===" -ForegroundColor Cyan
Write-Host "esmini      : $EsminiExe"
Write-Host "시나리오    : $ScenarioDir"
Write-Host "결과        : $OutputDir"
Write-Host ("범위        : {0} ~ {1} ({2}개)" -f $StartIndex, $EndIndex, ($EndIndex - $StartIndex + 1))
if ($ShowWindow) { Write-Host "렌더링      : 뷰어 창" } else { Write-Host "렌더링      : headless" }
if ($Realtime)   { Write-Host "시간        : 실시간" }  else { Write-Host "시간        : 고정 타임스텝 $FixedTimeStep s" }
Write-Host ""

# ---------------------------------------------------------------- 실행 루프
$rows = New-Object System.Collections.Generic.List[object]
$total = $EndIndex - $StartIndex + 1
$n = 0

for ($i = $StartIndex; $i -le $EndIndex; $i++) {
    $n++
    $name         = $NamePattern -f $i
    $scenarioPath = Join-Path $ScenarioDir $name
    $stem         = [IO.Path]::GetFileNameWithoutExtension($name)
    $datPath      = Join-Path $DatDir     ("{0}.dat" -f $stem)
    $logPath      = Join-Path $LogDir     ("{0}.log" -f $stem)
    $stdoutPath   = Join-Path $LogDir     ("{0}.stdout.txt" -f $stem)
    $stderrPath   = Join-Path $LogDir     ("{0}.stderr.txt" -f $stem)

    Write-Progress -Activity "esmini 배치 실행" -Status $name -PercentComplete (($n - 1) / $total * 100)

    if (-not (Test-Path -LiteralPath $scenarioPath)) {
        $rows.Add([pscustomobject]@{
            Index = $i; Scenario = $name; Verdict = "FAIL"; Status = "MISSING"
            ExitCode = $null; Collision = $false; DatFound = $false
            DurationSec = $null; Log = $logPath
        })
        Write-Host ("[{0,3}/{1}] {2,-22} MISSING" -f $n, $total, $name) -ForegroundColor DarkYellow
        continue
    }

    $esminiArgs = @(
        '--osc',          ('"{0}"' -f $scenarioPath)
        '--record',       ('"{0}"' -f $datPath)
        '--logfile_path', ('"{0}"' -f $logPath)
        '--collision'
        '--disable_stdout'
    )
    foreach ($p in $searchPaths) { $esminiArgs += @('--path', ('"{0}"' -f $p)) }
    if (-not $Realtime)  { $esminiArgs += @('--fixed_timestep', $FixedTimeStep.ToString([Globalization.CultureInfo]::InvariantCulture)) }
    if ($ShowWindow)     { $esminiArgs += @('--window', '60', '60', '1280', '720') }
    else                 { $esminiArgs += '--headless' }

    $start = Get-Date
    $exitCode = $null
    $status = "OK"

    try {
        $proc = Start-Process -FilePath $EsminiExe -ArgumentList $esminiArgs `
                              -WorkingDirectory $ScenarioDir -NoNewWindow -PassThru `
                              -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath

        # -PassThru 로 받은 객체는 핸들을 먼저 캐시해야 ExitCode 를 읽을 수 있다.
        $null = $proc.Handle

        if (-not $proc.WaitForExit($TimeoutSec * 1000)) {
            try { $proc.Kill() } catch {}
            $proc.WaitForExit()
            $status = "TIMEOUT"
        }
        $exitCode = $proc.ExitCode
    }
    catch {
        $status = "ERROR"
        $_.Exception.Message | Out-File -FilePath $stderrPath -Append -Encoding utf8
    }

    $duration = [math]::Round(((Get-Date) - $start).TotalSeconds, 2)

    # 충돌 여부: esmini 로그의 "Collision between A and B" 라인
    $collision = $false
    if (Test-Path -LiteralPath $logPath) {
        $hits = Select-String -LiteralPath $logPath -Pattern 'Collision between' -ErrorAction SilentlyContinue
        $collision = (@($hits).Count -gt 0)
    }

    if ($status -eq "OK" -and $exitCode -ne 0) { $status = "FAIL" }
    $datFound = Test-Path -LiteralPath $datPath
    $verdict = "FAIL"
    if ($status -eq "OK" -and $datFound -and -not $collision) { $verdict = "PASS" }

    $rows.Add([pscustomobject]@{
        Index = $i; Scenario = $name; Verdict = $verdict; Status = $status
        ExitCode = $exitCode; Collision = $collision; DatFound = $datFound
        DurationSec = $duration; Log = $logPath
    })

    $color = "Green"; if ($verdict -eq "FAIL") { $color = "Red" }
    $note = ""
    if ($collision) { $note = "  <- 충돌" }
    if ($status -eq "TIMEOUT") { $note = "  <- 타임아웃" }
    Write-Host ("[{0,3}/{1}] {2,-22} {3,-4} exit={4,-4} {5,6}s{6}" -f `
        $n, $total, $name, $verdict, $exitCode, $duration, $note) -ForegroundColor $color
}

Write-Progress -Activity "esmini 배치 실행" -Completed

# ---------------------------------------------------------------- 집계
$stamp      = Get-Date -Format "yyyyMMdd_HHmmss"
$csvPath    = Join-Path $SummaryDir ("run_summary_{0}.csv" -f $stamp)
$reportPath = Join-Path $SummaryDir ("run_report_{0}.md"  -f $stamp)

$rows | Export-Csv -LiteralPath $csvPath -NoTypeInformation -Encoding utf8

$pass      = @($rows | Where-Object { $_.Verdict -eq "PASS" }).Count
$fail      = @($rows | Where-Object { $_.Verdict -eq "FAIL" }).Count
$collided  = @($rows | Where-Object { $_.Collision }).Count
$timeouts  = @($rows | Where-Object { $_.Status -eq "TIMEOUT" }).Count
$missing   = @($rows | Where-Object { $_.Status -eq "MISSING" }).Count

$md = New-Object System.Collections.Generic.List[string]
$md.Add("# esmini 배치 실행 리포트")
$md.Add("")
$md.Add("- 실행 시각: $((Get-Date).ToString('s'))")
$md.Add("- 대상: $ScenarioDir ($StartIndex ~ $EndIndex)")
$md.Add("- 판정 기준: exit code 0 + .dat 생성 + 충돌 없음 -> PASS")
$md.Add("")
$md.Add("| 항목 | 수 |")
$md.Add("|---|---:|")
$md.Add("| 전체 | $($rows.Count) |")
$md.Add("| PASS | $pass |")
$md.Add("| FAIL | $fail |")
$md.Add("| 충돌 | $collided |")
$md.Add("| 타임아웃 | $timeouts |")
$md.Add("| 파일 없음 | $missing |")
$md.Add("")
$md.Add("| Scenario | Verdict | Status | Exit | Collision | Sec |")
$md.Add("|---|---|---|---:|---|---:|")
foreach ($r in $rows) {
    $md.Add("| $($r.Scenario) | $($r.Verdict) | $($r.Status) | $($r.ExitCode) | $($r.Collision) | $($r.DurationSec) |")
}
$md.Add("")
$md.Add("## FAIL 목록")
$failed = @($rows | Where-Object { $_.Verdict -eq "FAIL" })
if ($failed.Count -eq 0) {
    $md.Add("- 없음")
}
else {
    foreach ($f in $failed) {
        $md.Add("- **$($f.Scenario)** — Status=$($f.Status), Exit=$($f.ExitCode), Collision=$($f.Collision), Dat=$($f.DatFound) / 로그: $($f.Log)")
    }
}
Set-Content -LiteralPath $reportPath -Value $md -Encoding utf8

Write-Host ""
Write-Host "=== 완료 ===" -ForegroundColor Cyan
Write-Host ("PASS {0} / FAIL {1}  (충돌 {2}, 타임아웃 {3}, 없음 {4})" -f $pass, $fail, $collided, $timeouts, $missing)
Write-Host "CSV    : $csvPath"
Write-Host "리포트 : $reportPath"
Write-Host "dat    : $DatDir"

if ($fail -gt 0) { exit 1 } else { exit 0 }
