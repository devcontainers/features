#!/bin/bash

# Optional: Import test library
source dev-container-features-test-lib

# Setup STDERR.
err() {
    echo "(!) $*" >&2
}

HL="\033[1;33m"
N="\033[0;37m"
DOCKER_COMPOSE_DOWNLOAD_RETRY_COUNT=3
DOCKER_COMPOSE_DOWNLOAD_RETRY_DELAY_SECONDS=2
echo -e "\n👉${HL} docker-compose version as installed by docker-in-docker feature${N}"
check "docker-compose" bash -c "docker-compose version"

architecture="$(dpkg --print-architecture)"
case "${architecture}" in
    amd64) target_compose_arch=x86_64 ;;
    arm64) target_compose_arch=aarch64 ;;
    *)
        echo "(!) Docker in docker does not support machine architecture '$architecture'. Please use an x86-64 or ARM64 machine."
        exit 1
esac

docker_compose_path="/usr/local/bin/docker-compose"
cli_plugins_dir="${docker_home}/cli-plugins"

# Figure out correct version of a three part version number is not passed
find_version_from_git_tags() {
    local variable_name=$1
    local requested_version=${!variable_name}
    if [ "${requested_version}" = "none" ]; then return; fi
    local repository=$2
    local prefix=${3:-"tags/v"}
    local separator=${4:-"."}
    local last_part_optional=${5:-"false"}
    if [ "$(echo "${requested_version}" | grep -o "." | wc -l)" != "2" ]; then
        local escaped_separator=${separator//./\\.}
        local last_part
        if [ "${last_part_optional}" = "true" ]; then
            last_part="(${escaped_separator}[0-9]+)?"
        else
            last_part="${escaped_separator}[0-9]+"
        fi
        local regex="${prefix}\\K[0-9]+${escaped_separator}[0-9]+${last_part}$"
        local version_list="$(git ls-remote --tags ${repository} | grep -oP "${regex}" | tr -d ' ' | tr "${separator}" "." | sort -rV)"
        if [ "${requested_version}" = "latest" ] || [ "${requested_version}" = "current" ] || [ "${requested_version}" = "lts" ]; then
            declare -g ${variable_name}="$(echo "${version_list}" | head -n 1)"
        else
            set +e
                declare -g ${variable_name}="$(echo "${version_list}" | grep -E -m 1 "^${requested_version//./\\.}([\\.\\s]|$)")"
            set -e
        fi
    fi
    if [ -z "${!variable_name}" ] || ! echo "${version_list}" | grep "^${!variable_name//./\\.}$" > /dev/null 2>&1; then
        err "Invalid ${variable_name} value: ${requested_version}\nValid values:\n${version_list}" >&2
        exit 1
    fi
    echo "${variable_name}=${!variable_name}"
}

# Use semver logic to decrement a version number then look for the closest match
find_prev_version_from_git_tags() {
    local variable_name=$1
    local current_version=${!variable_name}
    local repository=$2
    # Normally a "v" is used before the version number, but support alternate cases
    local prefix=${3:-"tags/v"}
    # Some repositories use "_" instead of "." for version number part separation, support that
    local separator=${4:-"."}
    # Some tools release versions that omit the last digit (e.g. go)
    local last_part_optional=${5:-"false"}
    # Some repositories may have tags that include a suffix (e.g. actions/node-versions)
    local version_suffix_regex=$6
    # Try one break fix version number less if we get a failure. Use "set +e" since "set -e" can cause failures in valid scenarios.
    set +e
        major="$(echo "${current_version}" | grep -oE '^[0-9]+' || echo '')"
        minor="$(echo "${current_version}" | grep -oP '^[0-9]+\.\K[0-9]+' || echo '')"
        breakfix="$(echo "${current_version}" | grep -oP '^[0-9]+\.[0-9]+\.\K[0-9]+' 2>/dev/null || echo '')"

        if [ "${minor}" = "0" ] && [ "${breakfix}" = "0" ]; then
            ((major=major-1))
            declare -g ${variable_name}="${major}"
            # Look for latest version from previous major release
            find_version_from_git_tags "${variable_name}" "${repository}" "${prefix}" "${separator}" "${last_part_optional}"
        # Handle situations like Go's odd version pattern where "0" releases omit the last part
        elif [ "${breakfix}" = "" ] || [ "${breakfix}" = "0" ]; then
            ((minor=minor-1))
            declare -g ${variable_name}="${major}.${minor}"
            # Look for latest version from previous minor release
            find_version_from_git_tags "${variable_name}" "${repository}" "${prefix}" "${separator}" "${last_part_optional}"
        else
            ((breakfix=breakfix-1))
            if [ "${breakfix}" = "0" ] && [ "${last_part_optional}" = "true" ]; then
                declare -g ${variable_name}="${major}.${minor}"
            else 
                declare -g ${variable_name}="${major}.${minor}.${breakfix}"
            fi
        fi
    set -e
}

# Function to fetch the version released prior to the latest version
get_previous_version() {
    local url=$1
    local repo_url=$2
    local variable_name=$3
    local mode=$4
    prev_version=${!variable_name}
    
    output=$(curl -s "$repo_url");

    if echo "$output" | jq -e 'type == "object"' > /dev/null; then
      message=$(echo "$output" | jq -r '.message')
      
      if [[ $message == "API rate limit exceeded"* ]]; then
            echo -e "\nAn attempt to find latest version using GitHub Api Failed... \nReason: ${message}"
            echo -e "\nAttempting to find latest version using GitHub tags."
            find_prev_version_from_git_tags prev_version "$url" "tags/v"
            declare -g ${variable_name}="${prev_version}"
       fi
    elif echo "$output" | jq -e 'type == "array"' > /dev/null; then 
        echo -e "\nAttempting to find latest version using GitHub Api."
        version=$(echo "$output" | jq -r '.[1].tag_name')
        declare -g ${variable_name}="${version#v}"
    fi
    echo "${variable_name}=${!variable_name}"
}

get_github_api_repo_url() {
    local url=$1
    echo "${url/https:\/\/github.com/https:\/\/api.github.com\/repos}/releases"
}

install_using_get_previous_version() {
    local url=$1
    local mode=$2
    local repo_url=$(get_github_api_repo_url "$url")
    echo -e "\n(!) Failed to fetch the latest artifacts for docker-compose v${compose_version}..."
    get_previous_version "$url" "$repo_url" compose_version "$mode"
    echo -e "\nAttempting to install v${compose_version}"
    download_and_verify_docker_compose \
        "https://github.com/docker/compose/releases/download/v${compose_version}/docker-compose-linux-${target_compose_arch}" \
        "https://github.com/docker/compose/releases/download/v${compose_version}/docker-compose-linux-${target_compose_arch}.sha256" \
        "${docker_compose_path}"
}

install_docker_compose() {
    mode=$1
    compose_version="2.25.xyz"
    docker_compose_url="https://github.com/docker/compose"
    echo "(*) Installing docker-compose ${compose_version}..."
    compose_download_status=0
    download_and_verify_docker_compose \
        "https://github.com/docker/compose/releases/download/v${compose_version}/docker-compose-linux-${target_compose_arch}" \
        "https://github.com/docker/compose/releases/download/v${compose_version}/docker-compose-linux-${target_compose_arch}.sha256" \
        "${docker_compose_path}" || compose_download_status=$?
    if [ "${compose_download_status}" -eq 2 ]; then
        install_using_get_previous_version "$docker_compose_url" "$mode"
    elif [ "${compose_download_status}" -ne 0 ]; then
        return "${compose_download_status}"
    fi
}

download_and_verify_docker_compose() {
  local binary_url=$1
  local checksum_url=$2
  local docker_compose_path=$3
  local checksum_file
  local checksum
  local binary_downloaded=false
  local checksum_downloaded=false
  local checksum_error=""
  local retry_attempt=1
  local retry_delay=$DOCKER_COMPOSE_DOWNLOAD_RETRY_DELAY_SECONDS
  local max_attempts=$((DOCKER_COMPOSE_DOWNLOAD_RETRY_COUNT + 1))

  checksum_file="$(mktemp)"
  while [ "${retry_attempt}" -le "${max_attempts}" ]; do
    checksum_error=""
    if [ "${binary_downloaded}" != "true" ]; then
      rm -f "${docker_compose_path}"
      if curl -fsSL "${binary_url}" -o "${docker_compose_path}"; then
        binary_downloaded=true
      elif [ "${retry_attempt}" -eq "${max_attempts}" ]; then
        rm -f "${checksum_file}"
        echo "(!) Failed to download Docker Compose binary from: ${binary_url}" >&2
        return 2
      fi
    fi

    if [ "${binary_downloaded}" = "true" ] && [ "${checksum_downloaded}" != "true" ]; then
      if curl -fsSL "${checksum_url}" -o "${checksum_file}"; then
        checksum="$(awk 'NR == 1 {print $1}' "${checksum_file}")"
        if echo "${checksum}" | grep -Eq '^[0-9A-Fa-f]{64}$'; then
          checksum_downloaded=true
          checksum_error=""
        else
          checksum_error="invalid"
        fi
      else
        checksum_error="download"
      fi
    fi

    if [ "${binary_downloaded}" = "true" ] && [ "${checksum_downloaded}" = "true" ]; then
      if printf '%s  %s\n' "${checksum}" "${docker_compose_path}" | sha256sum -c -; then
        if ! chmod +x "${docker_compose_path}"; then
          rm -f "${checksum_file}"
          return 1
        fi
        rm -f "${checksum_file}"
        return 0
      fi
      checksum_error="mismatch"
      binary_downloaded=false
      rm -f "${docker_compose_path}"
    fi

    if [ "${retry_attempt}" -lt "${max_attempts}" ]; then
      if [ "${checksum_error}" = "mismatch" ]; then
        echo "(*) Docker Compose checksum mismatch; retrying binary download in ${retry_delay} seconds (${retry_attempt}/${DOCKER_COMPOSE_DOWNLOAD_RETRY_COUNT})..." >&2
      elif [ "${binary_downloaded}" != "true" ]; then
        echo "(*) Docker Compose binary download failed; retrying in ${retry_delay} seconds (${retry_attempt}/${DOCKER_COMPOSE_DOWNLOAD_RETRY_COUNT})..." >&2
      elif [ "${checksum_downloaded}" != "true" ]; then
        echo "(*) Docker Compose checksum download or validation failed; retrying in ${retry_delay} seconds (${retry_attempt}/${DOCKER_COMPOSE_DOWNLOAD_RETRY_COUNT})..." >&2
      fi
      sleep "${retry_delay}"
      retry_delay=$((retry_delay * 2))
    fi
    retry_attempt=$((retry_attempt + 1))
  done

  rm -f "${checksum_file}"
  if [ "${binary_downloaded}" != "true" ] && [ "${checksum_downloaded}" != "true" ]; then
    echo "(!) Failed to download Docker Compose binary from: ${binary_url}" >&2
    return 2
  fi
  if [ "${checksum_error}" = "invalid" ]; then
    echo "(!) Invalid Docker Compose checksum downloaded from: ${checksum_url}" >&2
  elif [ "${checksum_error}" = "download" ]; then
    echo "(!) Failed to download Docker Compose checksum from: ${checksum_url}" >&2
  else
    echo "(!) Docker Compose binary checksum verification failed for: ${checksum_url}" >&2
  fi
  return 3
}

echo -e "\n👉${HL} docker-compose version as installed by docker-in-docker test ( installing by github api ) ${N}"
install_docker_compose "install_from_github_api_valid"
mkdir -p ${cli_plugins_dir}
cp ${docker_compose_path} ${cli_plugins_dir}

check "docker-compose" bash -c "docker-compose version"

echo -e "\n👉${HL} docker-compose version as installed by docker-in-docker test ( installing by find_prev_version_from_git_tags ) ${N}"
install_docker_compose
mkdir -p ${cli_plugins_dir}
cp ${docker_compose_path} ${cli_plugins_dir}

check "docker-compose" bash -c "docker-compose version"
