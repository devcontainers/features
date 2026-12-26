# GitHub CLI authentication and extensions

The [GitHub CLI feature](../../src/github-cli/README.md) installs `gh` on Debian/Ubuntu-based distributions with `apt` and `bash`.

## Authentication

Set `authOnSetup` to `true` to check authentication when a shell starts inside the container. GitHub CLI uses `GH_TOKEN` or `GITHUB_TOKEN` directly from the runtime environment, including values supplied through `remoteEnv`. `GH_TOKEN` takes precedence. If authentication fails with a token set, the hook prints a warning and leaves setup pending for the next shell startup. It does not save the environment token to disk.

Without an environment token or existing authentication, the hook runs `gh auth login` when a terminal is available. Non-interactive shells leave setup pending.

```json
{
    "features": {
        "ghcr.io/devcontainers/features/github-cli:2": {
            "authOnSetup": true,
            "extensions": "dlvhdr/gh-dash,github/gh-aw"
        }
    },
    "remoteEnv": {
        "GITHUB_TOKEN": "${localEnv:GITHUB_TOKEN}"
    }
}
```

If you already authenticate with GitHub CLI on the host, export a token before opening the container:

```bash
export GITHUB_TOKEN="$(gh auth token)"
```

Keep the token available in the runtime environment for subsequent `gh` commands. After successful setup, the hook skips subsequent shells unless the deferred extension configuration changes, including after a rebuild with a persistent home directory. Failed extension installs are retried on the next shell startup.

## Extensions

When `extensions` is nonempty, enable at least one installation option. Both options default to `false`; a configuration with extensions and neither option enabled fails before installing GitHub CLI.

| Options | Installation |
| --- | --- |
| `authOnSetup=true` | After authentication at shell startup, install through `gh extension install`. Supports script and precompiled extensions. |
| `installExtensionsFromGit=true` | During the container build, clone script extension repositories directly. Each repository must contain an executable file at its root matching the repository name. |
| Both enabled | Clone script extensions during the build and set up authentication at shell startup. |

A failed `gh extension install` stays pending for retry. Git cloning is used only when explicitly selected with `installExtensionsFromGit`.

For a script extension that can be installed during the build:

```json
{
    "features": {
        "ghcr.io/devcontainers/features/github-cli:2": {
            "extensions": "mislav/gh-branch",
            "installExtensionsFromGit": true
        }
    }
}
```

Build-time extensions are installed for the non-root user selected through `USERNAME` or `_REMOTE_USER`, with automatic user detection and a fallback to `root`. Runtime extensions are installed for the user whose shell runs the authentication hook.

Private extensions require a token with access to their repository. Runtime installation uses runtime authentication. Build-time git installation forwards `GH_TOKEN` or `GITHUB_TOKEN`, when available during feature installation, to the selected user through the GitHub CLI Git credential helper.
