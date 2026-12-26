#!/usr/bin/env bash

set -euo pipefail

MARKER_FILE="${HOME}/.config/vscode-dev-containers/github-cli-auth-already-ran"
DEFERRED_EXTENSIONS_ENV=/usr/local/share/github-cli/extensions.env
DEFERRED_EXTENSIONS_SCRIPT=/usr/local/share/github-cli/install-extensions.sh

is_auth_setup_complete() {
	[ -f "${MARKER_FILE}" ] && [ "$(cat "${MARKER_FILE}")" = "$(deferred_extensions_fingerprint)" ]
}

deferred_extensions_fingerprint() {
	if has_deferred_extensions; then
		sha256sum "${DEFERRED_EXTENSIONS_ENV}" | cut -d ' ' -f 1
	fi
}

mark_auth_setup_complete() {
	mkdir -p "$(dirname "${MARKER_FILE}")"
	# The config may remain root-owned. Remember it so unchanged shells skip it,
	# while a rebuild with different extensions runs the installer again.
	deferred_extensions_fingerprint > "${MARKER_FILE}"
}

is_gh_available() {
	command -v gh > /dev/null 2>&1
}

is_authenticated() {
	gh auth status > /dev/null 2>&1
}

has_deferred_extensions() {
	[ -f "${DEFERRED_EXTENSIONS_ENV}" ] && [ -x "${DEFERRED_EXTENSIONS_SCRIPT}" ]
}

clear_deferred_extensions_config() {
	rm -f "${DEFERRED_EXTENSIONS_ENV}" >/dev/null 2>&1 || true
}

install_deferred_extensions() {
	if ! has_deferred_extensions; then
		return 0
	fi

	# shellcheck disable=SC1090
	. "${DEFERRED_EXTENSIONS_ENV}"

	if [ -z "${EXTENSIONS:-}" ]; then
		return 0
	fi

	EXTENSIONS="${EXTENSIONS}" INSTALL_EXTENSIONS_FROM_GIT="${INSTALL_EXTENSIONS_FROM_GIT:-false}" bash "${DEFERRED_EXTENSIONS_SCRIPT}"
}

run_deferred_extensions_if_present() {
	if install_deferred_extensions; then
		clear_deferred_extensions_config
		return 0
	fi

	return 1
}

main() {
	if is_auth_setup_complete || ! is_gh_available; then
		exit 0
	fi

	if ! is_authenticated; then
		if [ -n "${GH_TOKEN:-${GITHUB_TOKEN:-}}" ]; then
			echo "(!) GitHub CLI authentication failed with GH_TOKEN or GITHUB_TOKEN set. Check the token and its permissions; setup will retry on the next shell startup." >&2
			exit 0
		fi

		if [ ! -t 0 ] || [ ! -t 1 ]; then
			exit 0
		fi

		gh auth login || true
		if ! is_authenticated; then
			exit 0
		fi
	fi

	if run_deferred_extensions_if_present; then
		mark_auth_setup_complete
	fi
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	main
fi
