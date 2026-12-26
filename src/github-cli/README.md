
# GitHub CLI (github-cli)

Installs the GitHub CLI. Auto-detects latest version and installs needed dependencies.

## Example Usage

```json
"features": {
    "ghcr.io/devcontainers/features/github-cli:2": {}
}
```

## Options

| Options Id | Description | Type | Default Value |
|-----|-----|-----|-----|
| version | Select version of the GitHub CLI, if not latest. | string | latest |
| installDirectlyFromGitHubRelease | - | boolean | true |
| extensions | Comma-separated list of GitHub CLI extensions to install (e.g. 'dlvhdr/gh-dash,github/gh-aw'). Requires authOnSetup for runtime installation with gh or installExtensionsFromGit for build-time script extensions. | string | - |
| installExtensionsFromGit | Install script extensions by cloning their repositories directly instead of using `gh extension install`. Requires an executable matching the repository name at its root. Installs during feature setup even when `authOnSetup` is enabled. | boolean | false |
| authOnSetup | Use GH_TOKEN or GITHUB_TOKEN from the runtime environment, or start gh auth login in an interactive shell if you are not already authenticated. Defers extension installation until authentication unless installExtensionsFromGit is true. | boolean | false |

## OS Support

This Feature should work on recent versions of Debian/Ubuntu-based distributions with the `apt` package manager installed.

`bash` is required to execute the `install.sh` script.

## Usage

See the [GitHub CLI usage guide](../../docs/usage/github-cli.md) for authentication and extension configuration.


---

_Note: This file was auto-generated from the [devcontainer-feature.json](https://github.com/devcontainers/features/blob/main/src/github-cli/devcontainer-feature.json).  Add additional notes to a `NOTES.md`._
