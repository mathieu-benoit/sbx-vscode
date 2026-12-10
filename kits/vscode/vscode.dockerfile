# syntax=docker/dockerfile:1
# The overlay: VS Code and the Electron libraries it needs, landing on the
# Debian-based sandbox templates the agent kits (shell, claude, ...) run on.
#
# Everything is installed here, at build time, so a sandbox starts with VS Code
# already in place: no apt run, no Microsoft apt repository, no download and no
# install-phase network allow list at sandbox creation.
#
# An apt install cannot be relocated into an overlay (the packages want their
# own dpkg database), so the sandbox template becomes a build stage, the
# unmodified install runs there, and the overlay carries out exactly the files
# the new packages own. Those are read from dpkg (`dpkg -L`) rather than
# guessed, and the set of packages is the difference between the package list
# before and after the install, so the transitive libraries come along.
#
# The build stage must be the image the overlay lands on, because "new" means
# "not on the base". docker.io/sbx/shell is the workload every agent mixin
# layers onto, and the claude template carries the same package set. Do not
# build against dhi.io/sbx-templates:shell: it also ships a JDK, Go and Node, so
# libnss3 and its neighbours look pre-installed there, are left out of the
# overlay, and VS Code then fails to start on the leaner sandbox with
# "libnss3.so: cannot open shared object file".
ARG BASE_IMAGE=docker.io/sbx/shell:latest
FROM ${BASE_IMAGE} AS build

ARG TARGETARCH
ARG DEBIAN_FRONTEND=noninteractive

# CODE_VERSION is the `version` kit arg of vscode.yaml (its `buildArg`), so
# `--kit-arg version=<x.y.z>` builds another release. Its default must be the
# same as the `default` of that arg.
#
# The checksums below pin the release named by CODE_SHA256_VERSION, which is the
# default one: building that release is checked against a sha256 recorded here.
# Bump CODE_VERSION, CODE_SHA256_VERSION and both checksums together, and the
# default of the `version` arg in vscode.yaml. The checksums are the sha256 of
# the .deb that Microsoft's update API reports (field "sha256hash"):
#   https://update.code.visualstudio.com/api/versions/<version>/linux-deb-x64/stable
#   https://update.code.visualstudio.com/api/versions/<version>/linux-deb-arm64/stable
#
# Any other release has no pinned checksum, so the build asks that same API for
# it. That still catches a corrupted or truncated download, but it trusts
# Microsoft's endpoint for the expected value rather than a recorded one.
ARG CODE_VERSION=1.150.0
ARG CODE_SHA256_VERSION=1.150.0
ARG CODE_SHA256_AMD64=62f0f3444fd6da00b5cbb5112e35c32d974913be7d19aa9c3b42eafc20dd706e
ARG CODE_SHA256_ARM64=1993b01db5776d0bdfa79244ff74debd0328fa37ce0f99260bc58532a74825a3

USER root

# VS Code is an Electron app: its .deb pulls GTK, NSS and friends, and a session
# bus is needed to run it (dbus-x11 brings dbus-run-session). The release .deb
# is downloaded, checked against the pinned sha256 and installed with apt, so
# its dependencies are resolved from the distribution. The Microsoft apt
# repository is not used: the package would register it on the sandbox, and
# apt would then reach packages.microsoft.com at every `apt-get update`.
# ca-certificates and curl are already on the template; they are named so the
# build does not depend on that either.
RUN <<'EOF'
set -eu
dpkg-query -W -f='${Package}:${Architecture}\n' | sort > /tmp/pkgs.before
touch /tmp/install.marker
apt-get update
apt-get install -y --no-install-recommends \
    ca-certificates curl dbus-x11 fonts-dejavu-core xdg-utils
case "${TARGETARCH:-$(dpkg --print-architecture)}" in
  amd64) code_arch=x64;   code_sha256="$CODE_SHA256_AMD64" ;;
  arm64) code_arch=arm64; code_sha256="$CODE_SHA256_ARM64" ;;
  *) echo "vscode: unsupported architecture" >&2; exit 1 ;;
esac
if [ "$CODE_VERSION" != "$CODE_SHA256_VERSION" ]; then
  echo "vscode: $CODE_VERSION has no pinned checksum; reading it from the update API" >&2
  code_sha256=$(curl -fsSL --retry 5 --retry-all-errors \
    "https://update.code.visualstudio.com/api/versions/${CODE_VERSION}/linux-deb-${code_arch}/stable" \
    | sed -n 's/.*"sha256hash":"\([0-9a-f]\{64\}\)".*/\1/p')
  if [ -z "$code_sha256" ]; then
    echo "vscode: no checksum for release $CODE_VERSION (${code_arch})" >&2
    exit 1
  fi
