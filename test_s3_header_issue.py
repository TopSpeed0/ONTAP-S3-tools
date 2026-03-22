#!/usr/bin/env python3
"""
Script to test ONTAP S3 behavior with and without x-amz-content-sha256 header.
Reproduces the known issue where missing header causes HTTP 500 instead of 403.
"""

import requests
import hashlib
import hmac
import datetime
import urllib.parse
from urllib3.exceptions import InsecureRequestWarning

# Disable SSL warnings for self-signed certificates
requests.packages.urllib3.disable_warnings(InsecureRequestWarning)

# Configuration - will prompt for values
ENDPOINT = input("Enter the S3 endpoint URL: ")
BUCKET = input("Enter the bucket name: ")
ACCESS_KEY = input("Enter the S3 access key: ")
SECRET_KEY = input("Enter the S3 secret key: ")
REGION = "us-east-1"

def aws_signature_v4(method, url, headers, payload=""):
    """Generate AWS Signature Version 4"""

    parsed_url = urllib.parse.urlparse(url)
    host = parsed_url.netloc
    path = parsed_url.path or "/"
    query = parsed_url.query

    t = datetime.datetime.utcnow()
    amz_date = t.strftime('%Y%m%dT%H%M%SZ')
    date_stamp = t.strftime('%Y%m%d')

    headers['Host'] = host
    headers['X-Amz-Date'] = amz_date

    canonical_headers = ""
    signed_headers = ""

    sorted_headers = sorted(headers.items(), key=lambda x: x[0].lower())
    for header_name, header_value in sorted_headers:
        canonical_headers += f"{header_name.lower()}:{header_value}\n"
        if signed_headers:
            signed_headers += ";"
        signed_headers += header_name.lower()

    if 'X-Amz-Content-SHA256' in headers:
        payload_hash = headers['X-Amz-Content-SHA256']
    else:
        payload_hash = hashlib.sha256(payload.encode('utf-8')).hexdigest()

    canonical_request = f"{method}\n{path}\n{query}\n{canonical_headers}\n{signed_headers}\n{payload_hash}"

    credential_scope = f"{date_stamp}/{REGION}/s3/aws4_request"
    string_to_sign = f"AWS4-HMAC-SHA256\n{amz_date}\n{credential_scope}\n{hashlib.sha256(canonical_request.encode('utf-8')).hexdigest()}"

    def sign(key, msg):
        return hmac.new(key, msg.encode('utf-8'), hashlib.sha256).digest()

    k_date = sign(f"AWS4{SECRET_KEY}".encode('utf-8'), date_stamp)
    k_region = sign(k_date, REGION)
    k_service = sign(k_region, "s3")
    k_signing = sign(k_service, "aws4_request")

    signature = hmac.new(k_signing, string_to_sign.encode('utf-8'), hashlib.sha256).hexdigest()

    authorization = f"AWS4-HMAC-SHA256 Credential={ACCESS_KEY}/{credential_scope}, SignedHeaders={signed_headers}, Signature={signature}"

    return authorization

def test_s3_request(include_content_sha256=True, test_name=""):
    """Test S3 request with or without x-amz-content-sha256 header"""

    url = f"{ENDPOINT}/{BUCKET}?list-type=2&max-keys=1"

    headers = {
        'User-Agent': 'test-client/1.0'
    }

    if include_content_sha256:
        headers['X-Amz-Content-SHA256'] = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'

    auth_header = aws_signature_v4("GET", url, headers)
    headers['Authorization'] = auth_header

    print(f"\n=== {test_name} ===")
    print(f"URL: {url}")
    print(f"Headers sent:")
    for header, value in headers.items():
        if 'Authorization' in header:
            print(f"  {header}: {value[:50]}...")
        else:
            print(f"  {header}: {value}")

    try:
        response = requests.get(url, headers=headers, verify=False, timeout=10)
        print(f"Status Code: {response.status_code}")
        print(f"Response Headers: {dict(response.headers)}")

        if response.status_code != 200:
            print(f"Error Response: {response.text}")
        else:
            print("Request successful!")

        return response.status_code

    except Exception as e:
        print(f"Request failed: {e}")
        return None

def main():
    print("Testing ONTAP S3 behavior with x-amz-content-sha256 header")
    print("=" * 60)

    status1 = test_s3_request(
        include_content_sha256=True,
        test_name="Test 1: WITH x-amz-content-sha256 header (normal)"
    )

    status2 = test_s3_request(
        include_content_sha256=False,
        test_name="Test 2: WITHOUT x-amz-content-sha256 header (reproduces issue)"
    )

    print(f"\n{'='*60}")
    print("SUMMARY:")
    print(f"Normal request (with header):    {status1}")
    print(f"Missing header request:          {status2}")

    if status2 and status2 == 500:
        print("\nANALYSIS:")
        print("- ONTAP returns HTTP 500 InternalError instead of 403 SignatureDoesNotMatch")
        print("- This is a known NetApp ONTAP S3 behavior")
        print("- Fix: Client must include x-amz-content-sha256 header in SigV4 requests")
        print("- Use UNSIGNED-PAYLOAD or SHA256 hash of empty string for GET requests")
    elif status2 and status2 == 403:
        print("\nEXPECTED BEHAVIOR:")
        print("- ONTAP correctly returns 403 SignatureDoesNotMatch")
    else:
        print(f"\nUNEXPECTED RESPONSE: {status2}")

if __name__ == "__main__":
    main()
