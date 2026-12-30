# Shared build for the device-usage watcher (usage-notify.c).
#
# One small C binary, two modes: "--mic" (PipeWire registry/node events)
# and "--camera" (inotify on /dev/video*). Both block in the kernel when
# idle instead of polling once a second, so an idle watcher costs no CPU
# and never wakes up. notify-send is spawned only to deliver an actual
# notification; its absolute store path is baked in so the systemd user
# services do not depend on PATH.
{ pkgs }:
pkgs.stdenv.mkDerivation {
  pname = "device-usage-notify";
  version = "1.0";
  src = ./usage-notify.c;
  dontUnpack = true;

  nativeBuildInputs = [ pkgs.pkg-config ];
  buildInputs = [
    pkgs.pipewire
    pkgs.pipewire.dev
  ];

  buildPhase = ''
    runHook preBuild
    $CC -O2 -std=c11 -Wall -Wextra \
      -DNOTIFY_SEND_PATH="\"${pkgs.lib.getExe pkgs.libnotify}\"" \
      $(pkg-config --cflags libpipewire-0.3) \
      -o device-usage-notify "$src" \
      $(pkg-config --libs libpipewire-0.3)
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 device-usage-notify $out/bin/device-usage-notify
    runHook postInstall
  '';

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    # Smoke tests only: --bar-status reads state files (absent in the
    # build sandbox, so empty output) and bad usage exits 2. The --mic
    # and --camera loops need a live session and are not exercised here.
    test -z "$(XDG_RUNTIME_DIR="$TMPDIR" $out/bin/device-usage-notify --bar-status)"
    if $out/bin/device-usage-notify --bogus 2>/dev/null; then
      echo "expected exit 2 for bad usage" >&2
      exit 1
    fi
    runHook postCheck
  '';

  meta = {
    description = "Event-driven microphone/camera usage notifications and bar indicator";
    mainProgram = "device-usage-notify";
  };
}
