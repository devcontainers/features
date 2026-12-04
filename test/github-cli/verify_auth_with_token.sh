#!/usr/bin/env bash

set -euo pipefail

auth_script="${1:-/usr/local/share/github-cli-auth-on-setup.sh}"
test_root="$(mktemp -d)"
trap 'rm -rf "${test_root}"' EXIT
mkdir -p "${test_root}/bin"

cat > "${test_root}/bin/gh" <<'STUB'
#!/bin/bash
set -euo pipefail

case "${1:-}:${2:-}" in
    auth:status)
        [ "${GH_TOKEN:-${GITHUB_TOKEN:-}}" = valid-token ]
        ;;
    *)
        echo "Unexpected gh command: $*" >> "${HOME}/unexpected-command"
        exit 1
        ;;
esac
STUB
chmod +x "${test_root}/bin/gh"

run_auth_hook() {
    env -u GH_TOKEN -u GITHUB_TOKEN -u GH_ENTERPRISE_TOKEN -u GITHUB_ENTERPRISE_TOKEN \
        "PATH=${test_root}/bin:${PATH}" "HOME=${home_dir}" "$@" \
        bash -c 'source "$1"; DEFERRED_EXTENSIONS_ENV="$HOME/extensions.env"; main' _ \
        "${auth_script}" </dev/null > "${test_root}/stdout" 2> "${test_root}/stderr"
}

for token_variable in GH_TOKEN GITHUB_TOKEN; do
    home_dir="${test_root}/${token_variable}"
    mkdir -p "${home_dir}"
    marker_file="${home_dir}/.config/vscode-dev-containers/github-cli-auth-already-ran"

    # Invalid environment tokens must warn without attempting login or marking success.
    run_auth_hook "${token_variable}=invalid-token"
    grep -Fq 'authentication failed' "${test_root}/stderr"
    test ! -f "${marker_file}"
    test ! -f "${home_dir}/unexpected-command"
    if grep -Fq invalid-token "${test_root}/stderr"; then
        echo 'The authentication warning leaked the token' >&2
        exit 1
    fi

    # A corrected token is used directly on the next shell startup.
    run_auth_hook "${token_variable}=valid-token"
    test -f "${marker_file}"
    test ! -s "${test_root}/stderr"
    test ! -f "${home_dir}/unexpected-command"
done

# Without a token or a terminal, leave setup pending without prompting.
home_dir="${test_root}/no-token"
mkdir -p "${home_dir}"
run_auth_hook
test ! -f "${home_dir}/.config/vscode-dev-containers/github-cli-auth-already-ran"
test ! -f "${home_dir}/unexpected-command"
test ! -s "${test_root}/stderr"
