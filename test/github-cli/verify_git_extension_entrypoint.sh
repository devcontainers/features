#!/usr/bin/env bash

set -euo pipefail

installer="${1:-/usr/local/share/github-cli/install-extension-from-git.sh}"
test_root="$(mktemp -d)"
trap 'rm -rf "${test_root}"' EXIT
mkdir -p "${test_root}/bin" "${test_root}/home"

cat > "${test_root}/bin/git" <<'STUB'
#!/bin/bash
set -euo pipefail
target="${@: -1}"
mkdir -p "${target}"
case "${target##*/}" in
    gh-script)
        printf '#!/bin/bash\necho runnable\n' > "${target}/gh-script"
        chmod +x "${target}/gh-script"
        ;;
    gh-not-executable)
        touch "${target}/gh-not-executable"
        ;;
esac
STUB
chmod +x "${test_root}/bin/git"

install_extension() {
    PATH="${test_root}/bin:${PATH}" HOME="${test_root}/home" \
        XDG_DATA_HOME="${test_root}/data" EXTENSION="example/$1" bash "${installer}"
}

extensions_root="${test_root}/data/gh/extensions"
install_extension gh-script
test "$("${extensions_root}/gh-script/gh-script")" = runnable
install_extension gh-script

# A missing binary and a non-executable file must both fail, including on retry.
for extension in gh-precompiled gh-not-executable; do
    for attempt in 1 2; do
        if install_extension "${extension}" > "${test_root}/output" 2>&1; then
            echo "Expected ${extension} installation attempt ${attempt} to fail" >&2
            exit 1
        fi
        grep -Fq "no executable '${extension}'" "${test_root}/output"
        test ! -e "${extensions_root}/${extension}"
    done
done

# A previous incomplete checkout must not be accepted or delete existing user data.
mkdir "${extensions_root}/gh-existing"
echo preserved > "${extensions_root}/gh-existing/user-data"
if install_extension gh-existing > "${test_root}/output" 2>&1; then
    echo 'Expected an existing checkout without an entry point to fail' >&2
    exit 1
fi
grep -Fq "no executable 'gh-existing'" "${test_root}/output"
grep -Fxq preserved "${extensions_root}/gh-existing/user-data"
