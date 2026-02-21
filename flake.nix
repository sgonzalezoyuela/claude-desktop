{
  description = "Claude Desktop for NixOS (via aaddrick's pre-built deb package)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachSystem [ "x86_64-linux" "aarch64-linux" ] (system:
      let
        pkgs = import nixpkgs {
          inherit system;
          config.allowUnfree = true;
        };

        # ─── Version config ──────────────────────────────────────────
        # Update these when a new release drops. Check:
        #   https://github.com/aaddrick/claude-desktop-debian/releases
        wrapperVersion = "1.3.12";
        claudeVersion  = "1.1.3830";
        version = "${wrapperVersion}+claude${claudeVersion}";

        arch = if system == "x86_64-linux" then "amd64" else "arm64";

        debName = "claude-desktop_${claudeVersion}-${wrapperVersion}_${arch}.deb";

        src = pkgs.fetchurl {
          url = "https://github.com/aaddrick/claude-desktop-debian/releases/download/v${version}/${debName}";
          # ┌──────────────────────────────────────────────────────────┐
          # │ IMPORTANT: Replace this hash after your first build.    │
          # │ Run:  nix build .# 2>&1 | grep 'got:'                  │
          # │ Then paste the sha256-... value here.                   │
          # └──────────────────────────────────────────────────────────┘
          hash = "sha256-ub3UZ/Wbdhb2LDsSgTXV3zxQ1kqPPtoYzZRnfvjhgzw=";
        };

        # ─── Unwrapped: extract deb contents ─────────────────────────
        claude-desktop-unwrapped = pkgs.stdenv.mkDerivation {
          pname = "claude-desktop-unwrapped";
          inherit version src;

          nativeBuildInputs = [ pkgs.dpkg ];

          dontConfigure = true;
          dontBuild = true;

          unpackPhase = ''
            dpkg-deb -x $src .
          '';

          installPhase = ''
            runHook preInstall

            mkdir -p $out

            # The deb puts the electron app + app.asar under /usr/lib/claude-desktop
            if [ -d usr/lib/claude-desktop ]; then
              cp -r usr/lib/claude-desktop $out/lib
            fi

            # Launcher script
            if [ -f usr/bin/claude-desktop ]; then
              mkdir -p $out/bin
              cp usr/bin/claude-desktop $out/bin/
              chmod +x $out/bin/claude-desktop
            fi

            # Desktop entry & icons
            if [ -d usr/share ]; then
              cp -r usr/share $out/share
            fi

            runHook postInstall
          '';
        };

        # ─── FHS-wrapped: gives the Electron app a "normal" FS ──────
        claude-desktop = pkgs.buildFHSEnv {
          name = "claude-desktop";
          targetPkgs = pkgs: with pkgs; [
            # Electron / Chromium runtime dependencies
            alsa-lib
            at-spi2-atk
            at-spi2-core
            cairo
            cups
            dbus
            expat
            fontconfig
            freetype
            gdk-pixbuf
            glib
            gtk3
            libdrm
            libGL
            libnotify
            libpulseaudio
            libxkbcommon
            libgbm
            mesa
            nspr
            nss
            pango
            systemd
            vulkan-loader
            xdg-utils

            # X11
            libx11
            libxcomposite
            libxcursor
            libxdamage
            libxext
            libxfixes
            libxi
            libxrandr
            libxrender
            libxscrnsaver
            libxtst
            libxcb
            libxshmfence

            # Portal support – makes .portal definition files discoverable
            # inside the FHS sandbox so Electron can find the host's portal
            # service over D-Bus (needed for file-picker dialogs, etc.)
            xdg-desktop-portal
            xdg-desktop-portal-gtk

            # For MCP servers that call npx / uvx / docker
            bash
            coreutils
            nodejs
            python3
          ];

          # Ensure portal/Wayland env vars are set inside the FHS sandbox.
          # WAYLAND_DISPLAY, XDG_CURRENT_DESKTOP, and DBUS_SESSION_BUS_ADDRESS
          # are inherited automatically; these set sane defaults for the rest.
          profile = ''
            export NIXOS_XDG_OPEN_USE_PORTAL=1
            export ELECTRON_OZONE_PLATFORM_HINT=''${ELECTRON_OZONE_PLATFORM_HINT:-auto}
            export NIXOS_OZONE_WL=''${NIXOS_OZONE_WL:-1}
          '';

          # Place the unwrapped deb contents at /usr/lib/claude-desktop
          # inside the FHS sandbox so the upstream launcher script works as-is.
          # Note: $out/usr/lib is a symlink to /usr/lib64, so we target lib64 directly.
          extraBuildCommands = ''
            ln -s ${claude-desktop-unwrapped}/lib $out/usr/lib64/claude-desktop
            ln -s ${claude-desktop-unwrapped}/bin/claude-desktop $out/usr/bin/claude-desktop
          '';

          # Use the upstream launcher which expects /usr/lib/claude-desktop
          runScript = "/usr/bin/claude-desktop";

          # Desktop integration
          extraInstallCommands = ''
            # Copy .desktop file and icons from the unwrapped derivation
            if [ -d "${claude-desktop-unwrapped}/share" ]; then
              cp -r ${claude-desktop-unwrapped}/share $out/share

              # Fix Exec= path in desktop entry
              if [ -f $out/share/applications/claude-desktop.desktop ]; then
                substituteInPlace $out/share/applications/claude-desktop.desktop \
                  --replace-quiet "Exec=claude-desktop" "Exec=$out/bin/claude-desktop" \
                  --replace-quiet "Exec=/usr/bin/claude-desktop" "Exec=$out/bin/claude-desktop"
              fi
            fi
          '';

          meta = with pkgs.lib; {
            description = "Claude Desktop – Anthropic's AI assistant (unofficial Linux build from deb)";
            homepage = "https://github.com/aaddrick/claude-desktop-debian";
            license = licenses.unfree;
            platforms = [ "x86_64-linux" "aarch64-linux" ];
            mainProgram = "claude-desktop";
          };
        };

      in
      {
        packages = {
          inherit claude-desktop claude-desktop-unwrapped;
          default = claude-desktop;
        };

        apps.default = {
          type = "app";
          program = "${claude-desktop}/bin/claude-desktop";
        };

        # Convenience overlay for use in NixOS configs
        overlays.default = final: prev: {
          claude-desktop = claude-desktop;
        };
      }
    );
}
