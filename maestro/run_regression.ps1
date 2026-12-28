param(
  [ValidateSet("smoke", "full")]
  [string]$Mode = "full"
)

$flows = if ($Mode -eq "smoke") {
  @("01_onboarding_project_chat.yaml", "02_goal_happy_path.yaml", "03_tier2_typed_confirm.yaml")
} else {
  Get-ChildItem "maestro/regression/*.yaml" | Sort-Object Name | ForEach-Object { $_.Name }
}

foreach ($f in $flows) {
  $path = "maestro/regression/$f"
  Write-Host "Running $path..."
  maestro test $path
  if ($LASTEXITCODE -ne 0) {
    Write-Warning "Flaky retry (1/1) for $path..."
    maestro test $path
    if ($LASTEXITCODE -ne 0) {
      Write-Error "FAILED after retry: $path"
      exit 1
    }
  }
}
Write-Host "All Maestro $Mode flows passed!"
