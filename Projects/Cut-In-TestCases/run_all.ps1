param(
	[Parameter(Mandatory = $true)]
	[string]$EsminiExe,

	[int]$StartIndex = 1,
	[int]$EndIndex = 50,
	[Nullable[double]]$FixedTimeStep = $null,
	[switch]$Headless
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path $EsminiExe)) {
	throw "esmini executable not found: $EsminiExe"
}

# Use script location as base so it runs from anywhere.
$BaseDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $BaseDir

$ResultsDir = Join-Path $BaseDir "results"
$DatDir = Join-Path $ResultsDir "dat"
$LogDir = Join-Path $ResultsDir "logs"
$SummaryDir = Join-Path $ResultsDir "summary"
$ChartDir = Join-Path $SummaryDir "charts"

New-Item -ItemType Directory -Force -Path $ResultsDir | Out-Null
New-Item -ItemType Directory -Force -Path $DatDir | Out-Null
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
New-Item -ItemType Directory -Force -Path $SummaryDir | Out-Null
New-Item -ItemType Directory -Force -Path $ChartDir | Out-Null

function Export-CsvSafe {
	param(
		[Parameter(Mandatory = $true)]
		[object]$InputObject,
		[Parameter(Mandatory = $true)]
		[string]$Path
	)

	for ($try = 1; $try -le 3; $try++) {
		try {
			$InputObject | Export-Csv -Path $Path -NoTypeInformation -Encoding utf8
			return $Path
		}
		catch {
			if ($try -eq 3) {
				$fallback = Join-Path (Split-Path -Parent $Path) (([IO.Path]::GetFileNameWithoutExtension($Path)) + "_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".csv")
				$InputObject | Export-Csv -Path $fallback -NoTypeInformation -Encoding utf8
				Write-Warning "File locked. Saved fallback CSV: $fallback"
				return $fallback
			}
		}
	}
}

function Set-ContentSafe {
	param(
		[Parameter(Mandatory = $true)]
		[string]$Path,
		[Parameter(Mandatory = $true)]
		[object[]]$Value
	)

	for ($try = 1; $try -le 3; $try++) {
		try {
			Set-Content -Path $Path -Value $Value -Encoding utf8
			return $Path
		}
		catch {
			if ($try -eq 3) {
				$fallback = Join-Path (Split-Path -Parent $Path) (([IO.Path]::GetFileNameWithoutExtension($Path)) + "_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".md")
				Set-Content -Path $fallback -Value $Value -Encoding utf8
				Write-Warning "File locked. Saved fallback report: $fallback"
				return $fallback
			}
		}
	}
}

$rows = @()

Write-Host "Start batch run: Experiment_$StartIndex to Experiment_$EndIndex"
Write-Host "BaseDir: $BaseDir"
Write-Host "esmini: $EsminiExe"
Write-Host ("Render mode: {0}" -f ($(if ($Headless.IsPresent) { "headless" } else { "window" })))
Write-Host "Collision rule: FAIL on collision"
if ($FixedTimeStep -ne $null) {
	Write-Host "Fixed timestep: $FixedTimeStep"
}
else {
	Write-Host "Fixed timestep: off (realtime mode)"
}
Write-Host ""

for ($i = $StartIndex; $i -le $EndIndex; $i++) {
	$scenarioName = "Experiment_{0}.xosc" -f $i
	$scenarioPath = Join-Path $BaseDir $scenarioName
	$datPath = Join-Path $DatDir ("Experiment_{0}.dat" -f $i)
	$logPath = Join-Path $LogDir ("Experiment_{0}.log" -f $i)

	if (-not (Test-Path $scenarioPath)) {
		$rows += [pscustomobject]@{
			Scenario    = $scenarioName
			Status      = "MISSING"
			ExitCode    = -999
			DatFile     = $datPath
			LogFile     = $logPath
			StartTime   = $null
			EndTime     = $null
			DurationSec = $null
		}
		Write-Warning "Missing scenario: $scenarioName"
		continue
	}

	Write-Host ("Running {0} ({1}/{2})" -f $scenarioName, ($i - $StartIndex + 1), ($EndIndex - $StartIndex + 1))
	$start = Get-Date

	$args = @(
		"--osc", $scenarioPath,
		"--record", $datPath,
		"--window", "60", "60", "1280", "720"
	)

	# Turn on collision detection so collisions are reported during simulation.
	$args += "--collision"

	if ($FixedTimeStep -ne $null) {
		$args += @("--fixed_timestep", $FixedTimeStep.ToString())
	}

	if ($Headless.IsPresent) {
		$args += "--headless"
	}

	try {
		& $EsminiExe @args *>&1 | Tee-Object -FilePath $logPath | Out-Null
		$exitCode = $LASTEXITCODE
	}
	catch {
		$_ | Out-File -FilePath $logPath -Append -Encoding utf8
		$exitCode = -1
	}

	$end = Get-Date
	$duration = [math]::Round((New-TimeSpan -Start $start -End $end).TotalSeconds, 3)
	$collisionDetected = $false
	if (Test-Path $logPath) {
		$collisionEvents = Select-String -Path $logPath -Pattern 'Collision between|crash' -CaseSensitive:$false -SimpleMatch:$false -ErrorAction SilentlyContinue |
			Where-Object {
				$_.Line -notmatch '(?i)Player options' -and
				$_.Line -notmatch '(?i)dissolved'
			}
		$collisionDetected = @($collisionEvents).Count -gt 0
	}
	$status = if ($exitCode -eq 0) { "OK" } else { "FAIL" }

	$rows += [pscustomobject]@{
		Scenario    = $scenarioName
		Status      = $status
		ExitCode    = $exitCode
		Collision   = $collisionDetected
		DatFile     = $datPath
		LogFile     = $logPath
		StartTime   = $start.ToString("s")
		EndTime     = $end.ToString("s")
		DurationSec = $duration
	}

	if ($collisionDetected) {
		Write-Host ("[{0}] {1} (exit={2}, collision=YES, {3}s)" -f $status, $scenarioName, $exitCode, $duration)
	}
	else {
		Write-Host ("[{0}] {1} (exit={2}, {3}s)" -f $status, $scenarioName, $exitCode, $duration)
	}
}

$summaryCsv = Join-Path $SummaryDir "run_summary.csv"
$summaryCsv = Export-CsvSafe -InputObject $rows -Path $summaryCsv

$reportRows = foreach ($r in $rows) {
	$resultExists = $false
	if ($r.DatFile) {
		$resultExists = Test-Path $r.DatFile
	}

	$collisionDetected = $false
	if ($null -ne $r.PSObject.Properties['Collision']) {
		$collisionDetected = [bool]$r.Collision
	}

	$verdict = if ($r.Status -eq "OK" -and $resultExists -and -not $collisionDetected) { "PASS" } else { "FAIL" }

	[pscustomobject]@{
		Scenario    = $r.Scenario
		Verdict     = $verdict
		RunStatus   = $r.Status
		ExitCode    = $r.ExitCode
		Collision   = $collisionDetected
		ResultFile  = $r.DatFile
		ResultFound = $resultExists
		LogFile     = $r.LogFile
		DurationSec = $r.DurationSec
	}
}

$finalCsv = Join-Path $SummaryDir "final_pass_fail.csv"
$finalCsv = Export-CsvSafe -InputObject $reportRows -Path $finalCsv

$okCount = @($rows | Where-Object { $_.Status -eq "OK" }).Count
$failCount = @($rows | Where-Object { $_.Status -eq "FAIL" }).Count
$missCount = @($rows | Where-Object { $_.Status -eq "MISSING" }).Count

$passCount = @($reportRows | Where-Object { $_.Verdict -eq "PASS" }).Count
$finalFailCount = @($reportRows | Where-Object { $_.Verdict -eq "FAIL" }).Count

$passFailChartPath = Join-Path $ChartDir "pass_fail_pie.png"
$durationChartPath = Join-Path $ChartDir "duration_by_scenario.png"
$chartNotes = @()

try {
	Add-Type -AssemblyName System.Windows.Forms.DataVisualization -ErrorAction Stop

	$pieChart = New-Object System.Windows.Forms.DataVisualization.Charting.Chart
	$pieChart.Width = 900
	$pieChart.Height = 520
	$pieChart.BackColor = [System.Drawing.Color]::White
	$pieArea = New-Object System.Windows.Forms.DataVisualization.Charting.ChartArea "PieArea"
	$pieChart.ChartAreas.Add($pieArea)
	$pieSeries = New-Object System.Windows.Forms.DataVisualization.Charting.Series "Verdict"
	$pieSeries.ChartType = [System.Windows.Forms.DataVisualization.Charting.SeriesChartType]::Pie
	$pieSeries.IsValueShownAsLabel = $true
	$null = $pieSeries.Points.AddXY("PASS", $passCount)
	$null = $pieSeries.Points.AddXY("FAIL", $finalFailCount)
	$pieSeries.Points[0].Color = [System.Drawing.Color]::FromArgb(40, 167, 69)
	$pieSeries.Points[1].Color = [System.Drawing.Color]::FromArgb(220, 53, 69)
	$pieChart.Series.Add($pieSeries)
	$pieChart.Titles.Add("PASS vs FAIL") | Out-Null
	$pieChart.SaveImage($passFailChartPath, [System.Windows.Forms.DataVisualization.Charting.ChartImageFormat]::Png)

	$barChart = New-Object System.Windows.Forms.DataVisualization.Charting.Chart
	$barChart.Width = 1300
	$barChart.Height = 620
	$barChart.BackColor = [System.Drawing.Color]::White
	$barArea = New-Object System.Windows.Forms.DataVisualization.Charting.ChartArea "DurationArea"
	$barArea.AxisX.Interval = 1
	$barArea.AxisX.LabelStyle.Angle = -60
	$barArea.AxisY.Title = "Duration (s)"
	$barChart.ChartAreas.Add($barArea)
	$barSeries = New-Object System.Windows.Forms.DataVisualization.Charting.Series "Duration"
	$barSeries.ChartType = [System.Windows.Forms.DataVisualization.Charting.SeriesChartType]::Column
	$barSeries.IsValueShownAsLabel = $false

	foreach ($row in $reportRows) {
		$duration = 0.0
		if ($row.DurationSec -ne $null -and [double]::TryParse($row.DurationSec.ToString(), [ref]$duration)) {
			$pointIndex = $barSeries.Points.AddXY($row.Scenario, $duration)
		}
		else {
			$pointIndex = $barSeries.Points.AddXY($row.Scenario, 0.0)
		}

		if ($row.Verdict -eq "FAIL") {
			$barSeries.Points[$pointIndex].Color = [System.Drawing.Color]::FromArgb(220, 53, 69)
		}
		else {
			$barSeries.Points[$pointIndex].Color = [System.Drawing.Color]::FromArgb(40, 167, 69)
		}
	}

	$barChart.Series.Add($barSeries)
	$barChart.Titles.Add("Scenario Duration") | Out-Null
	$barChart.SaveImage($durationChartPath, [System.Windows.Forms.DataVisualization.Charting.ChartImageFormat]::Png)
}
catch {
	$chartNotes += "Chart generation skipped: $($_.Exception.Message)"
}

$reportMd = Join-Path $SummaryDir "final_report.md"
$failedScenarios = @($reportRows | Where-Object { $_.Verdict -eq "FAIL" })

$md = @()
$md += "# Final Pass/Fail Report"
$md += ""
$md += "- GeneratedAt: $((Get-Date).ToString('s'))"
$md += "- ScenarioRange: Experiment_$StartIndex to Experiment_$EndIndex"
$md += "- Total: $(@($reportRows).Count)"
$md += "- PASS: $passCount"
$md += "- FAIL: $finalFailCount"
$md += ""
$md += "## Criteria"
$md += "- PASS: esmini exit code is 0, result dat file exists, and no collision detected"
$md += "- FAIL: otherwise"
$md += ""
$md += "## Output Files"
$md += "- Summary CSV: $summaryCsv"
$md += "- Final Pass/Fail CSV: $finalCsv"
$md += "- PASS/FAIL Chart: $passFailChartPath"
$md += "- Duration Chart: $durationChartPath"
$md += ""
$md += "## Run Summary Table"
$md += "| Scenario | Verdict | RunStatus | Collision | DurationSec |"
$md += "|---|---|---|---|---:|"
foreach ($row in $reportRows) {
	$md += "| $($row.Scenario) | $($row.Verdict) | $($row.RunStatus) | $($row.Collision) | $($row.DurationSec) |"
}
$md += ""
$md += "## Graphs"
if (Test-Path $passFailChartPath) {
	$md += "![Pass Fail Pie](charts/pass_fail_pie.png)"
}
if (Test-Path $durationChartPath) {
	$md += "![Duration By Scenario](charts/duration_by_scenario.png)"
}
if (@($chartNotes).Count -gt 0) {
	$md += ""
	$md += "## Chart Notes"
	foreach ($note in $chartNotes) {
		$md += "- $note"
	}
}
$md += ""
$md += "## Failed Scenarios"

if ($failedScenarios.Count -eq 0) {
	$md += "- None"
}
else {
	foreach ($f in $failedScenarios) {
		$md += "- $($f.Scenario): RunStatus=$($f.RunStatus), ExitCode=$($f.ExitCode), Collision=$($f.Collision), ResultFound=$($f.ResultFound)"
	}
}

$reportMd = Set-ContentSafe -Path $reportMd -Value $md

Write-Host ""
Write-Host "Batch completed"
Write-Host "OK: $okCount / FAIL: $failCount / MISSING: $missCount"
Write-Host "Summary: $summaryCsv"
Write-Host "Final PASS/FAIL: PASS=$passCount / FAIL=$finalFailCount"
Write-Host "Final CSV: $finalCsv"
Write-Host "Final Report: $reportMd"