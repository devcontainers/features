#!/bin/bash

prepare_tflint_fixtures() {
    local version
    case "$(uname -m)" in
        x86_64) architecture=amd64 ;;
        aarch64) architecture=arm64 ;;
        *) return 1 ;;
    esac
    TFLINT_FILENAME="tflint_linux_${architecture}.zip"
    mkdir -p "${test_root}/fixtures"
    for version in 0.60.0 0.59.1 0.58.1; do
        mkdir -p "${test_root}/fixtures/${version}"
        command curl -fsSL --retry 3 -o "${test_root}/fixtures/${version}/${TFLINT_FILENAME}" \
            "https://github.com/terraform-linters/tflint/releases/download/v${version}/${TFLINT_FILENAME}" || return 1
        command curl -fsSL --retry 3 -o "${test_root}/fixtures/${version}/checksums.txt" \
            "https://github.com/terraform-linters/tflint/releases/download/v${version}/checksums.txt" || return 1
        (cd "${test_root}/fixtures/${version}" && sha256sum --ignore-missing -c checksums.txt) || return 1
    done
}

prepare_hashicorp_signature_functions() {
    local installer=$1
    local functions_file=$2
    sed -n '/^get_gpg_key_servers() {/,/^# Figure out correct version/p' "${installer}" | sed '$d' > "${functions_file}"
    sed -n '/^verify_signature() {/,/^mkdir -p \/tmp\/tf-downloads/p' "${installer}" | sed '$d' >> "${functions_file}"
}

run_hashicorp_signature_case() {
    local functions_file=$1
    local installer=$2
    local mode=$3
    local operation=$4
    local marker=$5
    local gpg_home
    local result
    gpg_home=$(mktemp -d "${test_root}/gnupg.XXXXXX")
    if HASHICORP_TEST_GNUPGHOME="${gpg_home}" bash -e -c '
        source "$1"
        HASHICORP_TEST_MODE=$3
        HASHICORP_TEST_MARKER=$5
        TERRAFORM_GPG_KEY="34365D9472D7468F"
        TERRAFORM_GPG_KEY_ID="72D7468F"
        TERRAFORM_GPG_FINGERPRINT="C874011F0AB405110D02105534365D9472D7468F"
        HASHICORP_RELEASES_URL="https://releases.example.invalid"
        IS_GPG_NEW=0
        case "$3" in
            keybase-*) IS_GPG_NEW=1 ;;
        esac

        get_gpg_key_servers() {
            printf "%s\n" "keyserver hkps://keys.example.invalid"
        }

        curl() {
            local url
            while [ "$#" -gt 0 ]; do
                case "$1" in
                    https://*) url=$1 ;;
                esac
                shift
            done
            if [ "${HASHICORP_TEST_MODE}" = keybase-curl-failure ] && [[ "${url}" = *keybase* ]]; then
                return 22
            fi
            return 0
        }

        gpg() {
            case "$1" in
                --with-colons)
                    case "${HASHICORP_TEST_MODE}" in
                        fingerprint-missing) return 0 ;;
                        fingerprint-mismatch) printf "%s\n" "fpr:::::::::0000000000000000000000000000000000000000" ;;
                        *) printf "%s\n" "fpr:::::::::C874011F0AB405110D02105534365D9472D7468F" ;;
                    esac
                    ;;
                --import)
                    [ "${HASHICORP_TEST_MODE}" != keybase-import-failure ]
                    ;;
                -q)
                    case "${HASHICORP_TEST_MODE}" in
                        keyserver-import-failure) return 1 ;;
                    esac
                    return 0
                    ;;
                --verify)
                    case "${HASHICORP_TEST_MODE}" in
                        *signature-failure) return 1 ;;
                    esac
                    return 0
                    ;;
            esac
        }

        xargs() {
            while [ "$#" -gt 0 ] && [ "$1" != gpg ]; do shift; done
            [ "$#" -gt 0 ] || return 1
            shift
            gpg "$@"
        }

        sleep() { :; }
        dig() { printf "%s\n" "192.0.2.1"; }
        mkdir() {
            GNUPGHOME="${HASHICORP_TEST_GNUPGHOME}"
            command mkdir -p "${GNUPGHOME}"
        }
        chmod() { :; }
        sha256sum() { :; }
        shasum() { :; }
        unzip() { touch "${HASHICORP_TEST_MARKER}"; }
        mv() { touch "${HASHICORP_TEST_MARKER}"; }

        case "$4" in
            fingerprint)
                verify_gpg_key_fingerprint "${TERRAFORM_GPG_KEY}" "${TERRAFORM_GPG_FINGERPRINT}"
                ;;
            receive)
                receive_gpg_keys TERRAFORM_GPG_KEY
                ;;
            terraform)
                TERRAFORM_SHA256=automatic
                TERRAFORM_VERSION=1.2.3
                architecture=amd64
                terraform_filename="terraform_${TERRAFORM_VERSION}_linux_${architecture}.zip"
                source <(sed -n '\''/^if \[ "${TERRAFORM_SHA256}" != "dev-mode" \]; then/,/^install_tflint() {/p'\'' "$2" | sed '\''$d'\'')
                ;;
            sentinel)
                INSTALL_SENTINEL=true
                SENTINEL_SHA256=automatic
                SENTINEL_VERSION=1.2.3
                architecture=amd64
                find_sentinel_version_from_url() { SENTINEL_VERSION=1.2.3; }
                source <(sed -n '\''/^if \[ "${INSTALL_SENTINEL}" = "true" \]; then/,/^install_tfsec() {/p'\'' "$2" | sed '\''$d'\'')
                ;;
            *) return 1 ;;
        esac
    ' bash "${functions_file}" "${installer}" "${mode}" "${operation}" "${marker}"; then
        result=0
    else
        result=$?
    fi
    rm -rf "${gpg_home}"
    return "${result}"
}

