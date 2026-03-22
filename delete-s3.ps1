<#
.SYNOPSIS
    Delete all objects, versions, and delete markers from an S3 bucket.

.DESCRIPTION
    Iterates through all object versions in a bucket and batch-deletes them.
    Handles versioned and non-versioned buckets on NetApp ONTAP S3.

.NOTES
    Requires: AWS CLI v2 installed and accessible in PATH.
    WARNING: This script permanently deletes data. Use with caution.

.EXAMPLE
    .\delete-s3.ps1
    # Edit the CONFIGURATION section below before running.
#>

# ============================================
# CONFIGURATION - Edit these values
# ============================================
$endpoint = "https://your-s3-endpoint.example.com"
$bucket   = "your-bucket-name"
$profile  = "your-aws-profile"
# ============================================
# END CONFIGURATION
# ============================================

$env:PYTHONWARNINGS = "ignore"  # suppress SSL warnings

$totalDeleted = 0
$round = 0

do {
    $round++
    Write-Host "`n=== Round $round - Listing object versions... ==="

    # Get one page of versions (up to 1000)
    $raw = aws s3api --endpoint-url $endpoint --profile $profile list-object-versions --bucket $bucket --no-verify-ssl --max-items 1000 --output json 2>$null
    $data = $raw | ConvertFrom-Json

    $objects = @()

    # Collect versions
    if ($data.Versions) {
        foreach ($v in $data.Versions) {
            $objects += @{ Key = $v.Key; VersionId = $v.VersionId }
        }
    }

    # Collect delete markers
    if ($data.DeleteMarkers) {
        foreach ($m in $data.DeleteMarkers) {
            $objects += @{ Key = $m.Key; VersionId = $m.VersionId }
        }
    }

    if ($objects.Count -eq 0) {
        Write-Host "No more objects found. Bucket is clean!"
        break
    }

    Write-Host "Found $($objects.Count) objects/markers to delete..."

    # Batch delete (up to 1000 per call)
    for ($i = 0; $i -lt $objects.Count; $i += 1000) {
        $batch = $objects[$i..([Math]::Min($i + 999, $objects.Count - 1))]
        $deleteSpec = @{
            Objects = @($batch | ForEach-Object { @{ Key = $_.Key; VersionId = $_.VersionId } })
            Quiet   = $true
        }
        $json = $deleteSpec | ConvertTo-Json -Depth 5 -Compress
        $tempFile = [System.IO.Path]::GetTempFileName()
        $json | Out-File -FilePath $tempFile -Encoding utf8

        aws s3api --endpoint-url $endpoint --profile $profile delete-objects --bucket $bucket --delete "file://$tempFile" --no-verify-ssl 2>$null | Out-Null
        Remove-Item $tempFile -Force

        $totalDeleted += $batch.Count
        Write-Host "  Deleted batch: $($batch.Count) | Total so far: $totalDeleted"
    }

} while ($true)

Write-Host "`n=== COMPLETE: Deleted $totalDeleted total objects/versions/markers ==="
