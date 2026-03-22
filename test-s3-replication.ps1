<#
.SYNOPSIS
    Test S3 replication between two endpoints.

.DESCRIPTION
    Creates test objects on a source bucket, waits for replication,
    then verifies they appear on the destination bucket with matching content.
    Cleans up test objects after verification.

.NOTES
    Requires: AWS CLI v2 installed and accessible in PATH.

.EXAMPLE
    .\test-s3-replication.ps1
    # Edit the CONFIGURATION section below before running.
#>

# ============================================
# CONFIGURATION - Edit these values
# ============================================
$endpointSrc  = "https://s3-source.example.com"
$endpointDst  = "https://s3-destination.example.com"
$bucketSrc    = "my-source-bucket"
$bucketDst    = "my-destination-bucket"
$profileSrc   = "src"
$profileDst   = "dst"
$objectCount  = 20         # number of test objects to create
$objectSizeKB = 1          # size of each object in KB
$prefix       = "test-objects"  # prefix/folder for test objects
$waitSeconds  = 10         # seconds to wait for replication before comparing
# ============================================
# END CONFIGURATION
# ============================================

$env:PYTHONWARNINGS = "ignore"  # suppress SSL warnings

Write-Host "=== S3 Replication Test ==="
Write-Host "  SRC: $endpointSrc / $bucketSrc"
Write-Host "  DST: $endpointDst / $bucketDst"
Write-Host ""

# --- Step 1: Create test objects on SOURCE ---
Write-Host "=== Step 1: Creating $objectCount test objects (${objectSizeKB}KB each) on SOURCE ==="

$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$testObjects = @()

for ($i = 1; $i -le $objectCount; $i++) {
    $content = -join ((65..90) + (97..122) + (48..57) | Get-Random -Count ($objectSizeKB * 1024) | ForEach-Object { [char]$_ })
    $key = "$prefix/test-$timestamp-$($i.ToString('D5')).txt"
    $tempFile = [System.IO.Path]::GetTempFileName()
    $content | Out-File -FilePath $tempFile -Encoding utf8 -NoNewline

    $result = aws s3api --endpoint-url $endpointSrc --profile $profileSrc put-object `
        --bucket $bucketSrc `
        --key $key `
        --body $tempFile `
        --no-verify-ssl 2>$null | ConvertFrom-Json

    $md5 = (Get-FileHash -Path $tempFile -Algorithm MD5).Hash.ToLower()
    Remove-Item $tempFile -Force

    $testObjects += @{
        Key       = $key
        MD5       = $md5
        SrcETag   = ($result.ETag -replace '"', '')
        Content   = $content
    }

    if ($i % 10 -eq 0 -or $i -eq $objectCount) {
        Write-Host "  Created $i / $objectCount on SOURCE"
    }
}

# --- Step 2: Wait for replication ---
Write-Host "`n=== Step 2: Waiting $waitSeconds seconds for replication... ==="
Start-Sleep -Seconds $waitSeconds

# --- Step 3: Compare objects on DESTINATION ---
Write-Host "`n=== Step 3: Comparing objects on DESTINATION ==="

$matchCount = 0
$mismatchCount = 0
$missingCount = 0

foreach ($obj in $testObjects) {
    $tempDst = [System.IO.Path]::GetTempFileName()

    # Try to download from destination
    aws s3api --endpoint-url $endpointDst --profile $profileDst get-object `
        --bucket $bucketDst `
        --key $obj.Key `
        $tempDst `
        --no-verify-ssl 2>$null | Out-Null

    if ($LASTEXITCODE -ne 0) {
        Write-Host "  MISSING on DST: $($obj.Key)" -ForegroundColor Red
        $missingCount++
        Remove-Item $tempDst -Force -ErrorAction SilentlyContinue
        continue
    }

    $dstMD5 = (Get-FileHash -Path $tempDst -Algorithm MD5).Hash.ToLower()
    Remove-Item $tempDst -Force

    if ($dstMD5 -eq $obj.MD5) {
        $matchCount++
    } else {
        Write-Host "  MISMATCH: $($obj.Key)" -ForegroundColor Yellow
        Write-Host "    SRC MD5: $($obj.MD5)"
        Write-Host "    DST MD5: $dstMD5"
        $mismatchCount++
    }
}

# --- Step 4: Also compare listing counts ---
Write-Host "`n=== Step 4: Comparing total object counts ==="

$srcCountRaw = aws s3api --endpoint-url $endpointSrc --profile $profileSrc list-objects-v2 --bucket $bucketSrc --prefix $prefix --no-verify-ssl --query "KeyCount" --output text 2>$null
$dstCountRaw = aws s3api --endpoint-url $endpointDst --profile $profileDst list-objects-v2 --bucket $bucketDst --prefix $prefix --no-verify-ssl --query "KeyCount" --output text 2>$null

Write-Host "  SRC object count ($bucketSrc): $srcCountRaw"
Write-Host "  DST object count ($bucketDst): $dstCountRaw"

# --- Step 5: Cleanup test objects from SOURCE ---
Write-Host "`n=== Step 5: Cleaning up test objects from SOURCE ==="
foreach ($obj in $testObjects) {
    aws s3api --endpoint-url $endpointSrc --profile $profileSrc delete-object --bucket $bucketSrc --key $obj.Key --no-verify-ssl 2>$null | Out-Null
}
Write-Host "  Deleted $($testObjects.Count) test objects from SOURCE"

# --- Summary ---
Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "  RESULTS" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  Objects tested : $($testObjects.Count)"
Write-Host "  Match (OK)     : $matchCount" -ForegroundColor Green
Write-Host "  Mismatch       : $mismatchCount" -ForegroundColor $(if ($mismatchCount -gt 0) { "Red" } else { "Green" })
Write-Host "  Missing on DST : $missingCount" -ForegroundColor $(if ($missingCount -gt 0) { "Red" } else { "Green" })
Write-Host "========================================" -ForegroundColor Cyan

if ($mismatchCount -eq 0 -and $missingCount -eq 0) {
    Write-Host "  PASS - Replication is working correctly!" -ForegroundColor Green
} else {
    Write-Host "  FAIL - Check replication status!" -ForegroundColor Red
}