check_hashicorp_signature_rejected() {
    local mode=$1
    local operation=$2
    local marker="${test_root}/${mode}-${operation}.installed"
    rm -f "${marker}"
    if run_hashicorp_signature_case "${test_root}/hashicorp-signature-functions.sh" "${installer}" \
        "${mode}" "${operation}" "${marker}" > /dev/null 2>&1; then
        return 1
    fi
    [ ! -e "${marker}" ]
}

run_tflint_case() {
    bash -e -c 'source "$1"; installer=$2; test_root=$3; architecture=$4; TFLINT_FILENAME=$5; execute_tflint_case "$6"' \
        bash "$(realpath "${BASH_SOURCE[0]}")" "${installer}" "${test_root}" "${architecture}" "${TFLINT_FILENAME}" "$1"
}

execute_tflint_case() (
    set -e
    local mode=$1
    local case_dir="${test_root}/${mode}"
    mkdir -p "${case_dir}/downloads" "${case_dir}/bin"
    cd "${case_dir}/downloads"
    TFLINT_VERSION=0.60.0
    TFLINT_SHA256=automatic
    tflint_url=https://github.com/terraform-linters/tflint

    curl() {
        local destination url version asset
        while [ "$#" -gt 0 ]; do
            case "$1" in
                -o) destination=$2; shift 2 ;;
                https://*) url=$1; shift ;;
                *) shift ;;
            esac
        done
        version=${url%/*}
        version=${version##*/v}
        asset=${url##*/}
        destination=${destination/\/tmp\/tf-downloads/${case_dir}/downloads}
        printf '%s/%s\n' "${version}" "${asset}" >> "${case_dir}/requests"
        if [ "${asset}" = checksums.txt ]; then
            case "${mode}:${version}" in
                missing:0.60.0|multiple:0.60.0|multiple:0.59.1|stalled:*) return 22 ;;
                empty:0.60.0) : > "${destination}"; return 0 ;;
                absent-entry:0.60.0) printf '%064d  other.zip\n' 0 > "${destination}"; return 0 ;;
            esac
        else
            case "${mode}:${version}" in
                empty-archive:0.60.0) : > "${destination}"; return 0 ;;
                missing-archive:0.60.0) printf 'Not Found' > "${destination}"; return 0 ;;
            esac
        fi
        cp "${test_root}/fixtures/${version}/${asset}" "${destination}"
        if [ "${mode}" = corrupt ] && [ "${asset}" = "${TFLINT_FILENAME}" ]; then
            printf 'corrupted' >> "${destination}"
        fi
    }

    find_prev_version_from_git_tags() {
        printf '%s\n' "${TFLINT_VERSION}" >> "${case_dir}/fallbacks"
        [ "${mode}" != stalled ] || return 0
        case "${TFLINT_VERSION}" in
            0.60.0) TFLINT_VERSION=0.59.1 ;;
            0.59.1) TFLINT_VERSION=0.58.1 ;;
        esac
    }

    install_previous_version() {
        find_prev_version_from_git_tags "$1" "$2"
        "$3" "${TFLINT_VERSION}"
    }

    verify_tflint_attestations() {
        [ -s "$1" ]
    }

    unzip() {
        command unzip "${1/\/tmp\/tf-downloads/${case_dir}/downloads}"
    }

    mv() {
        [ "$1" = -f ] && [ "$2" = tflint ] && [ "$3" = /usr/local/bin/ ]
        command mv -f "$2" "${case_dir}/bin/"
    }

    source <(sed -n '/^install_tflint() {/,/^verify_tflint_attestations() {/p' "${installer}" | \
        sed '$d;s|/tmp/tf-downloads|'"${case_dir}"'/downloads|g')
    source <(sed -n '/^if \[ "${TFLINT_VERSION}" != "none" \]; then/,/^install_terragrunt() {/p' "${installer}" | \
        sed '$d;s|/tmp/tf-downloads|'"${case_dir}"'/downloads|g')
    printf '%s\n' "${TFLINT_VERSION}" > "${case_dir}/selected-version"
)

check_tflint_installation() {
    local mode=$1 version=$2
    run_tflint_case "${mode}" || return 1
    [ "$(cat "${test_root}/${mode}/selected-version")" = "${version}" ] || return 1
    "${test_root}/${mode}/bin/tflint" --version | grep -F "TFLint version ${version}" || return 1
    cmp "${test_root}/fixtures/${version}/${TFLINT_FILENAME}" "${test_root}/${mode}/downloads/${TFLINT_FILENAME}" || return 1
    cmp "${test_root}/fixtures/${version}/checksums.txt" "${test_root}/${mode}/downloads/tflint_checksums.txt"
}

check_tflint_rejected() {
    local mode=$1
    if run_tflint_case "${mode}" > "${test_root}/${mode}.log" 2>&1; then
        return 1
    fi
    [ ! -e "${test_root}/${mode}/bin/tflint" ]
}