
# GitHub CLI (github-cli)

Installs the GitHub CLI. Auto-detects latest version and installs needed dependencies.

## Example Usage

```json
"features": {
    "ghcr.io/devcontainers/features/github-cli:1": {}
}
```

## Options

| Options Id | Description | Type | Default Value |
|-----|-----|-----|-----|
| version | Select version of the GitHub CLI, if not latest. | string | latest |
| installDirectlyFromGitHubRelease | - | boolean | true |
| extensions | Comma-separated list of GitHub CLI extensions to install (e.g. 'mislav/gh-branch'). Uses `gh extension install` with a git fallback by default. Precompiled extensions require authenticated installation with `gh`. | string | - |
| installExtensionsFromGit | Install script extensions by cloning their repositories directly instead of using `gh extension install`. Requires an executable matching the repository name at its root. Installs during feature setup even when `authOnSetup` is enabled. | boolean | false |
| authOnSetup | Automatically authenticate with `gh auth login --with-token` when `GH_TOKEN` or `GITHUB_TOKEN` is available, otherwise start `gh auth login` on the first interactive shell if you are not already authenticated. Defers extension installation until authentication unless `installExtensionsFromGit` is true. | boolean | false |

## OS Support

This Feature should work on recent versions of Debian/Ubuntu-based distributions with the `apt` package manager installed.

`bash` is required to execute the `install.sh` script.

## Authentication

If you set the `authOnSetup` option, the feature installs a shell startup hook script. When `gh auth status` shows you are not already authenticated, the hook first tries `gh auth login --with-token` if `GH_TOKEN` or `GITHUB_TOKEN` is available in the environment, otherwise it falls back to `gh auth login` in an interactive shell. This happens after the dev container starts, so it can use values injected through runtime environment settings like `remoteEnv`. After successful setup, the hook skips subsequent shells unless the deferred extension configuration changes, including after a rebuild with a persistent home directory. Failed extension installs are retried on the next shell startup.

Example:

```json
{
	"features": {
		"ghcr.io/devcontainers/features/github-cli:1": {
			"authOnSetup": true,
			"extensions": "dlvhdr/gh-dash,github/gh-aw"
		}
	},
	"remoteEnv": {
		"GITHUB_TOKEN": "${localEnv:GITHUB_TOKEN}"
	}
}
```

If you already authenticate on the host with GitHub CLI, export a token before opening the dev container:

```bash
export GITHUB_TOKEN="$(gh auth token)"
```

Then the `remoteEnv` example above will pass that token into the container's post-start auth flow.

## Extensions

If you set the `extensions` option, the feature tries `gh extension install` during feature setup and falls back to cloning the repository if authentication is unavailable or the install fails. Both `authOnSetup` and `installExtensionsFromGit` default to `false`.

```json
{
	"features": {
		"ghcr.io/devcontainers/features/github-cli:1": {
			"extensions": "mislav/gh-branch"
		}
	}
}
```

When `authOnSetup=true`, extension installation is deferred until that post-start auth flow runs so runtime tokens can be used for authenticated installs, unless `installExtensionsFromGit=true`. Extensions are installed for the most appropriate non-root user (based on `USERNAME` / `_REMOTE_USER`), with a fallback to `root`.

Set `installExtensionsFromGit` to `true` if you want to skip `gh extension install` and always clone extension repositories directly. In that mode, extensions install during feature setup even when `authOnSetup` is enabled. Git-based installation, including the fallback, requires an executable file at the repository root with the same name as the repository. A clone without that entry point fails explicitly. Precompiled extensions such as `dlvhdr/gh-dash` need authenticated `gh extension install`; use `authOnSetup=true` with `installExtensionsFromGit=false` to install them with runtime authentication.

Private extensions can be installed when `GH_TOKEN` or `GITHUB_TOKEN` is available during feature installation with `installExtensionsFromGit=true`. The token is forwarded to the selected non-root user and used through the GitHub CLI Git credential helper. With `authOnSetup=true`, runtime tokens can be used for deferred installs instead.


---

_Note: This file was auto-generated from the [devcontainer-feature.json](https://github.com/devcontainers/features/blob/main/src/github-cli/devcontainer-feature.json).  Add additional notes to a `NOTES.md`._
