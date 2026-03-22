<#
.SYNOPSIS
    Create test objects in an S3 bucket.

.DESCRIPTION
    Generates random test objects in an S3 bucket for testing purposes.
    Useful for validating replication, comparing buckets, or load testing.

.NOTES
    Requires: AWS CLI v2 installed and accessible in PATH.
    Note: For NetApp ONTAP, if put-object fails with x-amz-content-sha256 error,
    set $env:AWS_REQUEST_CHECKSUM_CALCULATION = "WHEN_REQUIRED" before running.

.EXAMPLE
    .\create-s3-test-objects.ps1
    # Edit the CONFIGURATION section below before running.
#>

# ============================================
# CONFIGURATION - Edit these values
# ============================================
$endpoint     = "https://your-s3-endpoint.example.com"
$bucket       = "your-bucket-name"
$profile      = "your-aws-profile"
$objectCount  = 100        # number of test objects to create
$objectSizeKB = 1          # size of each object in KB
$prefix       = "test-objects"  # prefix/folder for test objects
# ============================================
# END CONFIGURATION
# ============================================

$env:PYTHONWARNINGS = "ignore"  # suppress SSL warnings

Write-Host "=== Creating $objectCount test objects (${objectSizeKB}KB each) in s3://$bucket/$prefix/ ==="

# Generate random content once and reuse
$content = -join ((65..90) + (97..122) + (48..57) | Get-Random -Count ($objectSizeKB * 1024) | ForEach-Object { [char]$_ })
$tempFile = [System.IO.Path]::GetTempFileName()
$content | Out-File -FilePath $tempFile -Encoding utf8 -NoNewline

$totalCreated = 0
for ($i = 1; $i -le $objectCount; $i++) {
    $key = "$prefix/test-object-$(Get-Date -Format 'yyyyMMdd-HHmmss')-$($i.ToString('D5')).txt"

    aws s3api --endpoint-url $endpoint --profile $profile put-object `
        --bucket $bucket `
        --key $key `
        --body $tempFile `
        --no-verify-ssl 2>$null | Out-Null

    if ($LASTEXITCODE -eq 0) {
        $totalCreated++
        if ($i % 10 -eq 0 -or $i -eq $objectCount) {
            Write-Host "  Created $totalCreated / $objectCount objects..."
        }
    } else {
        Write-Host "  FAILED to create object: $key"
    }
}

Remove-Item $tempFile -Force

Write-Host "`n=== Verifying: Listing objects under s3://$bucket/$prefix/ ==="
aws s3api --endpoint-url $endpoint --profile $profile list-objects-v2 --bucket $bucket --prefix $prefix --no-verify-ssl --query "KeyCount" --output text 2>$null
Write-Host ""

Write-Host "=== COMPLETE: Created $totalCreated test objects ==="
