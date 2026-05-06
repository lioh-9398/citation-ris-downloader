param(
  [Parameter(Mandatory = $true)]
  [string]$InputCsv,

  [Parameter(Mandatory = $true)]
  [string]$OutputDir
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
$resolvedOut = (Resolve-Path -LiteralPath $OutputDir).Path
$records = Import-Csv -LiteralPath $InputCsv
$status = New-Object System.Collections.Generic.List[object]

foreach ($record in $records) {
  $id = $record.id
  $doi = $record.doi
  $title = $record.title

  if ([string]::IsNullOrWhiteSpace($id)) {
    $id = ($title -replace "[^\w.-]+", "_").Trim("_")
  }

  $safeId = $id -replace '[<>:"/\\|?*]', "_"
  $outPath = Join-Path $resolvedOut "$safeId.ris"
  $tmpPath = Join-Path $resolvedOut "$safeId.ris.tmp"

  if ([string]::IsNullOrWhiteSpace($doi)) {
    $status.Add([PSCustomObject]@{
      id = $safeId
      doi = ""
      title = $title
      status = "skipped"
      reason = "No DOI supplied; native DOI RIS cannot be downloaded."
      file = ""
    })
    continue
  }

  try {
    Invoke-WebRequest `
      -Uri "https://doi.org/$doi" `
      -Headers @{ Accept = "application/x-research-info-systems" } `
      -UseBasicParsing `
      -OutFile $tmpPath `
      -TimeoutSec 45

    $sample = Get-Content -LiteralPath $tmpPath -Raw
    $looksLikeRis = ($sample -match "(?m)^TY\s+-") -and ($sample -match "(?m)^ER\s+-")
    $looksLikeHtml = $sample -match "(?is)<html|<!doctype html"

    if ($looksLikeRis -and -not $looksLikeHtml) {
      Move-Item -LiteralPath $tmpPath -Destination $outPath -Force
      $status.Add([PSCustomObject]@{
        id = $safeId
        doi = $doi
        title = $title
        status = "downloaded_native_ris"
        reason = "Downloaded via DOI content negotiation without editing RIS contents."
        file = (Split-Path $outPath -Leaf)
      })
    } else {
      Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
      $status.Add([PSCustomObject]@{
        id = $safeId
        doi = $doi
        title = $title
        status = "failed"
        reason = "DOI endpoint did not return a valid RIS record."
        file = ""
      })
    }
  } catch {
    Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
    $status.Add([PSCustomObject]@{
      id = $safeId
      doi = $doi
      title = $title
      status = "failed"
      reason = $_.Exception.Message
      file = ""
    })
  }
}

$statusPath = Join-Path $resolvedOut "native_ris_status.csv"
$status | Export-Csv -NoTypeInformation -Encoding UTF8 -LiteralPath $statusPath
$status | Format-Table -AutoSize
