#!/bin/bash

set -e

source dev-container-features-test-lib

installer="${TERRAFORM_TEST_INSTALLER:-/usr/local/share/terraform/install.sh}"

check "HashiCorp fingerprint is pinned" grep -q \
    'TERRAFORM_GPG_FINGERPRINT="C874011F0AB405110D02105534365D9472D7468F"' "${installer}"
check "unsigned checksum fallback is absent" \
    bash -c "! grep -q 'Downloading checksums for basic integrity check' '${installer}'"

source <(sed -n '/^verify_gpg_key_fingerprint() {/,/^receive_gpg_keys() {/p' "${installer}" | sed '$d')

gpg() {
    printf 'fpr:::::::::%s:\n' "${GPG_FINGERPRINT}"
}

check_expected_fingerprint() {
    GPG_FINGERPRINT=C874011F0AB405110D02105534365D9472D7468F \
        verify_gpg_key_fingerprint hashicorp C874011F0AB405110D02105534365D9472D7468F
}

check_unexpected_fingerprint() {
    GPG_FINGERPRINT=invalid
    if verify_gpg_key_fingerprint hashicorp C874011F0AB405110D02105534365D9472D7468F; then
        return 1
    fi
}

check "expected fingerprint is accepted" \
    check_expected_fingerprint
check "unexpected fingerprint is rejected" \
    check_unexpected_fingerprint

reportResults
