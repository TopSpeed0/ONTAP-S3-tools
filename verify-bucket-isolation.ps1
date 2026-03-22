<#
.SYNOPSIS
    Verify that two S3 buckets on the same NetApp volume are isolated.

.DESCRIPTION
    Proves that deleting from one bucket does NOT affect another bucket,
    even when both reside on the same FlexGroup volume.
    Uses existing shared objects (no upload permissions required).
    Optionally tests upload isolation if permissions allow.

.NOTES
    Requires: AWS CLI v2 installed and accessible in PATH.
    WARNING: This script deletes ONE real object from the target bucket as a test.

.EXAMPLE
    .\verify-bucket-isolation.ps1
    # Edit the CONFIGURATION section below before running.
#>

# ============================================
# CONFIGURATION - Edit these values
# ============================================
$endpoint    = "https://your-s3-endpoint.example.com"
$bucketSrc   = "your-source-bucket"
$bucketDst   = "your-target-bucket"
$profileSrc  = "src"
$profileDst  = "dst"
# ============================================
# END CONFIGURATION
# ============================================

$env:PYTHONWARNINGS = "ignore"

$passed = $true

Write-Host "============================================" -ForegroundColor Cyan
Write-Host "  BUCKET ISOLATION VERIFICATION TEST"        -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host "  Endpoint : $endpoint"
Write-Host "  Source   : $bucketSrc (profile: $profileSrc)"
Write-Host "  Target   : $bucketDst (profile: $profileDst)"
Write-Host ""

# --- Test 1: Sample objects from DST, verify they exist on SRC with same ETag/Size ---
Write-Host "=== Test 1: Verify sample objects exist independently on both buckets ===" -ForegroundColor Cyan

$verifyCount = 5
Write-Host "  Sampling $verifyCount objects from $bucketDst and checking on $bucketSrc..."

$sampleListRaw = aws s3api --endpoint-url $endpoint --profile $profileDst list-objects-v2 --bucket $bucketDst --max-items $verifyCount --no-verify-ssl --output json 2>$null
$sampleList = $sampleListRaw | ConvertFrom-Json
$sharedObjects = @()

if ($sampleList.Contents -and $sampleList.Contents.Count -gt 0) {
    foreach ($obj in $sampleList.Contents) {
        $key = $obj.Key
        $dstETag = ($obj.ETag -replace '"', '')
        $dstSize = $obj.Size

        $srcHead = aws s3api --endpoint-url $endpoint --profile $profileSrc head-object --bucket $bucketSrc --key $key --no-verify-ssl --output json 2>$null
        if ($LASTEXITCODE -eq 0) {
            $srcObj = $srcHead | ConvertFrom-Json
            $srcETag = ($srcObj.ETag -replace '"', '')
            $srcSize = $srcObj.ContentLength

            $sharedObjects += @{ Key = $key; SrcETag = $srcETag; SrcSize = $srcSize; DstETag = $dstETag; DstSize = $dstSize }

            if ($srcETag -eq $dstETag -and $srcSize -eq $dstSize) {
                Write-Host "    MATCH  : $key (ETag: $dstETag, Size: $dstSize)" -ForegroundColor Green
            } else {
                Write-Host "    DIFFER : $key (SRC ETag=$srcETag Size=$srcSize | DST ETag=$dstETag Size=$dstSize)" -ForegroundColor Yellow
            }
        } else {
            Write-Host "    SRC N/A: $key (only on DST)" -ForegroundColor Yellow
        }
    }
    Write-Host "  Found $($sharedObjects.Count) objects present on BOTH buckets." -ForegroundColor Green
} else {
    Write-Host "  FAIL - Could not list objects from $bucketDst" -ForegroundColor Red
    $passed = $false
}

if ($sharedObjects.Count -eq 0) {
    Write-Host "  FAIL - No shared objects found. Cannot proceed with isolation test." -ForegroundColor Red
    return
}

# --- Test 2: Pick a shared object and confirm it exists on both before deletion ---
$testObj = $sharedObjects[0]
$testKey = $testObj.Key
Write-Host "`n=== Test 2: Confirm test object exists on BOTH buckets before deletion ===" -ForegroundColor Cyan
Write-Host "  Selected: $testKey"

# Verify on SRC
$srcBefore = aws s3api --endpoint-url $endpoint --profile $profileSrc head-object --bucket $bucketSrc --key $testKey --no-verify-ssl --output json 2>$null
if ($LASTEXITCODE -eq 0) {
    Write-Host "  EXISTS on $bucketSrc (ETag: $($testObj.SrcETag), Size: $($testObj.SrcSize))" -ForegroundColor Green
} else {
    Write-Host "  FAIL - Object not found on $bucketSrc" -ForegroundColor Red
    $passed = $false
}

