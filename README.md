# S3 Bucket Management Toolkit (NetApp ONTAP)

A collection of PowerShell scripts for managing S3 buckets on NetApp ONTAP storage systems.
Useful for S3 replication validation, bucket comparison, cleanup, and isolation testing.

## Prerequisites

- **AWS CLI v2** installed and in PATH
- **PowerShell 5.1+** (or PowerShell 7+)
- S3 access credentials (Access Key ID + Secret Access Key)
- Network access to the S3 endpoint

### Install AWS CLI
```powershell
winget install Amazon.AWSCLI
```

## Quick Start

### 1. Configure credentials
Edit `Ps.cred.template` with your actual credentials, then run:
```powershell
$profileSrc = "src"
$profileDst = "dst"
. .\Ps.cred.template
```

### 2. Choose your script

| Script | Purpose |
|--------|---------|
| `compare-s3-buckets.ps1` | Full comparison of two S3 buckets (ETag + Size) |
| `delete-s3.ps1` | Batch delete all objects from a bucket via S3 API |
| `verify-bucket-isolation.ps1` | Prove two buckets on the same volume are independent |
| `create-s3-test-objects.ps1` | Create test objects in a bucket |
| `test-s3-replication.ps1` | Test S3 replication between two endpoints |
| `remove-s3-via-netapp.sh` | ONTAP CLI lifecycle rules for bucket cleanup |
| `test_s3_header_issue.py` | Test/reproduce ONTAP x-amz-content-sha256 header issue |
| `ONTAP_S3_Investigation_Report.md` | Investigation report: missing header causes HTTP 500 |

## Configuration

Each script has a **CONFIGURATION** section at the top. Edit these values before running:

```powershell
$endpoint    = "https://your-s3-endpoint.example.com"
$bucketSrc   = "your-source-bucket"
$bucketDst   = "your-destination-bucket"
$profileSrc  = "src"
$profileDst  = "dst"
```

## NetApp ONTAP Notes

### SSL Warnings
All scripts use `--no-verify-ssl` for self-signed certificates. To suppress Python SSL warnings:
```powershell
$env:PYTHONWARNINGS = "ignore"
```

### x-amz-content-sha256 Header
NetApp ONTAP S3 requires `x-amz-content-sha256` to be `UNSIGNED-PAYLOAD`. If you get errors with `put-object`, use `aws s3 cp` instead of `aws s3api put-object`, or set:
```powershell
$env:AWS_REQUEST_CHECKSUM_CALCULATION = "WHEN_REQUIRED"
$env:AWS_RESPONSE_CHECKSUM_VALIDATION = "WHEN_REQUIRED"
```

### Lifecycle Rules
For large bucket cleanups, ONTAP lifecycle rules are faster than S3 API batch deletes.
See `remove-s3-via-netapp.sh` for the ONTAP CLI commands.
**Remember to remove lifecycle rules after cleanup is complete.**
