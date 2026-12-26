#!/usr/bin/env bash

set -euo pipefail

scripts_dir="${1:-/usr/local/share/github-cli}"
auth_script="${2:-/usr/local/share/github-cli-auth-on-setup.sh}"
test_root="$(mktemp -d)"
trap 'chmod u+w "${test_root}/config"; rm -rf "${test_root}"' EXIT
bin_dir="${test_root}/bin"
home_dir="${test_root}/home"
config_file="${test_root}/config/extensions.env"
log_file="${home_dir}/log"
marker_file="${home_dir}/.config/vscode-dev-containers/github-cli-auth-already-ran"

mkdir -p "${bin_dir}" "${home_dir}" "${test_root}/config"
printf 'EXTENSIONS=%q\n' 'dlvhdr/gh-dash,github/gh-aw' > "${config_file}"
# Match the root-owned config directory that a runtime user cannot remove.
chmod 555 "${test_root}/config"
chmod 755 "${test_root}"

cat > "${bin_dir}/gh" <<'STUB'
#!/bin/bash
set -euo pipefail

case "${1:-}:${2:-}" in
    auth:status)
        echo auth-status >> "${HOME}/log"
        [ "${GH_TOKEN:-}" = test-token ]
        ;;
    auth:login|extension:list)
        echo "unexpected-command:$*" >> "${HOME}/log"
        exit 1
        ;;
    extension:install)
        [ "${GH_TOKEN:-}" = test-token ]
        # gh already succeeds when the requested extension is installed.
        if [ -f "${HOME}/installed" ] && grep -Fxq "${3}" "${HOME}/installed"; then
            exit 0
        fi
        [ ! -f "${HOME}/fail-install" ]
        echo "extension-install:${3}" >> "${HOME}/log"
        echo "${3}" >> "${HOME}/installed"
        mkdir -p "${HOME}/.local/share/gh/extensions/${3##*/}"
        ;;
    *) exit 1 ;;
esac
STUB

cat > "${bin_dir}/git" <<'STUB'
#!/bin/bash
echo git-called >> "${HOME}/log"
exit 99
STUB
chmod +x "${bin_dir}/gh" "${bin_dir}/git"

run_auth_hook() {
    # shellcheck disable=SC2016 # These arguments are expanded by the child shell.
    local hook_command=(env -u GITHUB_TOKEN -u GH_ENTERPRISE_TOKEN -u GITHUB_ENTERPRISE_TOKEN "PATH=${bin_dir}:${PATH}" "HOME=${home_dir}" "XDG_DATA_HOME=${home_dir}/.local/share" GH_TOKEN=test-token
        bash -c 'source "$1"; DEFERRED_EXTENSIONS_ENV="$2"; DEFERRED_EXTENSIONS_SCRIPT="$3"; main' _
        "${auth_script}" "${config_file}" "${scripts_dir}/install-extensions.sh")
    if [ "$(id -u)" -eq 0 ]; then
        su -s /bin/bash nobody -c "$(printf '%q ' "${hook_command[@]}")"
    else
        "${hook_command[@]}"
    fi
}

if [ "$(id -u)" -eq 0 ]; then
    chown -R "$(id -u nobody):$(id -g nobody)" "${home_dir}"
fi

run_auth_hook
grep -Fxq 'extension-install:dlvhdr/gh-dash' "${log_file}"
grep -Fxq 'extension-install:github/gh-aw' "${log_file}"
test -f "${marker_file}"
test -f "${config_file}"

# A rebuild changes the config, but keeps the user's home and auth marker.
printf 'EXTENSIONS=%q\n' 'dlvhdr/gh-dash,github/gh-aw,example/gh-added' > "${config_file}"
touch "${home_dir}/fail-install"
run_auth_hook
if grep -Fxq 'extension-install:example/gh-added' "${log_file}"; then
    echo 'Extension installation succeeded despite the simulated failure' >&2
    exit 1
fi

# A failed install must remain pending and succeed on the next shell startup.
rm "${home_dir}/fail-install"
run_auth_hook
grep -Fxq 'extension-install:example/gh-added' "${log_file}"
test -d "${home_dir}/.local/share/gh/extensions/gh-added"

# An unchanged, non-removable config must not trigger installation on every shell.
rm "${home_dir}/installed"
run_auth_hook
test "$(grep -c '^extension-install:' "${log_file}")" -eq 3
# Only the hook checks auth once per pending setup; the installer must not pre-check.
test "$(grep -Fxc auth-status "${log_file}")" -eq 3
if grep -Eq '^(git-called|unexpected-command:)' "${log_file}"; then
    echo 'Unexpected login, extension list, or git fallback' >&2
    exit 1
fi
