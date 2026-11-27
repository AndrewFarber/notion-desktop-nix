# Fixed-output fetcher for a single, pinned OSTree commit.
#
# The commit is pulled by its checksum (content-addressed by OSTree itself) and
# its GPG signature is verified against the supplied public key before the tree
# is checked out. The resulting directory is then pinned again by Nix's own
# `hash`, so the build is reproducible as long as the commit's objects remain
# available on the remote.
{
  lib,
  stdenvNoCC,
  ostree,
  gnupg,
  cacert,
}:

{
  url,
  commit,
  gpgKey,
  hash,
  name ? "ostree-${builtins.substring 0 12 commit}",
}:

assert lib.assertMsg (
  builtins.match "[0-9a-f]{64}" commit != null
) "fetchOstree: `commit` must be a full 64-character OSTree checksum";

stdenvNoCC.mkDerivation {
  inherit name;

  nativeBuildInputs = [
    ostree
    gnupg
    # Its setup hook sets NIX_SSL_CERT_FILE, which ostree's libcurl uses.
    cacert
  ];

  outputHashMode = "recursive";
  outputHashAlgo = if hash == "" then "sha256" else null;
  outputHash = hash;

  impureEnvVars = lib.fetchers.proxyImpureEnvVars;

  buildCommand = ''
    export HOME="$TMPDIR"

    ostree init --repo=repo --mode=bare-user-only
    ostree remote add --repo=repo \
      --gpg-import=${gpgKey} \
      --set=gpg-verify=true \
      origin ${lib.escapeShellArg url}

    # Pull exactly this commit; the signature is verified by libostree.
    ostree pull --repo=repo origin ${commit}

    # Belt and braces: fail loudly if the commit is not validly signed.
    ostree show --repo=repo --gpg-verify-remote=origin ${commit} | tee show.txt
    grep -Eq '^[[:space:]]*Good signature' show.txt

    ostree checkout --repo=repo -U ${commit} "$out"
  '';
}
