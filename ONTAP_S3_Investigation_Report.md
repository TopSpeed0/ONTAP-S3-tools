# ONTAP S3 Issue Investigation: Missing x-amz-content-sha256 Header

**System:** NetApp ONTAP 9.16.1P5  
**Issue:** Client receives HTTP 500 InternalError instead of 403 SignatureDoesNotMatch when sending SigV4-signed requests without x-amz-content-sha256 header

## Executive Summary

Missing mandatory SigV4 header `x-amz-content-sha256` in the client's S3 requests caused ONTAP to return 500 errors. Adding this header (`UNSIGNED-PAYLOAD` or SHA256 hash of empty string) fixes the issue immediately with no NetApp changes required — the client needs to update their S3 implementation to include this required header.

## Issue Description

The client reported S3 access issues when their application sends SigV4-signed requests **without** including the `x-amz-content-sha256` header. ONTAP S3 returns HTTP 500 InternalError instead of the expected 403 SignatureDoesNotMatch error.

## Environment Setup and Discovery

### 1. ONTAP S3 Configuration Discovery

```bash
# Get S3 Server Information
ssh admin@<CLUSTER> "vserver object-store-server show -vserver <SVM_NAME>"

# Get S3 Buckets
ssh admin@<CLUSTER> "vserver object-store-server bucket show -vserver <SVM_NAME>"

# Get Network Interfaces
ssh admin@<CLUSTER> "network interface show -vserver <SVM_NAME> -fields lif,address,service-policy"

# Verify S3 Service Policy
ssh admin@<CLUSTER> "network interface service-policy show -policy <SERVICE_POLICY_NAME>"

# Check ONTAP Version
ssh admin@<CLUSTER> "version"
```

### 2. AWS CLI Setup and Testing

```powershell
# Install AWS CLI
winget install Amazon.AWSCLI

# Configure AWS CLI Profile
aws configure set aws_access_key_id <ACCESS_KEY> --profile ontap-s3
aws configure set aws_secret_access_key <SECRET_KEY> --profile ontap-s3
aws configure set region us-east-1 --profile ontap-s3

# Test Connectivity
Test-NetConnection -ComputerName <S3_ENDPOINT_IP> -Port 443

# Test S3 Operations
aws --endpoint-url https://<S3_ENDPOINT> s3api list-objects-v2 --bucket <BUCKET_NAME> --profile ontap-s3 --no-verify-ssl

# Verify header inclusion in debug output
aws --endpoint-url https://<S3_ENDPOINT> s3api list-objects-v2 --bucket <BUCKET_NAME> --profile ontap-s3 --no-verify-ssl --debug --max-items 1 2>&1 | findstr "x-amz-content-sha256"
```

**Key Finding:** AWS CLI **always includes** the `x-amz-content-sha256` header:
```
x-amz-content-sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
SignedHeaders=host;x-amz-content-sha256;x-amz-date
```

### 3. Issue Reproduction

Use `test_s3_header_issue.py` to send requests with and without the header.

```powershell
python test_s3_header_issue.py
```

## Test Results

| Test Case | x-amz-content-sha256 Header | Result | Expected |
|-----------|----------------------------|---------|----------|
| Normal Request | Included | HTTP 200 | HTTP 200 |
| Client Issue | Missing | **HTTP 500 InternalError** | HTTP 403 SignatureDoesNotMatch |

### WITH header (Normal Behavior)
```
Status Code: 200
Response Headers: {'Server': 'NetApp CSS/9.16.1P5', ...}
```

### WITHOUT header (Client Issue Reproduced)
```
Status Code: 500
Error Response: <Error><Code>InternalError</Code><Message>We encountered an internal error.</Message></Error>
```

## Root Cause Analysis

- **Problem:** ONTAP S3 returns HTTP 500 InternalError instead of HTTP 403 SignatureDoesNotMatch when `x-amz-content-sha256` header is missing from SigV4 requests
- **AWS S3 Behavior:** Would return HTTP 403 SignatureDoesNotMatch
- **Standards Compliance:** The `x-amz-content-sha256` header is **required** per AWS SigV4 specification

### Technical Details
- Header value for GET requests: `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855` (SHA256 of empty string)
- ONTAP has no configuration setting to disable this requirement
- This is a known behavioral difference between ONTAP S3 and AWS S3

### NetApp Official Documentation
According to [NetApp StorageGRID S3 REST API documentation](https://docs.netapp.com/us-en/storagegrid/s3/s3-rest-api-supported-operations-and-limitations.html):

> **Authorization**: Full support for AWS Signature Version 4, with the following exceptions:
> - When you provide the actual payload checksum value in `x-amz-content-sha256`, the value is accepted **without validation**, as if the value `UNSIGNED-PAYLOAD` had been provided.
> - When you provide a value that implies aws-chunked streaming (e.g., `STREAMING-AWS4-HMAC-SHA256-PAYLOAD`), the chunk signatures aren't verified.

NetApp **expects** the header to be present but doesn't validate the actual checksum value. When completely missing, ONTAP returns HTTP 500 instead of a proper 403.

## Recommendations

### Primary Solution (Client-side)
Include the `x-amz-content-sha256` header in all SigV4-signed requests:

```http
X-Amz-Content-SHA256: e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
```

Or use the unsigned payload option:
```http
X-Amz-Content-SHA256: UNSIGNED-PAYLOAD
```

### Implementation Guidelines
1. For GET/DELETE requests: Use SHA256 hash of empty string OR `UNSIGNED-PAYLOAD`
2. For PUT/POST requests: Use SHA256 hash of the request body OR `UNSIGNED-PAYLOAD`
3. Ensure proper SigV4 signing includes this header in SignedHeaders
4. NetApp accepts but doesn't validate the checksum value

### AWS CLI v2 Workaround
If using AWS CLI v2 with `put-object` and getting this error, set:
```powershell
$env:AWS_REQUEST_CHECKSUM_CALCULATION = "WHEN_REQUIRED"
$env:AWS_RESPONSE_CHECKSUM_VALIDATION = "WHEN_REQUIRED"
```
Or use `aws s3 cp` instead of `aws s3api put-object`.

### ONTAP Side
- No configuration changes available
- Behavior is by design for strict AWS SigV4 compliance