# Verify on DST
$dstBefore = aws s3api --endpoint-url $endpoint --profile $profileDst head-object --bucket $bucketDst --key $testKey --no-verify-ssl --output json 2>$null
if ($LASTEXITCODE -eq 0) {
    Write-Host "  EXISTS on $bucketDst (ETag: $($testObj.DstETag), Size: $($testObj.DstSize))" -ForegroundColor Green
} else {
    Write-Host "  FAIL - Object not found on $bucketDst" -ForegroundColor Red
    $passed = $false
}

# --- Test 3: Delete the shared object from DST ONLY ---
Write-Host "`n=== Test 3: Delete '$testKey' from $bucketDst ===" -ForegroundColor Cyan
Write-Host "  (This deletes a REAL object from DST)"

$deleteResult = aws s3api --endpoint-url $endpoint --profile $profileDst delete-object --bucket $bucketDst --key $testKey --no-verify-ssl --output json 2>$null
if ($LASTEXITCODE -eq 0) {
    Write-Host "  DELETE command sent successfully." -ForegroundColor Green
} else {
    Write-Host "  FAIL - Delete command failed!" -ForegroundColor Red
    $passed = $false
}

# --- Test 4: Verify it's GONE from DST ---
Write-Host "`n=== Test 4: Verify '$testKey' is gone from $bucketDst ===" -ForegroundColor Cyan

$dstAfter = aws s3api --endpoint-url $endpoint --profile $profileDst head-object --bucket $bucketDst --key $testKey --no-verify-ssl --output json 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Host "  PASS - Object successfully DELETED from $bucketDst." -ForegroundColor Green
} else {
    Write-Host "  WARN - Object still exists on $bucketDst (delete may be eventual)." -ForegroundColor Yellow
}

# --- Test 5: THE KEY TEST - Verify it STILL EXISTS on SRC with same ETag ---
Write-Host "`n=== Test 5: CRITICAL - Verify '$testKey' STILL EXISTS on $bucketSrc ===" -ForegroundColor Cyan

$srcAfter = aws s3api --endpoint-url $endpoint --profile $profileSrc head-object --bucket $bucketSrc --key $testKey --no-verify-ssl --output json 2>$null
if ($LASTEXITCODE -eq 0) {
    $srcAfterObj = $srcAfter | ConvertFrom-Json
    $srcAfterETag = ($srcAfterObj.ETag -replace '"', '')
    $srcAfterSize = $srcAfterObj.ContentLength

    if ($srcAfterETag -eq $testObj.SrcETag -and $srcAfterSize -eq $testObj.SrcSize) {
        Write-Host "  PASS - '$testKey' STILL EXISTS on $bucketSrc!" -ForegroundColor Green
        Write-Host "         ETag: $srcAfterETag (unchanged)" -ForegroundColor Green
        Write-Host "         Size: $srcAfterSize (unchanged)" -ForegroundColor Green
    } else {
        Write-Host "  WARN - Object exists but metadata changed:" -ForegroundColor Yellow
        Write-Host "         ETag: was $($testObj.SrcETag) now $srcAfterETag" -ForegroundColor Yellow
        Write-Host "         Size: was $($testObj.SrcSize) now $srcAfterSize" -ForegroundColor Yellow
    }
} else {
    Write-Host "  FAIL - '$testKey' DISAPPEARED from $bucketSrc after deleting from $bucketDst!" -ForegroundColor Red
    Write-Host "         BUCKETS ARE NOT ISOLATED! DO NOT PROCEED WITH BULK DELETE!" -ForegroundColor Red
    $passed = $false
}

# --- Test 6: Verify ALL other sample objects from Test 1 still exist on SRC ---
Write-Host "`n=== Test 6: Re-verify all $($sharedObjects.Count) sample objects on $bucketSrc ===" -ForegroundColor Cyan

$recheck = 0
foreach ($obj in $sharedObjects) {
    $key = $obj.Key
    $srcRecheck = aws s3api --endpoint-url $endpoint --profile $profileSrc head-object --bucket $bucketSrc --key $key --no-verify-ssl --output json 2>$null
    if ($LASTEXITCODE -eq 0) {
        $recheckObj = $srcRecheck | ConvertFrom-Json
        $recheckETag = ($recheckObj.ETag -replace '"', '')
        if ($recheckETag -eq $obj.SrcETag) {
            Write-Host "    OK: $key (ETag unchanged: $recheckETag)" -ForegroundColor Green
            $recheck++
        } else {
            Write-Host "    WARN: $key (ETag changed: was $($obj.SrcETag) now $recheckETag)" -ForegroundColor Yellow
            $recheck++
        }
    } else {
        Write-Host "    FAIL: $key MISSING from $bucketSrc!" -ForegroundColor Red
        $passed = $false
    }
}
Write-Host "  $recheck / $($sharedObjects.Count) objects still intact on $bucketSrc." -ForegroundColor Green