fi
tmp=$(mktemp -d)
curl -fsSL --retry 5 --retry-all-errors -o "$tmp/code.deb" \
  "https://update.code.visualstudio.com/${CODE_VERSION}/linux-deb-${code_arch}/stable"
echo "${code_sha256}  $tmp/code.deb" | sha256sum -c -
apt-get install -y --no-install-recommends "$tmp/code.deb"
rm -rf "$tmp"
dpkg-query -W -f='${Package}:${Architecture}\n' | sort > /tmp/pkgs.after
comm -13 /tmp/pkgs.before /tmp/pkgs.after > /tmp/pkgs.new
apt-get clean
rm -rf /var/lib/apt/lists/*
echo "new packages: $(wc -l < /tmp/pkgs.new)"
EOF

# The files of every new package, as paths relative to /, copied with tar so
# modes, symlinks and ownership survive.
#
# Two sets are carried:
#  - what dpkg says the new packages own (`dpkg -L`), minus man pages, info
#    pages, lintian overrides and package docs (copyright files stay): some of
#    their symlinks point at files of packages the overlay does not carry, and
#    an overlay must not ship a symlink it does not resolve;
#  - what the packages' install scripts generated and dpkg does not list: the
#    compiled GSettings schemas, the gdk-pixbuf and GTK input-method caches,
#    the icon theme caches, the D-Bus machine id and the fontconfig cache.
#    GTK aborts or exits without them. They are found as the files changed in
#    those places since the install started.
#
# Directories are dropped (extraction recreates what it needs). /bin, /sbin,
# /lib and /lib64 are symlinks into /usr on this base, and an overlay that
# carried a real one would replace that symlink on the composed image, so paths
# under them are rewritten to /usr and the build fails if any of the four
# ends up in the overlay. The loop uses shell builtins only: a process per
# file is slow enough to matter when the arm64 image is built under emulation.
RUN <<'EOF'
set -eu
mkdir -p /out
{
  while IFS= read -r pkg; do
    dpkg -L "$pkg"
  done < /tmp/pkgs.new
  find /usr/lib /usr/share/glib-2.0 /usr/share/icons /var/lib/dbus /var/cache/fontconfig \
    \( -type f -o -type l \) -cnewer /tmp/install.marker 2>/dev/null || true
} | sed -E 's#^/(bin|sbin|lib|lib64)/#/usr/\1/#' | while IFS= read -r p; do
  case "$p" in /*) ;; *) continue ;; esac
  if [ -d "$p" ] && [ ! -L "$p" ]; then continue; fi
  if [ ! -e "$p" ] && [ ! -L "$p" ]; then continue; fi
  printf '%s\n' "$p"
done | sed 's#^/##' | sort -u \
  | awk '!/^usr\/share\/(man|info|lintian)\// && (!/^usr\/share\/doc\// || /\/copyright$/)' \
  > /tmp/pkgs.files
tar -C / -cf - --no-recursion -T /tmp/pkgs.files | tar -C /out -xf -
echo "files in the overlay: $(wc -l < /tmp/pkgs.files)"
for d in bin sbin lib lib64; do
  if [ -e "/out/$d" ] || [ -L "/out/$d" ]; then
    echo "vscode: the overlay would carry /$d, which is a symlink on the base" >&2
    exit 1
  fi
done
# The editor itself must be in the overlay, or there is nothing to launch.
test -x /out/usr/share/code/code
EOF

# The launcher: checks the display socket, drops into the agent user's home and
# starts VS Code on the workspace. It lives in /usr/local/bin, so it is on every
# user's PATH ahead of the package's own /usr/bin/code, and the overlay carries
# no part of /home.
COPY --chmod=0755 files/usr/local/bin/code /out/usr/local/bin/code

# Build-time gate: every shared library the app asks for must resolve, and the
# session bus launcher must exist. This runs in the stage that installed them,
# so it proves the install is complete; that the overlay carries them all is
# checked by composing it onto a base.
RUN <<'EOF'
set -eu
missing=$(ldd /out/usr/share/code/code 2>&1 | grep 'not found' || true)
if [ -n "$missing" ]; then
  echo "vscode: unresolved libraries:" >&2
  echo "$missing" >&2
  exit 1
fi
command -v dbus-run-session >/dev/null
EOF

FROM scratch
COPY --from=build /out /
