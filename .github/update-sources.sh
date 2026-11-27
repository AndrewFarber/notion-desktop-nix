#!/usr/bin/env bash
# Rewrite sources.json from Notion's signed Flatpak (OSTree) repository.
# Trust chain: pinned key -> signed repo summary (ref -> commit) -> signed
# commit -> Nix NAR hash of the checked-out tree (via fetch-ostree.nix).
# Also refuses version downgrades, commits not newer than the pinned one, and
# architectures that disagree on the version.
# Needs: ostree, gpg, jq, nix, GNU sed and sort.
set -euo pipefail

# Work from the repo root whatever the caller's cwd: the paths below
# (keys/, sources.json, fetch-ostree.nix, the flake) are relative to it.
cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.."

remote_url=https://app.linux-packages.notion.com/
app_id=com.notion.app.desktop.notion
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GNUPGHOME="$work/gnupg"
mkdir -m 700 "$GNUPGHOME"

die() {
  echo "update-sources: $*" >&2
  exit 1
}

repo=$work/repo
ostree init --repo="$repo" --mode=bare-user-only
ostree remote add --repo="$repo" \
  --gpg-import=keys/notion.gpg \
  --set=gpg-verify=true \
  --set=gpg-verify-summary=true \
  origin "$remote_url"

nar_hash() { # commit
  # The fetcher is platform independent, so both architectures are hashed
  # here. A wrong hash is what Nix prints as "got:"; anything else is fatal.
  local out
  out=$(nix build --impure --no-link --expr "
    let
      inherit ((builtins.getFlake (toString ./.)).inputs) nixpkgs;
      pkgs = nixpkgs.legacyPackages.\${builtins.currentSystem};
    in
    (pkgs.callPackage ./fetch-ostree.nix { }) {
      url = \"$remote_url\";
      commit = \"$1\";
      hash = \"\";
      gpgKey = ./keys/notion.gpg;
    }" 2>&1 || true)
  sed -nE 's/^ *got: *(sha256-[A-Za-z0-9+\/=]+)$/\1/p' <<<"$out" | head -1 | grep . ||
    die "could not compute the hash of $1: $out"
}

entry() { # nix-system ostree-arch
  local ref=app/$app_id/$2/stable commit version timestamp current newest hash
  local pinned_commit pinned_timestamp

  # Verifies the summary signature, then the commit signature.
  ostree pull --repo="$repo" --commit-metadata-only origin "$ref" >&2
  commit=$(ostree rev-parse --repo="$repo" "origin:$ref")
  [[ "$commit" =~ ^[0-9a-f]{64}$ ]] || die "bad commit id for $ref: $commit"

  # The subject reads "Re-export of dist/linux-<arch>/Notion-[arm64-]<v>.flatpak".
  version=$(ostree log --repo="$repo" "$commit" |
    sed -nE 's/.*Notion-(arm64-)?([0-9]+(\.[0-9]+)+)\.flatpak.*/\2/p' | head -1)
  [[ -n "$version" ]] || die "no version in the commit message of $ref"

  # Commit time from the signed commit object (seconds since the epoch).
  timestamp=$(ostree show --repo="$repo" "$commit" |
    sed -nE 's/^Date: +//p' | head -1 | xargs -I{} date -ud {} +%s)
  [[ "$timestamp" =~ ^[0-9]+$ ]] || die "no commit date for $ref"

  current=$(jq -r --arg sys "$1" '.[$sys].version // empty' sources.json)
  if [[ -n "$current" ]]; then
    newest=$(printf '%s\n%s\n' "$current" "$version" | sort -V | tail -1)
    [[ "$newest" == "$version" ]] || die "refusing downgrade on $1: $current -> $version"
  fi

  # The version check misses a replayed older commit with the same version
  # (signed summaries carry no expiry). A new commit must also be newer.
  pinned_commit=$(jq -r --arg sys "$1" '.[$sys].commit // empty' sources.json)
  pinned_timestamp=$(jq -r --arg sys "$1" '.[$sys].timestamp // empty' sources.json)
  if [[ -n "$pinned_timestamp" && "$commit" != "$pinned_commit" ]]; then
    ((timestamp > pinned_timestamp)) ||
      die "refusing older commit on $1: $commit ($timestamp) is not newer than $pinned_commit ($pinned_timestamp)"
  fi

  # Same commit as already pinned: keep its hash rather than re-fetching.
  hash=$(jq -r --arg sys "$1" --arg commit "$commit" \
    'if .[$sys].commit == $commit then .[$sys].hash // empty else empty end' sources.json)
  [[ -n "$hash" ]] || hash=$(nar_hash "$commit")

  jq -n --arg sys "$1" --arg version "$version" --arg arch "$2" \
    --arg commit "$commit" --arg hash "$hash" --argjson timestamp "$timestamp" \
    '{($sys): {$version, $arch, $commit, $timestamp, $hash}}'
}

# Build into the work dir: entry() reads the current sources.json, and a
# failure must leave it untouched.
{
  entry x86_64-linux x86_64
  entry aarch64-linux aarch64
} | jq -s --sort-keys 'add' >"$work/sources.json"

[[ $(jq '[.[].version] | unique | length' "$work/sources.json") == 1 ]] ||
  die "architectures disagree on the version: $(jq -c 'map_values(.version)' "$work/sources.json")"

mv "$work/sources.json" sources.json
