<#
.SYNOPSIS
    Compare all S3 objects between two buckets on different endpoints.

.DESCRIPTION
    Lists all objects on a source and destination S3-compatible bucket,
    then compares every object by key, ETag (MD5), and size.
    Useful for validating SnapMirror or S3 replication between NetApp SVMs.
    Exports a CSV report with any differences found.

.NOTES
    Requires: AWS CLI v2 installed and accessible in PATH.

.EXAMPLE
    .\compare-s3-buckets.ps1
    # Edit the CONFIGURATION section below before running.
#>

# ============================================
# CONFIGURATION - Edit these values
# ============================================
$endpointSrc = "https://s3-source.example.com"
$endpointDst = "https://s3-destination.example.com"
$bucketSrc   = "my-source-bucket"
$bucketDst   = "my-destination-bucket"

# AWS credentials for source endpoint
$srcAccessKey = "YOUR_SRC_ACCESS_KEY_ID"
$srcSecretKey = "YOUR_SRC_SECRET_ACCESS_KEY"

# AWS credentials for destination endpoint
$dstAccessKey = "YOUR_DST_ACCESS_KEY_ID"
$dstSecretKey = "YOUR_DST_SECRET_ACCESS_KEY"

# Optional: prefix filter (leave empty to compare all objects)
$prefixFilter = ""

# ============================================
# END CONFIGURATION
# ============================================

$profileSrc = "s3-compare-src"
$profileDst = "s3-compare-dst"
$env:PYTHONWARNINGS = "ignore"

# --- Configure AWS profiles ---
Write-Host "=== Configuring AWS profiles... ===" -ForegroundColor Cyan

aws configure set aws_access_key_id $srcAccessKey --profile $profileSrc
aws configure set aws_secret_access_key $srcSecretKey --profile $profileSrc
aws configure set region "us-east-1" --profile $profileSrc

aws configure set aws_access_key_id $dstAccessKey --profile $profileDst
aws configure set aws_secret_access_key $dstSecretKey --profile $profileDst
aws configure set region "us-east-1" --profile $profileDst

Write-Host "  Profile '$profileSrc' -> $endpointSrc"
Write-Host "  Profile '$profileDst' -> $endpointDst"

$batchSize = 1000
$totalCompared = 0
$matchCount = 0
$mismatchCount = 0
$missingOnDst = 0
$missingOnSrc = 0
$srcOnlyKeys = @()
$dstOnlyKeys = @()
$mismatchKeys = @()

Write-Host "`n=== S3 Full Bucket Comparison ===" -ForegroundColor Cyan
Write-Host "  SRC: $endpointSrc / $bucketSrc"
Write-Host "  DST: $endpointDst / $bucketDst"
if ($prefixFilter) { Write-Host "  Prefix filter: $prefixFilter" }
Write-Host ""

