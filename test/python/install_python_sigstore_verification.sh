#!/usr/bin/env bash
set -euo pipefail

# Scenario test for 'install_python_sigstore_verification' (test/python/scenarios.json).
# Also runs directly from the repository: bash test/python/install_python_sigstore_verification.sh
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -n "${INSTALL_SH:-}" ]]; then
    install_script="${INSTALL_SH}"
elif [[ -f "${script_dir}/.devcontainer/python/install.sh" ]]; then
    # Inside a 'devcontainer features test' scenario workspace.
    install_script="${script_dir}/.devcontainer/python/install.sh"
else
    install_script="${script_dir}/../../src/python/install.sh"
fi
[[ -f "${install_script}" ]] || { echo "Python feature install.sh not found at ${install_script}" >&2; exit 1; }
work_dir="$(mktemp -d)"
trap 'rm -rf "${work_dir}"' EXIT
mkdir -p "${work_dir}/tmp"
export TMPDIR="${work_dir}/tmp"
export MOCK_LOG="${work_dir}/cosign-args"
export MOCK_CALLS="${work_dir}/cosign-calls"
export MOCK_REJECT="false"
export MOCK_REJECT_LATEST="false"
export MOCK_REJECT_RELEASE="false"
mock_architecture="x86_64"
mock_download_failure=""
mock_checksum_failure="false"
# The Cosign tag lookup runs in a bounded subprocess, so its mock inputs are exported.
export mock_resolved_version="3.1.4"
export mock_resolver_failure="false"
export mock_lookup_hang="false"
download_log="${work_dir}/downloads"
checksum_log="${work_dir}/checksum"
export COSIGN_LAST_KNOWN_VERSION="3.1.4"
COSIGN_CACHE_DIR=""
COSIGN_PINNED_BINARY=""
COSIGN_ACTIVE_BINARY=""
SIGSTORE_DOWNLOAD_MAX_ATTEMPTS=3
SIGSTORE_DOWNLOAD_RETRY_INITIAL_DELAY=2
SIGSTORE_DOWNLOAD_CONNECT_TIMEOUT=20
SIGSTORE_DOWNLOAD_MAX_TIME=60
COSIGN_DOWNLOAD_MAX_TIME=300
COSIGN_VERSION_LOOKUP_TIMEOUT=60

cat > "${work_dir}/cosign" <<'COSIGN'
#!/usr/bin/env bash
printf '%s\n' "$@" > "${MOCK_LOG}"
printf '%s|%s\n' "$(basename "$0")" "$*" >> "${MOCK_CALLS}"
if [[ "$*" == *'keyless@projectsigstore.iam.gserviceaccount.com'* ]]; then
    [[ "${MOCK_REJECT_RELEASE}" != "true" ]]
elif [[ "$(basename "$0")" == cosign-3.2.0-* ]]; then
    [[ "${MOCK_REJECT_LATEST}" != "true" && "${MOCK_REJECT}" != "true" ]]
else
    [[ "${MOCK_REJECT}" != "true" ]]
fi
COSIGN
chmod 0755 "${work_dir}/cosign"

uname() { printf '%s\n' "${mock_architecture}"; }
sleep() { :; }

find_version_from_git_tags() {
    local variable_name="$1"
    [[ "${7:-}" == "${COSIGN_LAST_KNOWN_VERSION}" ]] || return 1
    [[ "${mock_resolver_failure}" != "true" ]] || return 1
    if [[ "${mock_lookup_hang}" == "true" ]]; then sleep 30; fi
    printf '%s=%s\n' "${variable_name}" "${mock_resolved_version}"
}

