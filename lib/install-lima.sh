# shellcheck shell=bash
# Installs Lima from its signed release archive, with a checksum check.
# Homebrew has no bottle for every macOS/processor pairing, so this does not use it.

LIMA_API="${TRACKSTAR_LIMA_API:-https://api.github.com/repos/lima-vm/lima/releases/latest}"

lima_asset_arch() {
  case "$(host_arch)" in x86_64) printf 'x86_64\n' ;; aarch64) printf 'arm64\n' ;; esac
}

lima_install() {
  local dest="$TS_LIMA_DIR" tmp tag asset base sums version
  tag="$(curl -fsSL -m 30 "$LIMA_API" | jq -r .tag_name)" || die "could not look up the latest Lima release"
  case "$tag" in v[0-9]*) ;; *) die "unexpected Lima release tag: '$tag'" ;; esac
  version="${tag#v}"
  asset="lima-${version}-Darwin-$(lima_asset_arch).tar.gz"
  base="https://github.com/lima-vm/lima/releases/download/$tag"
  tmp="$(mktemp -d)"
  info "Downloading Lima $version..."
  (cd "$tmp" && curl -fsSLO "$base/$asset" && curl -fsSLO "$base/SHA256SUMS") || die "download failed"
  sums="$(grep " $asset\$" "$tmp/SHA256SUMS")" || die "no checksum listed for $asset"
  (cd "$tmp" && printf '%s\n' "$sums" | shasum -a 256 -c - >/dev/null) || die "checksum mismatch for $asset; not installing"
  rm -rf "$dest"
  mkdir -p "$dest"
  tar -xzf "$tmp/$asset" -C "$dest"
  rm -rf "$tmp"
  info "Lima $version installed in $dest (checksum verified)."
}