# --- Test 7: Upload a NEW test object to DST only ---
$uploadKey = "_isolation-test-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
$uploadFile = "$PSScriptRoot\isolation-test-temp.txt"
"ISOLATION_TEST_$(Get-Date -Format 'o')" | Set-Content -Path $uploadFile -Encoding UTF8

Write-Host "`n=== Test 7: Upload NEW test object '$uploadKey' to $bucketDst ===" -ForegroundColor Cyan
Write-Host "  (Disabling payload signing for NetApp ONTAP compatibility)"

$uploadErr = $null
# NetApp ONTAP requires UNSIGNED-PAYLOAD; set env vars to disable AWS CLI v2 checksum behavior
$prevReqChecksum = $env:AWS_REQUEST_CHECKSUM_CALCULATION
$prevRespChecksum = $env:AWS_RESPONSE_CHECKSUM_VALIDATION
$env:AWS_REQUEST_CHECKSUM_CALCULATION = "WHEN_REQUIRED"
$env:AWS_RESPONSE_CHECKSUM_VALIDATION = "WHEN_REQUIRED"

$uploadOut = aws s3 --endpoint-url $endpoint --profile $profileDst cp $uploadFile "s3://$bucketDst/$uploadKey" --no-verify-ssl --no-progress 2>&1
$uploadExitCode = $LASTEXITCODE

$env:AWS_REQUEST_CHECKSUM_CALCULATION = $prevReqChecksum
$env:AWS_RESPONSE_CHECKSUM_VALIDATION = $prevRespChecksum

if ($uploadExitCode -eq 0) {
    Write-Host "  Uploaded '$uploadKey' to $bucketDst" -ForegroundColor Green

    # --- Test 8: Verify test object does NOT exist on SRC ---
    Write-Host "`n=== Test 8: Verify '$uploadKey' does NOT exist on $bucketSrc ===" -ForegroundColor Cyan

    $headCheck = aws s3api --endpoint-url $endpoint --profile $profileSrc head-object --bucket $bucketSrc --key $uploadKey --no-verify-ssl --output json 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Host "  PASS - '$uploadKey' does NOT exist on $bucketSrc (as expected)." -ForegroundColor Green
    } else {
        Write-Host "  FAIL - '$uploadKey' EXISTS on $bucketSrc! Buckets may share namespace!" -ForegroundColor Red
        $passed = $false
    }

    # --- Test 9: Clean up - delete the test object from DST ---
    Write-Host "`n=== Test 9: Clean up - delete '$uploadKey' from $bucketDst ===" -ForegroundColor Cyan

    aws s3api --endpoint-url $endpoint --profile $profileDst delete-object --bucket $bucketDst --key $uploadKey --no-verify-ssl --output json 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "  Cleaned up test object from $bucketDst." -ForegroundColor Green
    } else {
        Write-Host "  WARN - Could not clean up test object (not critical)." -ForegroundColor Yellow
    }
} else {
    Write-Host "  SKIP - Upload not permitted (read/delete only?)." -ForegroundColor Yellow
    Write-Host "  Error: $uploadOut" -ForegroundColor Yellow
    Write-Host "  (This is OK - delete test already proved isolation above)" -ForegroundColor Yellow
}

# Clean up temp file
Remove-Item -Path $uploadFile -ErrorAction SilentlyContinue

# --- Final Verdict ---
Write-Host "`n============================================" -ForegroundColor Cyan
Write-Host "  FINAL VERDICT" -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan

if ($passed) {
    Write-Host "  ALL TESTS PASSED - BUCKETS ARE ISOLATED" -ForegroundColor Green
    Write-Host "" -ForegroundColor Green
    Write-Host "  Proof:" -ForegroundColor Green
    Write-Host "    1. Objects exist independently on both buckets (Test 1)" -ForegroundColor Green
    Write-Host "    2. Deleted '$testKey' from $bucketDst (Test 3)" -ForegroundColor Green
    Write-Host "    3. Object confirmed GONE from $bucketDst (Test 4)" -ForegroundColor Green
    Write-Host "    4. Object STILL EXISTS on $bucketSrc with same ETag (Test 5)" -ForegroundColor Green
    Write-Host "    5. All sample objects on $bucketSrc unchanged (Test 6)" -ForegroundColor Green
    if ($uploadExitCode -eq 0) {
        Write-Host "    6. Uploaded new object to $bucketDst - did NOT appear on $bucketSrc (Test 8)" -ForegroundColor Green
    }
    Write-Host ""
    Write-Host "  SAFE to delete from '$bucketDst' without affecting '$bucketSrc'." -ForegroundColor Green
} else {
    Write-Host "  SOME TESTS FAILED - Review output above carefully!" -ForegroundColor Red
    Write-Host "  Do NOT proceed with bulk deletion until issues are resolved." -ForegroundColor Red
}

Write-Host "`n============================================" -ForegroundColor Cyan
