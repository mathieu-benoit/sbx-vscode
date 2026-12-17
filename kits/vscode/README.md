# vscode

> **Experimental.** This kit depends on `--display`, which is an experimental
> sbx feature gated behind a feature flag. See [Prerequisites](#prerequisites).

A mixin that installs [Visual Studio Code](https://code.visualstudio.com/) and
launches it as a native window on the host desktop. The editor opens the
sandbox workspace on startup, so files you create or edit through the agent are
immediately visible in VS Code, and edits you make in the editor are immediately
visible to the agent.

> **Alternative:** if you want browser-accessible VS Code without the `--display`
> flag, use the
> [`code-server`](https://github.com/docker/sbx-kits-contrib/tree/v3/code-server)
> kit instead.

Ported from the
[`vscode`](https://github.com/docker/sbx-kits-contrib/tree/v3/vscode) kit of
`docker/sbx-kits-contrib`, with the install moved from a lifecycle hook into the
kit image (see [What is in the image](#what-is-in-the-image)).

## Prerequisites

This is a **v3 kit**. Use an `sbx` build that supports v3 kits and the
experimental `--display` option. Compose it with a v3 agent kit, such as the
published `claude` or `shell` kit. A v1/v2 kit cannot be mixed with a v3 kit.

VS Code renders to the host compositor via `--display`, which requires enabling
a feature flag:

```console
$ sbx settings set platform.allowExperimentalFeatures true
$ sbx settings set feature.sandbox-display true
```

To copy and paste text between the host and the VS Code window, also enable the
clipboard settings:

```console
$ sbx settings set clipboard.textCopy true
$ sbx settings set clipboard.textPaste true
```

## Usage

The kit is published, for `linux/amd64` and `linux/arm64`, as
`ghcr.io/mathieu-benoit/sbx-vscode:latest`:

```console
$ sbx run claude \
    --kit ghcr.io/mathieu-benoit/sbx-vscode:latest \
    --display ~/my-project
```

`sbx` only runs kits from allowed sources (`kit.allowedSources`). If it refuses
`ghcr.io/mathieu-benoit/`, it prints the `sbx settings set kit.allowedSources`
command that adds the publisher; run that, keeping your existing entries.

From a checkout of this repository:

```console
$ sbx run claude --display --kit ./kits/vscode ~/my-project
```

To load it directly from Git, replace `<commit-sha>` with the full 40-character
SHA of a commit containing this kit. The source repository must be allowed by
your `kit.allowedSources` policy.

```console
$ sbx run claude --display \
    --kit "git+https://github.com/mathieu-benoit/sbx-vscode.git#ref=<commit-sha>&dir=kits/vscode" \
    ~/my-project
```

The VS Code window appears on your host desktop. The `claude` terminal session
runs concurrently in the same sandbox — both share the workspace at the path
you passed.

You can use any agent that accepts `--kit`:

```console
$ sbx run shell --display --kit ghcr.io/mathieu-benoit/sbx-vscode:latest ~/my-project
```

## Install extensions

The `extensions` kit arg lists the VS Code extensions to install when the
sandbox is created. A kit arg is a single string, so the list is comma-separated.
Each entry is a marketplace ID, `publisher.name`, optionally pinned with
`@version`. It works with the published image:

```console
$ sbx run claude --display \
    --kit ghcr.io/mathieu-benoit/sbx-vscode:latest \
    --kit-arg extensions=ms-python.python,esbenp.prettier-vscode@12.4.0 \
    ~/my-project
```

`--kit-args-file <file>` takes the same `name=value` from a file, for a long list.
The value is checked against a pattern when the kit is loaded, so anything that is
not a comma-separated list of `publisher.name[@version]` is refused before the
sandbox is created. With no value, no extension is installed.

How it behaves:

- **Install time only.** The marketplace hosts (`marketplace.visualstudio.com`,
  `*.gallery.vsassets.io`, `*.gallerycdn.vsassets.io`) are on the kit's
  install-phase allow-list, which is open while the install hook runs and closed
  before the sandbox starts. The kit allows no network access at runtime, so
  nobody using the sandbox can install an extension from the marketplace.
- **Read-only for the sandbox user.** Extensions go into
  `/usr/local/share/vscode-extensions`, owned by root, and the launcher passes
  that directory to VS Code. The agent user can read it, but not add, remove or
  update an extension, even if the network were open.
- **The extensions' own dependencies come along.** Installing
  `ms-azuretools.vscode-docker` also installs `ms-azuretools.vscode-containers`.
- **A bad entry fails the sandbox creation.** If an extension can't be installed
  (a typo, an extension that doesn't exist, an unreachable marketplace), the
  install hook fails and so does `sbx run`/`sbx create`, instead of leaving an
  editor that silently lacks an extension.
- **To change the set, recreate the sandbox.** The install hook runs once per
  sandbox.
- **Unpinned means latest at create time.** Two sandboxes created on different
  days can get different versions. Pin with `@version` to get the same one.
- **Extensions that download tools when they first run** (Go, C#, Rust and some
  Python tooling fetch binaries on activation) install but can't fetch them,
  because the network is closed at runtime.

An organizational policy can override this: see
[Extensions don't install](#troubleshooting).

## What is in the image

VS Code and the Electron libraries it needs are installed when the kit image is
built, not when a sandbox is created. [`vscode.dockerfile`](vscode.dockerfile)
runs the install on the sandbox template the agent kits layer onto
(`docker.io/sbx/shell`),
downloads the release `.deb`, checks it against a pinned sha256 and installs it
with apt so its dependencies are resolved. It then ships only the files the new
packages own, plus the launcher, `/usr/local/bin/code`
([`files/usr/local/bin/code`](files/usr/local/bin/code)). A new sandbox
therefore starts with VS Code already in place. The Microsoft apt repository is
not registered in the sandbox. The only thing installed at create time is the
extensions you ask for (see [Install extensions](#install-extensions)), and the
kit allows no network access at runtime.

## Try another VS Code version

The published kit installs one release, `1.151.0`, which `provides` in
`vscode.yaml` states. To try another release locally, pass `CODE_VERSION` as a
build arg when building the kit from source:

```console
$ docker buildx build -f kits/vscode/vscode.yaml --build-arg CODE_VERSION=1.149.0 kits/vscode
```

Such an image still states `vscode@1.151.0` in `provides`, so use it to test,
not to publish.

The default release is checked against a sha256 recorded in
`vscode.dockerfile`. For any other release the build reads the expected sha256
from Microsoft's update API, which catches a corrupted download but trusts
Microsoft's endpoint for the expected value.

To change the default, edit `CODE_VERSION`, `CODE_SHA256_VERSION` and both
`CODE_SHA256_*` values in `vscode.dockerfile` together, and `provides` in
`vscode.yaml`. The checksums are the `sha256hash` field of
`https://update.code.visualstudio.com/api/versions/<version>/linux-deb-x64/stable`
(and `linux-deb-arm64`).

## Build validation

Validate the descriptor and build it with the v3 kit frontend:

```console
$ sbx kit validate ./kits/vscode
```

The `publish-kit` workflow builds the kit for `linux/amd64` and `linux/arm64` on
every pull request that touches `kits/`, checks it with `kit-tck`, and publishes
`:latest` when the change reaches `main`.

To smoke-test the editor, launch the mixin with `--display` as shown above.
Confirm the VS Code window opens on the host, then save a file in the editor
and check that it appears in the shared sandbox workspace.

## The sandbox keeps running

VS Code is a background process of the sandbox, which sbx does not count as a
client session. The kit therefore declares `long-running@1`, so the sandbox does
not auto-stop when the agent's terminal session ends, and the VS Code window
stays open. Closing the window does not stop the sandbox either. Stop it when
you are done:

```console
$ sbx stop <sandbox-name>
```

## How the display surface works

`--display` provisions a Wayland socket inside the microVM and connects it to
the host compositor. VS Code is started with `--ozone-platform=wayland`, so its
window is a first-class Wayland surface on the host — resize, focus, and
clipboard work as expected.

The startup command runs as root and immediately drops to uid 1000 via `setpriv`
before exec'ing VS Code. This keeps the kit portable across base templates that
use different usernames at uid 1000 (e.g. `agent` in the standard
`docker/sandbox-templates`). The startup hook explicitly inherits
`WORKSPACE_DIR` and `PATH` so the editor opens the mounted workspace.

## Troubleshooting

**The VS Code window closes when the agent session ends**

The sandbox auto-stopped when its last client session disconnected, which takes
the window with it (`sbx daemon logs` shows `auto-stopped runtime after last
session disconnected`). The kit declares `long-running@1` to prevent that, so
this means the sandbox was created from an older copy of the kit: recreate it.
`sbx ls` shows a sandbox that survives as `running (detached)`.

**VS Code window doesn't appear**

Check that you passed `--display` to `sbx run`/`sbx create` and that
`feature.sandbox-display` is enabled:

```console
$ sbx settings get feature.sandbox-display
```

Also check that your `sbx` build supports v3 kits and `--display`. Then run the
launcher in a sandbox terminal to see its error, which is hidden when it runs as
a background startup hook:

```console
$ code
```

**VS Code window was closed — how to reopen it**

The launcher is on PATH inside the sandbox. Run it from any terminal session in
the sandbox:

```console
$ code &
```

**The Welcome / "Sign in to use GitHub Copilot" screen appears**

The launcher starts VS Code with `--skip-welcome`, which skips the first-run
Welcome and sign-in onboarding. If you still see it, your sandbox is running an
older copy of the kit: recreate it.

**`net_error -202` errors in the startup log**

The kit's startup log (`cat /var/log/sbx-kit-startup.log` in the sandbox)
contains repeated lines like `ssl_client_socket_impl.cc: handshake failed ...
net_error -202`. They are expected and harmless. `-202` is Chromium's
`ERR_CERT_AUTHORITY_INVALID`. The errors come from requests to hosts the
sandbox's network policy blocks: VS Code's telemetry and experimentation
services (`mobile.events.data.microsoft.com`, `default.exp-tas.com`,
`exp.*.githubcopilot.com`), its update check (`update.code.visualstudio.com`)
and `redirector.gvt1.com`. The sandbox proxy answers those requests with a
certificate from its own CA, which VS Code's Chromium network stack does not
trust, so it logs a certificate error instead of the proxy's `403 Forbidden`.
`sbx policy log <sandbox-name>` lists the same hosts as blocked.

**Extensions don't install, or I can't install one from the editor**

Extensions are installed once, when the sandbox is created, from the
`extensions` kit arg, and the editor can't install more: the marketplace is
closed at runtime and the extensions directory is read-only for the sandbox user.
This is by design. To add an extension, recreate the sandbox with it in the
list.

If the sandbox creation fails during the install, the output names the extension
that failed. Check that its ID is `publisher.name` exactly as the marketplace
shows it, then list what was blocked:

```console
$ sbx policy log <sandbox-name>
```

The install-phase hosts are `marketplace.visualstudio.com`,
`*.gallery.vsassets.io` and `*.gallerycdn.vsassets.io`. If those are blocked, an
organizational policy may be governing the sandbox's network. Under one, the
rules a kit declares can be listed but inactive
(`sbx policy ls --include-inactive`), and only the organization's rules apply.
Ask the organization's admin to add those hosts to its policy.

Hosts the install log reports as blocked and that are not in that list (OCSP and
CRL certificate-revocation hosts, `main.vscode-cdn.net`, telemetry) are not
allowed by the kit, and the extension install does not need them.
