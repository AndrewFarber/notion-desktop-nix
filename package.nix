{
  lib,
  stdenv,
  callPackage,
  autoPatchelfHook,
  makeShellWrapper,
  wrapGAppsHook3,
  addDriverRunpath,

  alsa-lib,
  at-spi2-atk,
  at-spi2-core,
  cairo,
  cups,
  dbus,
  expat,
  glib,
  gtk3,
  libdrm,
  libgbm,
  libGL,
  libnotify,
  libappindicator-gtk3,
  libpulseaudio,
  libsecret,
  libxkbcommon,
  nspr,
  nss,
  pango,
  pipewire,
  systemd,
  vulkan-loader,
  xdg-utils,
  libx11,
  libxcomposite,
  libxdamage,
  libxext,
  libxfixes,
  libxrandr,
  libxcb,
  libxshmfence,
  libxkbfile,

  commandLineArgs ? "",
}:

let
  sources = lib.importJSON ./sources.json;
  inherit (platform) version;

  # Unlisted systems fall back to an arbitrary entry so `name`, `version` and
  # `meta` still evaluate; `meta.platforms` then rejects the package with
  # Nix's usual unsupported-platform error instead of a hard `throw`.
  platform = sources.${stdenv.hostPlatform.system} or sources.x86_64-linux;

  appId = "com.notion.app.desktop.notion";

  fetchOstree = callPackage ./fetch-ostree.nix { };

  # The application tree of Notion's official Flatpak, straight from Notion's
  # signed OSTree repository (https://app.linux-packages.notion.com/).
  flatpak = fetchOstree {
    name = "notion-desktop-flatpak-${version}-${platform.arch}";
    url = "https://app.linux-packages.notion.com/";
    inherit (platform) commit hash;
    gpgKey = ./keys/notion.gpg;
  };

  # Libraries that are dlopen()ed at runtime rather than linked.
  runtimeLibs = [
    libGL
    libnotify
    libappindicator-gtk3
    libpulseaudio
    libsecret
    pipewire
    systemd
    vulkan-loader
  ];
in
stdenv.mkDerivation {
  pname = "notion-desktop";
  inherit version;

  src = flatpak;

  nativeBuildInputs = [
    autoPatchelfHook
    makeShellWrapper
    wrapGAppsHook3
  ];

  buildInputs = [
    alsa-lib
    at-spi2-atk
    at-spi2-core
    cairo
    cups
    dbus
    expat
    glib
    gtk3
    libdrm
    libgbm
    libxkbcommon
    nspr
    nss
    pango
    pipewire
    systemd
    stdenv.cc.cc.lib
    libx11
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxrandr
    libxcb
    libxshmfence
    libxkbfile
  ];

  runtimeDependencies = runtimeLibs;

  dontConfigure = true;
  dontBuild = true;
  dontWrapGApps = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/bin $out/share/notion-desktop
    cp -r files/lib/${appId}/. $out/share/notion-desktop/

    # The setuid sandbox helper cannot be setuid in the Nix store; Chromium
    # falls back to its user-namespace sandbox instead.
    rm -f $out/share/notion-desktop/chrome-sandbox

    # Desktop integration exported by the Flatpak.
    cp -r export/share/icons $out/share/
    install -Dm644 export/share/applications/${appId}.desktop \
      $out/share/applications/${appId}.desktop
    # StartupWMClass is the X11 WM_CLASS ("Notion"); on Wayland the app id
    # comes from CHROME_DESKTOP (set in the wrapper) and matches the file name.
    substituteInPlace $out/share/applications/${appId}.desktop \
      --replace-fail 'Exec=electron-wrapper %u' 'Exec=notion-desktop %u' \
      --replace-fail 'Icon=${appId}' $'Icon=${appId}\nStartupWMClass=Notion'

    # Notion itself is unfree (meta.license); these are the licenses of the
    # bundled Electron and Chromium.
    install -Dm644 files/lib/${appId}/LICENSE \
      $out/share/licenses/notion-desktop/electron-LICENSE
    install -Dm644 files/lib/${appId}/LICENSES.chromium.html \
      $out/share/licenses/notion-desktop/LICENSES.chromium.html

    runHook postInstall
  '';

  postFixup = ''
    makeShellWrapper $out/share/notion-desktop/Notion $out/bin/notion-desktop \
      "''${gappsWrapperArgs[@]}" \
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath runtimeLibs}:${addDriverRunpath.driverLink}/lib \
      --suffix PATH : ${lib.makeBinPath [ xdg-utils ]} \
      --set-default CHROME_DESKTOP ${appId}.desktop \
      --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations --enable-wayland-ime=true}}" \
      --add-flags ${lib.escapeShellArg commandLineArgs}
  '';

  # No `updateScript`: the update script needs this repo's checkout (keys/,
  # sources.json, the flake), so it runs via `just update` or update.yml.
  passthru = {
    inherit flatpak;
  };

  meta = {
    description = "Notion Desktop, from Notion's official Linux Flatpak repository";
    homepage = "https://app.linux-packages.notion.com/";
    downloadPage = "https://app.linux-packages.notion.com/";
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    mainProgram = "notion-desktop";
  };
}
