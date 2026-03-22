# NetApp ONTAP S3 Lifecycle Rules for Bucket Cleanup
# Run these commands on the ONTAP CLI (SSH to cluster management)
# Edit <SVM_NAME> and <BUCKET_NAME> before running.
# REMEMBER: Remove these rules after cleanup is complete!

# Rule 1: Expire all current objects after 1 day
vserver object-store-server bucket lifecycle-management-rule create -vserver <SVM_NAME> -bucket <BUCKET_NAME> -action Expiration -index 1 -is-enabled true -obj-age-days 1 -rule-id 1

# Rule 2: Expire noncurrent versions after 1 day (only applies if versioning is enabled)
vserver object-store-server bucket lifecycle-management-rule create -vserver <SVM_NAME> -bucket <BUCKET_NAME> -action NoncurrentVersionExpiration -index 2 -is-enabled true -non-curr-days 1 -rule-id 1

# Rule 3: Abort incomplete multipart uploads after 1 day
vserver object-store-server bucket lifecycle-management-rule create -vserver <SVM_NAME> -bucket <BUCKET_NAME> -action AbortIncompleteMultipartUpload -index 3 -is-enabled true -after-initiation-days 1 -rule-id 1

# --- Check progress ---
# vserver object-store-server bucket show -vserver <SVM_NAME> -bucket <BUCKET_NAME> -fields object-count

# --- Remove lifecycle rules after cleanup ---
# vserver object-store-server bucket lifecycle-management-rule delete -vserver <SVM_NAME> -bucket <BUCKET_NAME> -index 1
# vserver object-store-server bucket lifecycle-management-rule delete -vserver <SVM_NAME> -bucket <BUCKET_NAME> -index 2
# vserver object-store-server bucket lifecycle-management-rule delete -vserver <SVM_NAME> -bucket <BUCKET_NAME> -index 3

# --- Delete the bucket (after it's empty) ---
# vserver object-store-server bucket delete -vserver <SVM_NAME> -bucket <BUCKET_NAME>
