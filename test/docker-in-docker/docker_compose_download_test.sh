#!/bin/bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FEATURE_ID="$(basename "$(dirname "${BASH_SOURCE[0]}")")"
TEST_ROOT="$(mktemp -d)"
trap 'rm -rf "${TEST_ROOT}"' EXIT

pass() {
    echo "PASS: $1"
}

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

run_case() {
    local installer=$1
    local mode=$2
    local expected_status=$3
    local expected_binary_requests=$4
    local expected_checksum_requests=$5
    local expected_retry_message=${6:-}
    local unexpected_retry_message=${7:-}

    (
        set -u
        cd "$(mktemp -d "${TEST_ROOT}/${mode}.XXXXXX")"

        DOCKER_COMPOSE_DOWNLOAD_RETRY_COUNT=3
        DOCKER_COMPOSE_DOWNLOAD_RETRY_DELAY_SECONDS=2
        DOCKER_COMPOSE_DOWNLOAD_CONNECT_TIMEOUT_SECONDS=10
        DOCKER_COMPOSE_BINARY_DOWNLOAD_MAX_TIME_SECONDS=300
        DOCKER_COMPOSE_CHECKSUM_DOWNLOAD_MAX_TIME_SECONDS=30
        curl_calls_without_timeouts=0
        binary_requests=0
        checksum_requests=0
        checksum_temp_file_was_reserved=true
        expected_checksum="$(printf 'good binary' | sha256sum | awk '{print $1}')"

        err() {
            echo "(!) $*" >&2
        }

        sleep() {
            :
        }

        chmod() {
            [ "${mode}" != "chmod-failure" ]
        }

        curl() {
            local destination=""
            local url=""
            local has_connect_timeout=false
            local has_max_time=false

            while [ "$#" -gt 0 ]; do
                case "$1" in
                    -o)
                        destination=$2
                        shift 2
                        ;;
                    --connect-timeout)
                        has_connect_timeout=true
                        shift 2
                        ;;
                    --max-time)
                        has_max_time=true
                        shift 2
                        ;;
                    https://*)
                        url=$1
                        shift
                        ;;
                    *)
                        shift
                        ;;
                esac
            done

            if [ "${has_connect_timeout}" != "true" ] || [ "${has_max_time}" != "true" ]; then
                curl_calls_without_timeouts=$((curl_calls_without_timeouts + 1))
            fi

            case "${url}" in
                *.sha256)
                    checksum_requests=$((checksum_requests + 1))
                    if [ ! -e "${destination}" ]; then
                        checksum_temp_file_was_reserved=false
                        return 22
                    fi
                    case "${mode}" in
                        checksum-http-recovery)
                            if [ "${checksum_requests}" -eq 1 ]; then
                                return 22
                            fi
                            ;;
                        malformed-checksum-exhaustion)
                            printf 'Not Found\n' > "${destination}"
                            return 0
                            ;;
                        late-binary-checksum-recovery)
                            # Binary only succeeded on its last attempt; checksum still gets its own retries.
                            if [ "${checksum_requests}" -eq 1 ]; then
                                return 22
                            fi
                            ;;
                        checksum-http-exhaustion)
                            return 22
                            ;;
                    esac
                    printf '%s  docker-compose\n' "${expected_checksum}" > "${destination}"
                    ;;
                *)
                    binary_requests=$((binary_requests + 1))
                    case "${mode}" in
                        mismatch-recovery)
                            if [ "${binary_requests}" -eq 1 ]; then
                                printf 'bad binary' > "${destination}"
                            else
                                printf 'good binary' > "${destination}"
                            fi
                            ;;
                        late-binary-checksum-recovery)
                            if [ "${binary_requests}" -lt 4 ]; then
                                return 22
                            fi
                            printf 'good binary' > "${destination}"
                            ;;
                        mismatch-exhaustion)
                            printf 'bad binary' > "${destination}"
                            ;;
                        binary-exhaustion)
                            if [ "${binary_requests}" -eq 1 ]; then
                                printf 'bad binary' > "${destination}"
                            else
                                return 22
                            fi
                            ;;
                        *)
                            printf 'good binary' > "${destination}"
                            ;;
                    esac
                    ;;
            esac
        }

        # Load the production helpers without running package installation or downloads.
        # shellcheck disable=SC1090
        source <(sed -n \
            -e '/^download_with_retry() {/,/^}/p' \
            -e '/^is_sha256_checksum_file() {/,/^}/p' \
            -e '/^download_and_verify_docker_compose() {/,/^}/p' \
            "${installer}")
        for helper in download_with_retry is_sha256_checksum_file download_and_verify_docker_compose; do
            type "${helper}" > /dev/null 2>&1 || fail "${installer}: helper ${helper} not found"
        done

        status=0
        download_and_verify_docker_compose \
            "https://example.invalid/docker-compose" \
            "https://example.invalid/docker-compose.sha256" \
            "${PWD}/docker-compose" 2>helper.log || status=$?

        [ "${status}" -eq "${expected_status}" ] || \
            fail "${installer} ${mode}: expected status ${expected_status}, got ${status}"
        [ "${binary_requests}" -eq "${expected_binary_requests}" ] || \
            fail "${installer} ${mode}: expected ${expected_binary_requests} binary requests, got ${binary_requests}"
        [ "${checksum_requests}" -eq "${expected_checksum_requests}" ] || \
            fail "${installer} ${mode}: expected ${expected_checksum_requests} checksum requests, got ${checksum_requests}"
        if [ -n "${expected_retry_message}" ] && ! grep -Fq "${expected_retry_message}" helper.log; then
            fail "${installer} ${mode}: missing retry diagnostic '${expected_retry_message}'"
        fi
        if [ -n "${unexpected_retry_message}" ] && grep -Fq "${unexpected_retry_message}" helper.log; then
            fail "${installer} ${mode}: unexpected retry diagnostic '${unexpected_retry_message}'"
        fi
        [ "${curl_calls_without_timeouts}" -eq 0 ] || \
            fail "${installer} ${mode}: ${curl_calls_without_timeouts} curl call(s) without --connect-timeout/--max-time"
        [ "${checksum_temp_file_was_reserved}" = "true" ] || \
            fail "${installer} ${mode}: checksum temporary file was unlinked before curl"
    ) || fail "${installer} ${mode}"

    pass "${installer##*/}: ${mode}"
}