# --- Step 1: List ALL objects on SOURCE ---
Write-Host "=== Step 1: Listing all objects on SOURCE... ==="
$srcObjects = @{}
$srcToken = $null
$srcTotal = 0
do {
    $cmd = "aws s3api --endpoint-url $endpointSrc --profile $profileSrc list-objects-v2 --bucket $bucketSrc --max-items $batchSize --no-verify-ssl --output json"
    if ($prefixFilter) { $cmd += " --prefix `"$prefixFilter`"" }
    if ($srcToken) { $cmd += " --starting-token `"$srcToken`"" }

    $raw = Invoke-Expression $cmd 2>$null
    $data = $raw | ConvertFrom-Json

    if ($data.Contents) {
        foreach ($obj in $data.Contents) {
            $srcObjects[$obj.Key] = @{
                ETag = ($obj.ETag -replace '"', '')
                Size = $obj.Size
            }
            $srcTotal++
        }
        Write-Host "  Listed $srcTotal objects so far..."
    }
    $srcToken = $data.NextToken
} while ($srcToken)
Write-Host "  SOURCE total: $srcTotal objects" -ForegroundColor Green

# --- Step 2: List ALL objects on DESTINATION ---
Write-Host "`n=== Step 2: Listing all objects on DESTINATION... ==="
$dstObjects = @{}
$dstToken = $null
$dstTotal = 0
do {
    $cmd = "aws s3api --endpoint-url $endpointDst --profile $profileDst list-objects-v2 --bucket $bucketDst --max-items $batchSize --no-verify-ssl --output json"
    if ($prefixFilter) { $cmd += " --prefix `"$prefixFilter`"" }
    if ($dstToken) { $cmd += " --starting-token `"$dstToken`"" }

    $raw = Invoke-Expression $cmd 2>$null
    $data = $raw | ConvertFrom-Json

    if ($data.Contents) {
        foreach ($obj in $data.Contents) {
            $dstObjects[$obj.Key] = @{
                ETag = ($obj.ETag -replace '"', '')
                Size = $obj.Size
            }
            $dstTotal++
        }
        Write-Host "  Listed $dstTotal objects so far..."
    }
    $dstToken = $data.NextToken
} while ($dstToken)
Write-Host "  DESTINATION total: $dstTotal objects" -ForegroundColor Green

# --- Step 3: Compare SRC -> DST ---
Write-Host "`n=== Step 3: Comparing SRC -> DST... ==="
$i = 0
foreach ($key in $srcObjects.Keys) {
    $i++
    if ($i % 5000 -eq 0) { Write-Host "  Compared $i / $srcTotal..." }

    if (-not $dstObjects.ContainsKey($key)) {
        $missingOnDst++
        $srcOnlyKeys += $key
    } else {
        $srcETag = $srcObjects[$key].ETag
        $dstETag = $dstObjects[$key].ETag
        $srcSize = $srcObjects[$key].Size
        $dstSize = $dstObjects[$key].Size

        if ($srcSize -ne $dstSize) {
            $mismatchCount++
            $mismatchKeys += @{ Key = $key; Reason = "Size: SRC=$srcSize DST=$dstSize" }
        } elseif ($srcETag -ne $dstETag) {
            $mismatchCount++
            $mismatchKeys += @{ Key = $key; Reason = "ETag: SRC=$srcETag DST=$dstETag" }
        } else {
            $matchCount++
        }
        $totalCompared++
    }
}

# --- Step 4: Find objects only on DST ---
Write-Host "`n=== Step 4: Checking for extra objects on DST... ==="
foreach ($key in $dstObjects.Keys) {
    if (-not $srcObjects.ContainsKey($key)) {
        $missingOnSrc++
        $dstOnlyKeys += $key
    }
}

# --- Report ---
Write-Host "`n============================================" -ForegroundColor Cyan
Write-Host "  FULL COMPARISON RESULTS" -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host "  SRC objects         : $srcTotal"
Write-Host "  DST objects         : $dstTotal"
Write-Host "  Matching (ETag+Size): $matchCount" -ForegroundColor Green
Write-Host "  Mismatched          : $mismatchCount" -ForegroundColor $(if ($mismatchCount -gt 0) { "Red" } else { "Green" })
Write-Host "  Only on SRC (missing on DST): $missingOnDst" -ForegroundColor $(if ($missingOnDst -gt 0) { "Red" } else { "Green" })
Write-Host "  Only on DST (extra)         : $missingOnSrc" -ForegroundColor $(if ($missingOnSrc -gt 0) { "Yellow" } else { "Green" })
Write-Host "============================================" -ForegroundColor Cyan

if ($mismatchKeys.Count -gt 0) {
    Write-Host "`n  First 20 mismatched objects:" -ForegroundColor Red
    $mismatchKeys | Select-Object -First 20 | ForEach-Object {
        Write-Host "    $($_.Key) - $($_.Reason)"
    }
}

if ($srcOnlyKeys.Count -gt 0) {
    Write-Host "`n  First 20 objects missing on DST:" -ForegroundColor Red
    $srcOnlyKeys | Select-Object -First 20 | ForEach-Object { Write-Host "    $_" }
}

if ($dstOnlyKeys.Count -gt 0) {
    Write-Host "`n  First 20 extra objects on DST:" -ForegroundColor Yellow
    $dstOnlyKeys | Select-Object -First 20 | ForEach-Object { Write-Host "    $_" }
}

if ($mismatchCount -eq 0 -and $missingOnDst -eq 0 -and $missingOnSrc -eq 0) {
    Write-Host "`n  PASS - All $matchCount objects are identical!" -ForegroundColor Green
} else {
    Write-Host "`n  FAIL - Differences found!" -ForegroundColor Red
}

# Export diff report to CSV
$exportPath = "$PSScriptRoot\s3-compare-results-$(Get-Date -Format 'yyyyMMdd-HHmmss').csv"
$exportData = @()
foreach ($k in $mismatchKeys) { $exportData += [PSCustomObject]@{ Key=$k.Key; Status="MISMATCH"; Detail=$k.Reason } }
foreach ($k in $srcOnlyKeys)  { $exportData += [PSCustomObject]@{ Key=$k; Status="MISSING_ON_DST"; Detail="" } }
foreach ($k in $dstOnlyKeys)  { $exportData += [PSCustomObject]@{ Key=$k; Status="EXTRA_ON_DST"; Detail="" } }
if ($exportData.Count -gt 0) {
    $exportData | Export-Csv -Path $exportPath -NoTypeInformation
    Write-Host "`n  Diff report saved to: $exportPath" -ForegroundColor Yellow
} else {
    Write-Host "`n  No differences to export." -ForegroundColor Green
}
