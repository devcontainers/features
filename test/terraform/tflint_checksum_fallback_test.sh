#!/bin/bash

set -e

source dev-container-features-test-lib

source "$(dirname "${BASH_SOURCE[0]}")/tflint_checksum_fallback_helper.sh"

installer="${TFLINT_TEST_INSTALLER:-/usr/local/share/terraform/install.sh}"
test_root=$(mktemp -d)
trap 'rm -rf "${test_root}"' EXIT
prepare_tflint_fixtures
prepare_hashicorp_signature_functions "${installer}" "${test_root}/hashicorp-signature-functions.sh"

check "available checksums install the requested release" check_tflint_installation success 0.60.0
check "missing checksums install the previous release" check_tflint_installation missing 0.59.1
check "empty checksums trigger fallback" check_tflint_installation empty 0.59.1
check "checksums without the archive entry trigger fallback" check_tflint_installation absent-entry 0.59.1
check "empty archive triggers fallback" check_tflint_installation empty-archive 0.59.1
check "Not Found archive triggers fallback" check_tflint_installation missing-archive 0.59.1
check "multiple unavailable releases install matching archive and checksums" check_tflint_installation multiple 0.58.1
check "each fallback downloads the replacement archive before its checksums" \
    diff -u <(printf '%s\n' \
        "0.60.0/${TFLINT_FILENAME}" 0.60.0/checksums.txt \
        "0.59.1/${TFLINT_FILENAME}" 0.59.1/checksums.txt \
        "0.58.1/${TFLINT_FILENAME}" 0.58.1/checksums.txt) "${test_root}/multiple/requests"
check "checksum mismatch prevents installation" check_tflint_rejected corrupt
check "checksum mismatch is reported" grep -F 'FAILED' "${test_root}/corrupt.log"
check "unchanged previous version fails without installing" check_tflint_rejected stalled
check "unchanged previous version stops after one attempt" \
    test "$(wc -l < "${test_root}/stalled/fallbacks")" -eq 1
check "exhausted fallback reports a useful error" \
    grep -F 'Unable to find a tflint release with downloadable checksums.' "${test_root}/stalled.log"

check "matching HashiCorp fingerprint is accepted" \
    run_hashicorp_signature_case "${test_root}/hashicorp-signature-functions.sh" "${installer}" matching fingerprint ""
check "mismatched HashiCorp fingerprint is rejected" \
    check_hashicorp_signature_rejected fingerprint-mismatch fingerprint
check "missing HashiCorp fingerprint is rejected" \
    check_hashicorp_signature_rejected fingerprint-missing fingerprint
check "Keybase key import and matching fingerprint succeed" \
    run_hashicorp_signature_case "${test_root}/hashicorp-signature-functions.sh" "${installer}" keybase-success receive ""
check "keyserver key import and matching fingerprint succeed" \
    run_hashicorp_signature_case "${test_root}/hashicorp-signature-functions.sh" "${installer}" keyserver-success receive ""
check "Keybase import failure is rejected" \
    check_hashicorp_signature_rejected keybase-import-failure receive
check "keyserver import failure is rejected" \
    check_hashicorp_signature_rejected keyserver-import-failure receive
check "Terraform signature failure prevents installation via Keybase" \
    check_hashicorp_signature_rejected keybase-signature-failure terraform
check "Terraform signature failure prevents installation via keyserver" \
    check_hashicorp_signature_rejected keyserver-signature-failure terraform
check "Sentinel signature failure prevents installation via Keybase" \
    check_hashicorp_signature_rejected keybase-signature-failure sentinel
check "Sentinel signature failure prevents installation via keyserver" \
    check_hashicorp_signature_rejected keyserver-signature-failure sentinel

reportResults