curl() {
    local destination="" url=""
    while [[ $# -gt 0 ]]; do
        if [[ "$1" == "-o" ]]; then
            destination="$2"
            shift 2
        else
            url="$1"
            shift
        fi
    done
    printf '%s\n' "${url}" >> "${download_log}"
    if [[ -n "${mock_download_failure}" && "${url}" == *"${mock_download_failure}"* ]]; then
        return 22
    fi
    if [[ "${url}" == *.sigstore || "${url}" == *.sigstore.json ]]; then
        printf 'bundle\n' > "${destination}"
    else
        cp "${work_dir}/cosign" "${destination}"
    fi
}

sha256sum() {
    cat >> "${checksum_log}"
    [[ "${mock_checksum_failure}" != "true" ]]
}

# Stop at the GPG function itself, independent of the preceding comment's case.
helper_functions="$(awk '
    /^get_architecture\(\)[[:space:]]*\{[[:space:]]*$/ { copying = 1 }
    copying && /^gpg_verification\(\)[[:space:]]*\{[[:space:]]*$/ { exit }
    copying { print }
' "${install_script}")"

[[ "${helper_functions}" == *'cosign_verification() {'* ]] || {
    echo "Failed to extract Sigstore helpers from ${install_script}" >&2
    exit 1
}

source /dev/stdin <<< "${helper_functions}"
trap 'cleanup_cosign_cache; rm -rf -- "${work_dir}"' EXIT

cpython_tgz_filename="Python-3.14.10.tgz"
cpython_tgz_url="https://www.python.org/ftp/python/3.14.10/${cpython_tgz_filename}"

reset_cache() {
    if [[ -n "${COSIGN_CACHE_DIR}" && -d "${COSIGN_CACHE_DIR}" ]]; then
        rm -rf -- "${COSIGN_CACHE_DIR}"
    fi
    COSIGN_CACHE_DIR=""
    COSIGN_PINNED_BINARY=""
    COSIGN_ACTIVE_BINARY=""
    [[ -z "$(find "${TMPDIR}" -mindepth 1 -print -quit)" ]]
}
assert_downloaded() { grep -Fqx -- "$1" "${download_log}"; }
assert_called() { grep -Fq -- "$1" "${MOCK_CALLS}"; }
section() { printf '\n== %s ==\n' "$1"; }

# Exact argument list of the last Python verification (no extra, missing or regex flags).
assert_python_verify_args() {
    local version="$1" identity="$2" issuer="$3"
    local expected
    expected="$(printf '%s\n' verify-blob \
        --bundle "${COSIGN_CACHE_DIR}/python-${version}.sigstore" \
        --certificate-identity "${identity}" \
        --certificate-oidc-issuer "${issuer}" \
        "/tmp/python-src/${cpython_tgz_filename}")"
    [[ "$(< "${MOCK_LOG}")" == "${expected}" ]]
}

# Exact call the pinned Cosign makes to authenticate a newer Cosign release.
assert_release_verify_call() {
    local pinned="$1" latest="$2" arch="$3"
    grep -Fxq -- "cosign-${pinned}-${arch}|verify-blob ${COSIGN_CACHE_DIR}/cosign-${latest}-${arch}.download --bundle ${COSIGN_CACHE_DIR}/cosign-linux-${arch}.sigstore.json --certificate-identity keyless@projectsigstore.iam.gserviceaccount.com --certificate-oidc-issuer https://accounts.google.com" "${MOCK_CALLS}"
}

section "Pinned verifier: signer selection, exact arguments, checksum and cache reuse"
cosign_verification 3.14.10
assert_downloaded 'https://github.com/sigstore/cosign/releases/download/v3.1.4/cosign-linux-amd64'
assert_downloaded "${cpython_tgz_url}.sigstore"
grep -Fq -- '424e2c97d0b45fd7a6b608a87f090f35633f4c23ece5f092d48bba11aaf4bbfa' "${checksum_log}"
assert_python_verify_args 3.14.10 'hugo@python.org' 'https://github.com/login/oauth'
cosign_verification 3.15.0
assert_python_verify_args 3.15.0 'hugo@python.org' 'https://github.com/login/oauth'
cosign_verification 3.16.0
assert_python_verify_args 3.16.0 'savannah@python.org' 'https://github.com/login/oauth'
[[ "$(grep -Fc -- '/v3.1.4/cosign-linux-amd64' "${download_log}")" -eq 1 ]]
reset_cache

section "armhf maps to the arm Cosign asset and checksum"
mock_architecture="armv7l"
cosign_verification 3.14.10
assert_downloaded 'https://github.com/sigstore/cosign/releases/download/v3.1.4/cosign-linux-arm'
grep -Fq -- '09e77a313910cf5c4774508d85d017d9c60983f41bf657f83ecbd3892f7952cb' "${checksum_log}"
reset_cache
mock_architecture="x86_64"

section "Python signature rejected"
export MOCK_REJECT="true"
if cosign_verification 3.14.10; then exit 1; fi
export MOCK_REJECT="false"
reset_cache

section "Pinned Cosign checksum mismatch"
mock_checksum_failure="true"
if cosign_verification 3.14.10; then exit 1; fi
mock_checksum_failure="false"
reset_cache

section "Python bundle or pinned Cosign download fails"
mock_download_failure=".sigstore"
if cosign_verification 3.14.10; then exit 1; fi
reset_cache
mock_download_failure="cosign-linux-amd64"
if cosign_verification 3.14.10; then exit 1; fi
mock_download_failure=""
reset_cache

section "Unknown Python series returns 2 without downloading"
: > "${download_log}"
if cosign_verification 3.99.0; then
    exit 1
else
    [[ "$?" -eq 2 ]]
fi
if grep -Eq 'cosign-linux-|\.sigstore$' "${download_log}"; then exit 1; fi
reset_cache

section "Latest CPython series has a signer policy (live check)"
# Runtime safety check: any latest stable CPython series must have an entry in the
# in-script signer-policy list. This prevents a new Python minor release from
# silently passing through the fail-open path after a future Python release.
runtime_python_patch="$(
    git ls-remote --tags https://github.com/python/cpython |
        grep -oE 'refs/tags/v[0-9]+\.[0-9]+\.[0-9]+$' |
        sed 's#^refs/tags/v##' |
        sort -V |
        tail -n 1
)" || runtime_python_patch=""
if [[ -z "${runtime_python_patch}" ]]; then
    echo "TEST SAFETY FAILURE: Unable to determine the latest stable CPython release tag." >&2
    exit 1
fi
runtime_python_series="${runtime_python_patch%.*}"
if ! runtime_policy="$(get_sigstore_signer_policy "${runtime_python_series}")"; then
    echo "TEST SAFETY FAILURE: The latest CPython runtime is Python ${runtime_python_patch} (${runtime_python_series}), but src/python/install.sh has no pinned Sigstore signer policy for that series." >&2
    echo "TEST SAFETY FAILURE: Add the new series and signer/issuer to get_sigstore_signer_policy(), then rerun this test." >&2
    exit 1
fi
printf 'Python Sigstore policy safety check passed for latest runtime %s (%s)\n' "${runtime_python_patch}" "${runtime_python_series}"

section "Unsupported architecture"
: > "${download_log}"
mock_architecture="unsupported"
if cosign_verification 3.14.10; then exit 1; fi
[[ ! -s "${download_log}" ]]
reset_cache
mock_architecture="x86_64"

section "Newer Cosign promoted only after the pinned Cosign verifies it"
mock_resolved_version="3.2.0"
: > "${MOCK_CALLS}"
: > "${download_log}"
cosign_verification 3.14.10
assert_downloaded 'https://github.com/sigstore/cosign/releases/download/v3.2.0/cosign-linux-amd64'
assert_downloaded 'https://github.com/sigstore/cosign/releases/download/v3.2.0/cosign-linux-amd64.sigstore.json'
assert_release_verify_call 3.1.4 3.2.0 amd64
assert_called 'cosign-3.2.0-amd64|verify-blob'
assert_python_verify_args 3.14.10 'hugo@python.org' 'https://github.com/login/oauth'
[[ "${COSIGN_ACTIVE_BINARY}" == *'/cosign-3.2.0-amd64' ]]
reset_cache

section "Unauthenticated newer Cosign is rejected"
export MOCK_REJECT_RELEASE="true"
: > "${MOCK_CALLS}"
cosign_verification 3.14.10
[[ "${COSIGN_ACTIVE_BINARY}" == "${COSIGN_PINNED_BINARY}" ]]
assert_called 'keyless@projectsigstore.iam.gserviceaccount.com'
if grep -Fq 'cosign-3.2.0-amd64|verify-blob' "${MOCK_CALLS}"; then exit 1; fi
export MOCK_REJECT_RELEASE="false"
reset_cache

section "Newer Cosign rejects Python; pinned Cosign retries"
export MOCK_REJECT_LATEST="true"
: > "${MOCK_CALLS}"
cosign_verification 3.14.10
assert_called 'cosign-3.2.0-amd64|verify-blob'
assert_called 'cosign-3.1.4-amd64|verify-blob'
export MOCK_REJECT_LATEST="false"
reset_cache

section "Both verifiers reject Python"
export MOCK_REJECT="true"
if cosign_verification 3.14.10; then exit 1; fi
export MOCK_REJECT="false"
reset_cache

section "Newer Cosign bundle download fails"
mock_download_failure="/v3.2.0/cosign-linux-amd64.sigstore.json"
cosign_verification 3.14.10
[[ "${COSIGN_ACTIVE_BINARY}" == "${COSIGN_PINNED_BINARY}" ]]
mock_download_failure=""
reset_cache

section "Newer Cosign binary download fails"
mock_download_failure="/v3.2.0/cosign-linux-amd64"
cosign_verification 3.14.10
[[ "${COSIGN_ACTIVE_BINARY}" == "${COSIGN_PINNED_BINARY}" ]]
mock_download_failure=""
reset_cache

section "Major version 4 is never promoted"
mock_resolved_version="4.0.0"
cosign_verification 3.14.10
[[ "${COSIGN_ACTIVE_BINARY}" == "${COSIGN_PINNED_BINARY}" ]]
mock_resolved_version="3.2.0"
reset_cache

section "Tag lookup failure keeps the pinned Cosign"
mock_resolver_failure="true"
cosign_verification 3.14.10
[[ "${COSIGN_ACTIVE_BINARY}" == "${COSIGN_PINNED_BINARY}" ]]
mock_resolver_failure="false"
reset_cache

section "Older signed Cosign is never promoted (no downgrade)"
mock_resolved_version="3.1.3"
: > "${download_log}"
cosign_verification 3.14.10
[[ "${COSIGN_ACTIVE_BINARY}" == "${COSIGN_PINNED_BINARY}" ]]
if grep -Fq '/v3.1.3/' "${download_log}"; then exit 1; fi
mock_resolved_version="3.2.0"
reset_cache

section "Stalled tag lookup times out and keeps the pinned Cosign"
if type timeout > /dev/null 2>&1; then
    mock_lookup_hang="true"
    COSIGN_VERSION_LOOKUP_TIMEOUT=1
    lookup_started="${SECONDS}"
    cosign_verification 3.14.10
    [[ "${COSIGN_ACTIVE_BINARY}" == "${COSIGN_PINNED_BINARY}" ]]
    (( SECONDS - lookup_started < 15 ))
    mock_lookup_hang="false"
    COSIGN_VERSION_LOOKUP_TIMEOUT=60
    reset_cache
else
    echo "(!) 'timeout' is not installed; skipping the stalled-lookup check." >&2
fi

printf 'Sigstore verification regression checks passed\n'
