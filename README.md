# notion-desktop-nix

[![build](https://github.com/AndrewFarber/notion-desktop-nix/actions/workflows/build.yml/badge.svg)](https://github.com/AndrewFarber/notion-desktop-nix/actions/workflows/build.yml)

Nix flake that packages Notion Desktop for Linux from Notion's own signed
Flatpak repository at <https://app.linux-packages.notion.com/>. The app is
fetched directly from Notion at build time. This repo contains no
redistributed binaries.

Supports `x86_64-linux` and `aarch64-linux`. The package is unfree.

> [!NOTE]
> This is an unofficial community packaging, not affiliated with or endorsed
> by Notion. Notion has not announced this Linux build either: its help center
> still lists only Mac and Windows. The repository is on `notion.com`, and
> every commit is signed by `Notion Desktop Linux
> <desktop-linux@makenotion.com>` (key `1BF8637650053829`).

## Try it

```sh
nix run github:AndrewFarber/notion-desktop-nix
```

## Use in a NixOS / Home Manager flake

```nix
inputs.notion-desktop.url = "github:AndrewFarber/notion-desktop-nix";

# then either
home.packages = [ inputs.notion-desktop.packages.${pkgs.stdenv.hostPlatform.system}.default ];
# or
nixpkgs.overlays = [ inputs.notion-desktop.overlays.default ];  # -> pkgs.notion-desktop
```

The overlay requires `notion-desktop` to be allowed as unfree, for example
with `nixpkgs.config.allowUnfree = true`.

This flake pins nixpkgs with [tack](https://github.com/manic-systems/tack)
(`.tack/`), not as a flake input, so `inputs.nixpkgs.follows` has no effect.
Nix only warns about it. `packages` is built against this repo's pinned
nixpkgs. To build against your own nixpkgs, use the overlay. Downstream tack
projects can override the pin through `tackOverrides`: the flake is
recomposable.

Extra Chromium flags:
`pkgs.notion-desktop.override { commandLineArgs = "--some-flag"; }`.

## Wayland

Set `NIXOS_OZONE_WL=1` (e.g. `environment.sessionVariables`) to pass the
native Wayland flags, as with other nixpkgs Electron apps. The wrapper also
sets `CHROME_DESKTOP`, so the Wayland app id matches the installed
`com.notion.app.desktop.notion.desktop` file and its icons.

## How it works

Notion only publishes the app as a Flatpak in an OSTree repository. There is
no `.deb`, tarball or bundle to download.

1. [`fetch-ostree.nix`](fetch-ostree.nix) is a fixed-output fetcher. It pulls
   one pinned OSTree commit by checksum, checks its signature against
   [`keys/notion.gpg`](keys/notion.gpg) (the build fails on anything other
   than a good signature), and checks out the tree. The result is pinned again
   by the Nix hash in [`sources.json`](sources.json).
2. [`package.nix`](package.nix) takes the Electron app out of the Flatpak
   (`/app/lib/com.notion.app.desktop.notion`) and patches it with
   `autoPatchelfHook` against nixpkgs libraries. It drops the Flatpak-only
   parts (zypak, the bundled NSS/GConf copies) and installs Notion's desktop
   file and icons.

## Updates

`.github/workflows/update.yml` runs daily:

1. `.github/update-sources.sh` verifies the repo's signed summary and each
   architecture's signed commit against the pinned key. It reads the version
   from the commit message and computes the Nix hash of the checked-out tree.
   It refuses a version older than the one already pinned, a different commit
   that isn't newer than the pinned one (a replayed old release with the same
   version), and architectures that disagree on the version.
2. If anything changed, both architectures are built (`build.yml`).
3. Only if both builds pass, the new `sources.json` is committed to `main`.
   If `main` moved while the run was building, the commit is skipped (that
   combination was never built), and the next run starts over. The workflow
   only runs from `main`.

`.github/workflows/update-lock.yml` does the same weekly with `tack update`
for `.tack/pins.lock.json`, so the nixpkgs libraries the app links against
get security fixes.

To update locally instead: `just update` (Notion) or `just update-pins`
(nixpkgs), then `just build`.

The workflows run with read-only tokens. Only the final commit jobs get
`contents: write`, and every action is pinned to a commit SHA (Dependabot
proposes bumps). Those commit jobs push straight to `main`, so branch
protection on `main` must allow `github-actions[bot]` to push.

## Development

```sh
git clone https://github.com/AndrewFarber/notion-desktop-nix
cd notion-desktop-nix
direnv allow   # or: nix develop
```

The dev shell provides `just`, `tack`, the lint tools, and `ostree`/`gpg`/`jq`
for the update script. The repo ships an `.envrc` (`use flake`), so with
[direnv](https://direnv.net) and nix-direnv the shell loads automatically on
`cd`. Without direnv, enter it with `nix develop` or prefix commands with
`nix develop -c` (e.g. `nix develop -c just update`).

`just` lists the recipes: `lint`, `fmt`, `check`, `build`, `run`, `update`,
`update-pins`.

`.tack/default.nix` is tack's generated resolver; refresh it with
`tack init --resolver` rather than editing it.

The arm64 job uses GitHub's `ubuntu-24.04-arm` runner. If that isn't available
for your repo, drop it from the matrix in `build.yml`.

## Known limitations

- **Old pins may stop building from source.** Notion's repo publishes only
  the latest commit per architecture, with no history, so it may not keep
  the objects of older commits. If an old pin's objects are gone, building it
  from scratch fails. Copies already in your Nix store or a binary cache keep
  working. The daily update moves `main` forward.
- **Meeting Notes browser-extension bridge.** Notion puts this socket at
  `../../../data` relative to its config dir, which only makes sense inside
  Flatpak's `~/.var/app/<id>/` layout. Outside Flatpak that resolves to
  `~/data`, so this one feature fails unless that directory exists.
- `chrome-sandbox` is removed (it can't be setuid in the Nix store). Chromium
  uses the unprivileged user-namespace sandbox instead, so the app won't start
  with `security.allowUserNamespaces = false` (e.g. some hardened profiles).
- In-app auto-update doesn't apply: Notion's updater only runs inside Flatpak
  (`FLATPAK_ID`). Update via this flake.
- If Notion rotates the signing key, or extends its expiry, replace
  `keys/notion.gpg` after checking the fingerprint. The current key
  (`7B67 273D AE05 2050 8D6B 8B0E 1BF8 6376 5005 3829`) expires on
  2028-08-30. After that date, fetching an existing pin from scratch may fail
  the signature check until the key file is refreshed.

## License

The packaging code in this repository (Nix expressions, scripts and
workflows) is released under the [MIT License](LICENSE). It does not cover
Notion Desktop itself, which is proprietary software owned by Notion Labs,
Inc. and downloaded from Notion at build time under
[Notion's terms](https://www.notion.com/terms).