installers=("$@")
if [ "${#installers[@]}" -eq 0 ]; then
    if [ -d "${ROOT_DIR}/src" ]; then
        installers=(
            "${ROOT_DIR}/src/docker-in-docker/install.sh"
            "${ROOT_DIR}/src/docker-outside-of-docker/install.sh"
        )
    else
        installer="$(find "${PWD}/.devcontainer" -type f -name install.sh -path "*/${FEATURE_ID}*/install.sh" -print -quit)"
        [ -n "${installer}" ] || fail "Unable to locate ${FEATURE_ID} installer in the scenario workspace"
        installers=("${installer}")
    fi
fi

for installer in "${installers[@]}"; do
    run_case "${installer}" checksum-http-recovery 0 1 2 "Docker Compose checksum download attempt 1/4 failed"
    run_case "${installer}" malformed-checksum-exhaustion 3 1 4 "Docker Compose checksum download attempt 4/4 returned invalid content"
    run_case "${installer}" mismatch-recovery 0 2 1 "Docker Compose checksum mismatch;" "Docker Compose binary download attempt"
    run_case "${installer}" binary-exhaustion 2 4 1 "Docker Compose binary download attempt 3/3 failed"
    run_case "${installer}" chmod-failure 1 1 1
    run_case "${installer}" late-binary-checksum-recovery 0 4 2 "Docker Compose checksum download attempt 1/4 failed"
    run_case "${installer}" checksum-http-exhaustion 3 1 4 "Docker Compose checksum download attempt 4/4 failed"
    run_case "${installer}" mismatch-exhaustion 3 4 1 "Docker Compose checksum mismatch;"
done
