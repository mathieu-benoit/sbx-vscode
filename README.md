# VS Code in a Docker Sandbox

A [Docker Sandboxes](https://docs.docker.com/ai/sandboxes/) mixin kit that
installs [Visual Studio Code](https://code.visualstudio.com/) in the sandbox and
opens it as a native window on your host desktop, on the sandbox workspace.
Ported from the
[`vscode`](https://github.com/docker/sbx-kits-contrib/tree/v3/vscode) kit of
`docker/sbx-kits-contrib`.

> **Experimental.** It needs the experimental `--display` option of `sbx`; see
> the [kit README](kits/vscode/README.md) for the prerequisites.

## Use the published kit

The kit is published, for `linux/amd64` and `linux/arm64`, as
`ghcr.io/mathieu-benoit/sbx-vscode:latest`. Layer it onto an agent kit, from the
project directory you want to mount in the sandbox:

```sh
sbx run claude --kit ghcr.io/mathieu-benoit/sbx-vscode:latest --display .
```

To install extensions, list them in the `extensions` kit arg. They are installed
when the sandbox is created, and the sandbox can't install more afterwards (see
the [kit README](kits/vscode/README.md#install-extensions)):

```sh
sbx run claude --kit ghcr.io/mathieu-benoit/sbx-vscode:latest \
  --kit-arg extensions=ms-python.python,esbenp.prettier-vscode --display .
```

## Repository layout

| Kit | Kind | Published as |
| --- | --- | --- |
| [`kits/vscode`](kits/vscode) | Mixin: VS Code window on the host | `ghcr.io/mathieu-benoit/sbx-vscode` |

The `publish-kit` workflow builds the kit on every pull request that touches
`kits/`, and publishes `:latest` when the change reaches `main`.
