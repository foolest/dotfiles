# Mango window manager: keybinds, window rules and appearance. Owns the tools
# its binds launch and Flameshot's tray/colour fix.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  # Save then copy with wl-copy so Flameshot stays one-shot: no D-Bus daemon
  # and no resident tray icon. A script because Mango caps values at 255 bytes.
  screenshotRegion = pkgs.writeShellScript "mango-screenshot" ''
    dir="$HOME/Pictures/Screenshots"
    mkdir -p "$dir"
    file="$dir/$(date +%Y%m%d-%H%M%S).png"
    flameshot gui --path "$file" && [ -f "$file" ] \
      && ${pkgs.wl-clipboard}/bin/wl-copy -t image/png < "$file"
  '';

  # Shift+Print: full screen via grim, same save-then-copy flow.
  screenshotFull = pkgs.writeShellScript "mango-screenshot-full" ''
    dir="$HOME/Pictures/Screenshots"
    mkdir -p "$dir"
    file="$dir/$(date +%Y%m%d-%H%M%S).png"
    ${pkgs.grim}/bin/grim "$file" && [ -f "$file" ] \
      && ${pkgs.wl-clipboard}/bin/wl-copy -t image/png < "$file"
  '';

  # Mango wants 0xRRGGBBAA; Stylix palette values are bare RRGGBB.
  stylixColors = config.lib.stylix.colors;
  col = base: "0x${stylixColors.${base}}ff";

  # Waylock themed from Stylix: black idle, green accent while typing,
  # gruvbox red on failure. -fork-on-lock returns once locked so swayidle
  # can go on to suspend without racing the lock.
  lockScreen = pkgs.writeShellScript "waylock-lock" ''
    exec ${pkgs.waylock}/bin/waylock -fork-on-lock \
      -init-color 0x000000 \
      -input-color 0x${stylixColors.base0B} \
      -fail-color 0x${stylixColors.base08}
  '';

  # Turn the screen off, then back on at the next input. Mango never
  # re-enables an output slept via wlopm on input by itself; it only
  # notifies idle watchers, so a one-shot swayidle does the waking and
  # kills itself in its resume command. Running it again while the
  # watcher is armed just wakes the screen, unless called with `off`
  # (the Super+L lock path), which never wakes it.
  screenOff = pkgs.writeShellScript "mango-screen-off" ''
    force_off="''${1:-}"
    pidfile="''${XDG_RUNTIME_DIR:-/tmp}/mango-screen-off.pid"
    # The resume command runs in swayidle's own shell, so pass the pidfile
    # (with its /tmp fallback) through the environment instead of
    # hardcoding $XDG_RUNTIME_DIR again.
    export MANGO_SCREEN_OFF_PIDFILE="$pidfile"
    # The watcher holds an flock for its whole lifetime, so lock possession
    # is the armed state: a second invocation that cannot take the lock
    # knows a watcher is armed and toggles it off. (Two rapid invocations
    # used to interleave pidfile writes and leak a second watcher.)
    exec 9>"$pidfile.lock"
    if ! ${pkgs.util-linux}/bin/flock -n 9; then
      # A watcher is armed: with `off` its pending screen-off is exactly
      # the wanted end state, so leave it alone instead of toggling.
      [ "$force_off" = off ] && exit 0
      kill "$(cat "$pidfile" 2>/dev/null)" 2>/dev/null || true
      rm -f "$pidfile"
      ${pkgs.wlopm}/bin/wlopm --on '*' >/dev/null 2>&1 || true
      exit 0
    fi
    # Lock acquired: no watcher lives. Clear a stale pidfile if a previous
    # watcher died without cleaning up, then become the watcher; the
    # toggle form wakes the screen and exits in that case instead.
    if [ -f "$pidfile" ]; then
      kill "$(cat "$pidfile" 2>/dev/null)" 2>/dev/null || true
      rm -f "$pidfile"
      if [ "$force_off" != off ]; then
        ${pkgs.wlopm}/bin/wlopm --on '*' >/dev/null 2>&1 || true
        exit 0
      fi
    fi
    exec >/dev/null 2>&1
    ${pkgs.swayidle}/bin/swayidle -w \
      timeout 1 '${pkgs.wlopm}/bin/wlopm --off "*"' \
      resume '${pkgs.wlopm}/bin/wlopm --on "*"; kill "$(cat "$MANGO_SCREEN_OFF_PIDFILE" 2>/dev/null)" 2>/dev/null; true' &
    watcher=$!
    echo $watcher > "$pidfile.tmp.$$" && mv "$pidfile.tmp.$$" "$pidfile"
    wait $watcher
    rm -f "$pidfile"
  '';

  # Super+L: lock, then turn the screen off with the watcher above.
  # waylock -fork-on-lock returns once the lock is held, so the screen-off
  # watcher can start afterwards; waking the screen still needs waylock.
  lockAndScreenOff = pkgs.writeShellScript "waylock-lock-screen-off" ''
    ${lockScreen}
    exec ${screenOff} off
  '';

  # Caffeine mode (service in caffeine.nix, script in
  # pkgs/caffeine-package.nix): toggled from the power menu below and
  # gating swayidle's suspend timeout further down.
  caffeine = import ../../pkgs/caffeine-package.nix { inherit pkgs; };

  # Airplane mode (script in pkgs/airplane-package.nix): toggled from the
  # power menu below and reported by mangobar's custom/airplane module.
  airplane = import ../../pkgs/airplane-package.nix { inherit pkgs; };

  # Battery limit (script in pkgs/battery-limit-package.nix): Acer health
  # mode (~80% cap) toggled from the power menu below; the write itself
  # goes through a pkexec root helper (badged prompts for the password).
  batteryLimit = import ../../pkgs/battery-limit-package.nix { inherit pkgs; };

  # One-off reminders (script in pkgs/reminder-package.nix): the
  # tofi UI on Super+Shift+J, beside Super+J's tasks editor.
  reminder = import ../../pkgs/reminder-package.nix { inherit pkgs; };

  # tofi power menu on Super+Shift+L.
  powerMenu = pkgs.writeShellScript "tofi-power" ''
    choice=$(printf '%s\n' shutdown restart lock 'turn off screen' logout caffeine airplane battery-limit \
      | ${pkgs.tofi}/bin/tofi --prompt-text 'power: ' --fuzzy-match true) || exit 0
    case "$choice" in
      shutdown) ${pkgs.systemd}/bin/systemctl poweroff ;;
      restart) ${pkgs.systemd}/bin/systemctl reboot ;;
      lock) exec ${lockScreen} ;;
      'turn off screen') exec ${screenOff} ;;
      logout) ${config.wayland.windowManager.mango.package}/bin/mmsg dispatch quit ;;
      caffeine) ${caffeine} toggle ;;
      airplane) ${airplane} toggle ;;
      battery-limit) ${batteryLimit} toggle ;;
    esac
  '';

  # tofi Wi-Fi picker on Super+N: saved/open networks connect directly,
  # others get a hidden tofi password prompt. One cached nmcli call
  # (--rescan no): a scanning list blocks for seconds, and NetworkManager
  # scans periodically anyway; a background rescan refreshes the cache
  # for the next open. Feedback is a single notification: "Connecting
  # to …" (its id captured with --print-id) is replaced in place by the
  # Connected/Could-not-connect outcome, including when a failed saved
  # profile falls through to the password prompt below.
  wifiMenu = pkgs.writeShellScript "tofi-wifi" ''
    nmcli="${pkgs.networkmanager}/bin/nmcli"
    tofi="${pkgs.tofi}/bin/tofi"
    notify_send="${pkgs.libnotify}/bin/notify-send"
    replace_id=""

    # Show (or refresh, in place) the Connecting popup and remember its
    # id for report(). The 30s expiry covers a join attempt, and clears
    # the popup on its own if this script dies mid-attempt.
    connecting() {
      local new_id=""
      if [ -n "$replace_id" ]; then
        new_id=$("$notify_send" --print-id --replace-id="$replace_id" \
          --app-name=Wi-Fi --expire-time=30000 \
          "Wi-Fi" "Connecting to $ssid…" 2>/dev/null) || new_id=""
      else
        new_id=$("$notify_send" --print-id --app-name=Wi-Fi \
          --expire-time=30000 "Wi-Fi" "Connecting to $ssid…" 2>/dev/null) \
          || new_id=""
      fi
      if [ -n "$new_id" ]; then
        replace_id="$new_id"
      fi
    }

    # $1 = body. Replace the Connecting popup with the outcome; send a
    # fresh notification if there is none (or it has already expired).
    report() {
      if [ -n "$replace_id" ] \
        && "$notify_send" --replace-id="$replace_id" --app-name=Wi-Fi \
             "Wi-Fi" "$1" >/dev/null 2>&1; then
        replace_id=""
        return 0
      fi
      replace_id=""
      "$notify_send" --app-name=Wi-Fi "Wi-Fi" "$1" >/dev/null 2>&1 || true
    }

    # -e no: SSIDs may contain the : separator, so security is the last
    # field, signal the one before it, and the SSID is everything between.
    full=$("$nmcli" -t -e no -f IN-USE,SSID,SIGNAL,SECURITY device wifi list --rescan no 2>/dev/null | awk -F: '
      {
        ssid = $2
        for (i = 3; i <= NF - 2; i++) ssid = ssid ":" $i
        if (ssid == "" || seen[ssid]++) next
        print ssid "\t" $(NF - 1) "%\t" $NF "\t" $1
      }')
    if [ -z "$full" ]; then
      report "No Wi-Fi networks found"
      exit 0
    fi
    ("$nmcli" device wifi rescan >/dev/null 2>&1 &)

    list=$(printf '%s\n' "$full" | cut -f1,2)
    choice=$(printf '%s\n' "$list" | "$tofi" --prompt-text 'wifi: ' --fuzzy-match true) || exit 0
    ssid=''${choice%%$'\t'*}
    [ -n "$ssid" ] || exit 0

    # tofi normalizes its input to NFD; map the chosen SSID back to the
    # original nmcli value so nmcli comparisons and connects use exact bytes.
    ssid=$(printf '%s\n' "$full" \
      | ${pkgs.perl}/bin/perl -CSDA -MUnicode::Normalize -e '
        my $want = shift;
        while (<STDIN>) {
          chomp;
          my ($ssid) = split /\t/;
          if (NFD($ssid) eq $want) { print $ssid; last }
        }
      ' "$ssid")
    [ -n "$ssid" ] || exit 0

    info=$(printf '%s\n' "$full" | awk -F'\t' -v want="$ssid" '
      $1 == want { print ($4 == "*" ? "true" : "false") "\t" $3; exit }')
    case "$info" in *$'\t'*) ;; *) exit 0 ;; esac
    active=''${info%%$'\t'*}
    security=''${info#*$'\t'}
    [ "$active" = false ] || exit 0

    if "$nmcli" -t -e no -f NAME connection show 2>/dev/null | grep -Fxq -- "$ssid"; then
      connecting
      if "$nmcli" connection up id "$ssid" >/dev/null 2>&1; then
        report "Connected to $ssid"
        exit 0
      fi
      # Fall through to a fresh password attempt (e.g. the AP password
      # changed); the Connecting popup stays up until that attempt --
      # or its cancellation below -- replaces it with the outcome.
    fi

    if [ -z "$security" ] || [ "$security" = "--" ]; then
      connecting
      if "$nmcli" device wifi connect "$ssid" >/dev/null 2>&1; then
        report "Connected to $ssid"
      else
        report "Could not connect to $ssid"
      fi
      exit 0
    fi

    password=$("$tofi" --prompt-text 'password: ' --hide-input true --require-match false </dev/null) \
      || { [ -n "$replace_id" ] && report "Could not connect to $ssid"; exit 0; }
    if [ -z "$password" ]; then
      [ -n "$replace_id" ] && report "Could not connect to $ssid"
      exit 0
    fi
    connecting
    if "$nmcli" device wifi connect "$ssid" password "$password" >/dev/null 2>&1; then
      report "Connected to $ssid"
    else
      report "Could not connect to $ssid"
    fi
  '';

  # tofi file picker on Super+O: fuzzy-search regular files under $HOME
  # (shown relative, so matching by filename or by path both work) and
  # open the choice with xdg-open, honouring the mimeApps defaults in
  # default.nix. fd skips hidden files and respects ignore files by
  # default; including hidden files would pull in millions of toolchain
  # and cache files (.local, .t3, .nix-defexpr), making tofi unusable.
  fileMenu = pkgs.writeShellScript "tofi-file" ''
    choice=$(
      cd "$HOME" && ${pkgs.fd}/bin/fd --type f --follow --exclude .git . \
        | ${pkgs.tofi}/bin/tofi --prompt-text 'file: ' --fuzzy-match true
    ) || exit 0
    [ -n "$choice" ] || exit 0
    path="$HOME/$choice"
    # tofi normalizes stdin to NFD for accent-insensitive matching, so
    # precomposed filenames come back decomposed; try their NFC form too.
    if [ ! -e "$path" ]; then
      nfc=$(printf '%s\n' "$choice" \
        | ${pkgs.perl}/bin/perl -CS -MUnicode::Normalize -pe '$_ = NFC($_)')
      if [ -n "$nfc" ] && [ -e "$HOME/$nfc" ]; then
        path="$HOME/$nfc"
      fi
    fi
    ${pkgs.xdg-utils}/bin/xdg-open "$path" \
      || ${pkgs.libnotify}/bin/notify-send 'file' "Could not open $choice"
  '';

  # tofi calculator on Super+C: free-text input evaluated by libqalculate's
  # qalc (which also handles units, e.g. "10 km to miles"); each result is
  # copied to the clipboard and shown in the next prompt, so another
  # expression can be calculated without reopening. Esc or an empty entry
  # closes. qalc rarely errors (it parses stray words as units), so only an
  # empty result reprompts; the input is passed as one qalc argument, never
  # shell-evaluated.
  calcMenu = pkgs.writeShellScript "tofi-calc" ''
    tofi="${pkgs.tofi}/bin/tofi"
    qalc="${pkgs.libqalculate}/bin/qalc"
    wl_copy="${pkgs.wl-clipboard}/bin/wl-copy"
    prompt='calc: '
    while true; do
      input=$("$tofi" --prompt-text "$prompt" --require-match false </dev/null) || exit 0
      [ -n "$input" ] || exit 0
      if ! result=$("$qalc" -t -- "$input" </dev/null 2>/dev/null) || [ -z "$result" ]; then
        prompt='error: '
        continue
      fi
      # qalc emits a Unicode minus; the clipboard wants ASCII.
      result=''${result//$'\u2212'/-}
      printf '%s' "$result" | "$wl_copy" || true
      prompt="= $result  calc: "
    done
  '';

  # Super+J: tasks.md in the XDG Documents dir (xdg.userDirs in
  # home/default.nix) in foot+nvim, seeded with a starter checkbox on
  # first use. Plain Markdown on disk and in-buffer (no render
  # plugin; toggle/stamp/sort Lua in nixvim.nix). The editor is
  # nixvim.build.package (the wrapped binary with plugins on the
  # runtimepath), not nixvim.package — that one is the unwrapped base
  # binary and fails with "module 'gruvbox' not found" at startup.
  tasksEditor = pkgs.writeShellScript "mango-tasks" ''
    file="${config.xdg.userDirs.documents}/tasks.md"
    mkdir -p "''${file%/*}"
    if [ ! -f "$file" ]; then
      printf '# Tasks\n\n- [ ] \n' > "$file"
    fi
    exec ${pkgs.foot}/bin/foot -e ${config.programs.nixvim.build.package}/bin/nvim "$file"
  '';

  # Super+D projector mirror toggle: Mango cannot clone an output, so
  # wl-mirror captures the built-in panel fullscreen on the first other
  # lit output. --fullscreen-output names that output but Mango ignores
  # it (fullscreen lands on the focused monitor), so the window is
  # moved by its unique --title with mmsg tagmon and focus returned to
  # the source. Toggling again kills wl-mirror, leaving the external
  # output at its kanshi extended layout. The pidfile is the toggle
  # state; a pid whose cmdline is not wl-mirror (mirror exited, e.g.
  # projector unplugged, pid since reused) is stale state, not a mirror.
  mirrorToggle = pkgs.writeShellScript "mango-mirror" ''
    wl_mirror="${pkgs.wl-mirror}/bin/wl-mirror"
    mmsg="${config.wayland.windowManager.mango.package}/bin/mmsg"
    wlr_randr="${pkgs.wlr-randr}/bin/wlr-randr"
    jq="${pkgs.jq}/bin/jq"
    head="${pkgs.coreutils}/bin/head"
    sleep="${pkgs.coreutils}/bin/sleep"
    grep="${pkgs.gnugrep}/bin/grep"
    notify_send="${pkgs.libnotify}/bin/notify-send"
    title="mango-mirror"
    runtime="''${XDG_RUNTIME_DIR:-/tmp}"
    pidfile="$runtime/mango-mirror.pid"

    is_mirror() {
      [ -n "''${1:-}" ] && [ -f "/proc/$1/cmdline" ] \
        && "$grep" -aq wl-mirror "/proc/$1/cmdline" 2>/dev/null
    }

    # Serialise toggles; wl-mirror must not inherit the lock fd (9>&-)
    # or it would hold the flock for as long as the mirror runs.
    exec 9>"$runtime/mango-mirror.lock"
    ${pkgs.util-linux}/bin/flock 9

    if [ -f "$pidfile" ]; then
      pid=$(cat "$pidfile")
      if is_mirror "$pid"; then
        kill "$pid" 2>/dev/null || true
        rm -f "$pidfile"
        "$notify_send" --app-name=Display "Projector mirror off" >/dev/null 2>&1 || true
        exit 0
      fi
      rm -f "$pidfile"
    fi

    enabled=$("$wlr_randr" --json 2>/dev/null | "$jq" -r '.[] | select(.enabled) | .name') || enabled=""
    source=""
    for name in $enabled; do
      case "$name" in
        eDP-* | LVDS-* | DSI-*) source="$name"; break ;;
      esac
    done
    [ -n "$source" ] || source=$(printf '%s\n' "$enabled" | "$head" -n 1)
    dest=""
    for name in $enabled; do
      if [ -n "$name" ] && [ "$name" != "$source" ]; then
        dest="$name"
        break
      fi
    done
    if [ -z "$dest" ]; then
      "$notify_send" --app-name=Display "No external display found" >/dev/null 2>&1 || true
      exit 0
    fi

    "$wl_mirror" --scaling fit --fullscreen-output "$dest" --fullscreen \
      --title "$title" "$source" >"$runtime/mango-mirror.log" 2>&1 </dev/null 9>&- &
    pid=$!
    printf '%s\n' "$pid" > "$pidfile"

    # Poll briefly for the mirror client to map, then move it to the
    # projector; on failure kill it, so the laptop screen is never
    # left showing its own fullscreen mirror (a feedback tunnel).
    id=""
    tries=0
    while [ "$tries" -lt 40 ]; do
      kill -0 "$pid" 2>/dev/null || break
      id=$("$mmsg" get all-clients 2>/dev/null \
        | "$jq" -r --arg title "$title" '.clients[]? | select(.title == $title) | .id' \
        | "$head" -n 1) || id=""
      [ -n "$id" ] && break
      tries=$((tries + 1))
      "$sleep" 0.1
    done
    if [ -z "$id" ]; then
      kill "$pid" 2>/dev/null || true
      rm -f "$pidfile"
      "$notify_send" --app-name=Display "Could not start projector mirror" >/dev/null 2>&1 || true
      exit 0
    fi
    "$mmsg" dispatch "tagmon,$dest" "client,$id" >/dev/null 2>&1 || true
    "$mmsg" dispatch "focusmon,$source" >/dev/null 2>&1 || true
    "$notify_send" --app-name=Display "Mirroring $source to $dest" >/dev/null 2>&1 || true
  '';

  # All keybinds: settings.bind is this list, and the Super+Shift+?
  # cheatsheet below is generated from it, so the two cannot drift.
  binds = [
    "SUPER,Return,spawn,foot"
    "SUPER,p,spawn_shell,tofi-drun --drun-launch=true"
    "SUPER,e,spawn,luciole"
    "SUPER,l,spawn,${lockAndScreenOff}"
    "SUPER+SHIFT,L,spawn,${powerMenu}"
    "SUPER,n,spawn,${wifiMenu}"
    "SUPER,o,spawn,${fileMenu}"
    "SUPER,c,spawn,${calcMenu}"
    "SUPER,j,spawn,${tasksEditor}"
    "SUPER+SHIFT,J,spawn,${reminder}/bin/remind"
    "SUPER,d,spawn,${mirrorToggle}"
    "SUPER,k,spawn,${pkgs.mako}/bin/makoctl dismiss"
    # Fallback if the screen-off watcher ever dies: toggles monitors
    # directly, input still reaches the compositor while asleep.
    "SUPER+SHIFT,o,sleep_toggle_monitor,.*"
    # bzmenu has no tofi launcher, so use its custom stdin mode.
    "SUPER,b,spawn_shell,bzmenu -l custom --launcher-command \"tofi --prompt-text '{hint}' --fuzzy-match true\""
    "SUPER+SHIFT,b,spawn_shell,foot -e bluetui"
    "SUPER,q,killclient"
    "SUPER,m,reload_config"
    "SUPER+SHIFT,M,quit"
    "SUPER,space,zoom"
    "SUPER,f,togglefloating"
    "SUPER+SHIFT,f,togglefullscreen"
    "SUPER,t,togglefloating"
    "SUPER,i,switch_layout"
    "SUPER+SHIFT,question,spawn_shell,mango-keybinds"

    "NONE,Print,spawn,${screenshotRegion}"
    "SHIFT,Print,spawn,${screenshotFull}"

    "SUPER,1,view,1"
    "SUPER,2,view,2"
    "SUPER,3,view,3"
    "SUPER,4,view,4"
    "SUPER,5,view,5"
    "SUPER,6,view,6"
    "SUPER,7,view,7"
    "SUPER,8,view,8"
    "SUPER,9,view,9"

    "SUPER+SHIFT,1,tag,1"
    "SUPER+SHIFT,2,tag,2"
    "SUPER+SHIFT,3,tag,3"
    "SUPER+SHIFT,4,tag,4"
    "SUPER+SHIFT,5,tag,5"
    "SUPER+SHIFT,6,tag,6"
    "SUPER+SHIFT,7,tag,7"
    "SUPER+SHIFT,8,tag,8"
    "SUPER+SHIFT,9,tag,9"

    "SUPER,Left,focusdir,left"
    "SUPER,Right,focusdir,right"
    "SUPER,Up,focusdir,up"
    "SUPER,Down,focusdir,down"

    "SUPER+SHIFT,Left,tagmon,left"
    "SUPER+SHIFT,Right,tagmon,right"
    "SUPER+SHIFT,Up,tagmon,up"
    "SUPER+SHIFT,Down,tagmon,down"

    "NONE,XF86MonBrightnessUp,spawn,brightnessctl set +5%"
    "NONE,XF86MonBrightnessDown,spawn,brightnessctl set 5%-"

    "NONE,XF86AudioRaiseVolume,spawn,wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+"
    "NONE,XF86AudioLowerVolume,spawn,wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"
    "NONE,XF86AudioMute,spawn,wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"
    "NONE,XF86AudioMicMute,spawn,wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"
  ];

  # Super+Shift+? cheatsheet: vertical tofi over a text rendering of
  # binds plus the mousebinds; the selection is ignored (Enter/Esc
  # just dismisses, as with the other menus). Sized for the full list,
  # unlike the horizontal one-line launchers. binds reaches this
  # script by name through home.packages: embedding its store path in
  # binds would make the script's own derivation self-referential.
  keybindHelp =
    let
      prettyMod =
        mod:
        ({
          SUPER = "Super";
          SHIFT = "Shift";
          CTRL = "Ctrl";
          ALT = "Alt";
        }).${mod} or mod;
      prettyKey =
        key:
        ({
          Return = "Enter";
          space = "Space";
          question = "?";
        }).${key} or key;
      # Spawn targets embed store paths, whose derivation context
      # splitString would propagate into every substring (and attrset
      # lookups on those then fail); discarding it leaves the text.
      combo =
        bind:
        let
          parts = lib.splitString "," (builtins.unsafeDiscardStringContext bind);
          mods = lib.filter (m: m != "NONE") (lib.splitString "+" (lib.elemAt parts 0));
          key = prettyKey (lib.elemAt parts 1);
        in
        if mods == [ ] then key else "${lib.concatMapStringsSep "+" prettyMod mods}+${key}";
      spawnLabel =
        target:
        let
          words = lib.splitString " " target;
          first = lib.elemAt words 0;
          # Store paths are "<32-char hash>-<name>"; drop the hash.
          stripHash =
            path:
            let
              parts = lib.splitString "-" (baseNameOf path);
            in
            if lib.length parts > 1 && lib.stringLength (lib.elemAt parts 0) == 32 then
              lib.concatStringsSep "-" (lib.drop 1 parts)
            else
              baseNameOf path;
        in
        if lib.hasSuffix "tofi-power" target then
          "Power menu"
        else if lib.hasSuffix "tofi-wifi" target then
          "Wi-Fi menu"
        else if lib.hasSuffix "tofi-file" target then
          "File picker"
        else if lib.hasSuffix "tofi-calc" target then
          "Calculator"
        else if lib.hasSuffix "mango-tasks" target then
          "Tasks"
        else if lib.hasSuffix "/bin/remind" target then
          "Reminder (tofi)"
        else if lib.hasSuffix "waylock-lock-screen-off" target then
          "Lock + screen off"
        else if lib.hasSuffix "mango-screenshot-full" target then
          "Screenshot (full screen)"
        else if lib.hasSuffix "mango-screenshot" target then
          "Screenshot (region)"
        else if lib.hasSuffix "mango-mirror" target then
          "Toggle projector mirror"
        else if lib.hasInfix "/bin/makoctl" target then
          "Dismiss newest notification"
        else if first == "mango-keybinds" then
          "Show keybinds"
        else if lib.hasInfix "bluetui" target then
          "Bluetooth manager"
        else if first == "bzmenu" then
          "Bluetooth menu"
        else if first == "tofi-drun" then
          "App launcher"
        else if first == "foot" then
          "Terminal"
        else if first == "luciole" then
          "File manager"
        else
          stripHash first
          + lib.optionalString (lib.length words > 1) " ${lib.concatStringsSep " " (lib.drop 1 words)}";
      describe =
        bind:
        let
          parts = lib.splitString "," (builtins.unsafeDiscardStringContext bind);
          action = lib.elemAt parts 2;
          arg = lib.concatStringsSep "," (lib.drop 3 parts);
          label =
            if action == "spawn" || action == "spawn_shell" then
              spawnLabel arg
            else
              ({
                killclient = "Close window";
                reload_config = "Reload Mango config";
                quit = "Quit Mango (logout)";
                zoom = "Zoom (swap master)";
                togglefloating = "Toggle floating";
                togglefullscreen = "Toggle fullscreen";
                switch_layout = "Switch layout (monocle/tile)";
                view = "Go to tag ${arg}";
                tag = "Send window to tag ${arg}";
                focusdir = "Focus ${arg}";
                tagmon = "Send window to monitor ${arg}";
                sleep_toggle_monitor = "Toggle monitor sleep";
              }).${action} or "${action} ${arg}";
        in
        "${combo bind}  ${label}";
      lines = (map describe binds) ++ [
        "Super+Left-drag  Move window"
        "Super+Shift+Left-drag  Resize window"
      ];
    in
    pkgs.writeShellApplication {
      name = "mango-keybinds";
      runtimeInputs = [ pkgs.tofi ];
      text = ''
        printf '%s\n' ${lib.concatMapStringsSep " " (line: lib.escapeShellArg line) lines} \
          | tofi --prompt-text 'keybinds: ' --horizontal=false --anchor=top \
              --width=60% --height=90% --padding-top=8 --padding-bottom=8 \
              --fuzzy-match=true >/dev/null 2>&1 || true
      '';
    };

in
{
  home.packages = with pkgs; [
    grim
    flameshot
    bzmenu
    bluetui
    wlopm
    swaybg
    wl-mirror
    jq
    keybindHelp
  ];

  # Idle: screen off at 5 min, lock at 10, suspend (already locked) at 15
  # unless caffeine is on, when the suspend gate is a no-op instead (see
  # caffeine.nix). swayidle runs these with a bash-only PATH, hence the
  # absolute paths.
  services.swayidle = {
    enable = true;
    systemdTargets = [ "mango-session.target" ];
    timeouts = [
      {
        timeout = 300;
        command = "${pkgs.wlopm}/bin/wlopm --off '*'";
        resumeCommand = "${pkgs.wlopm}/bin/wlopm --on '*'";
      }
      {
        timeout = 600;
        command = "${lockScreen}";
      }
      {
        timeout = 900;
        command = "${caffeine} --suspend";
      }
    ];
    events = {
      before-sleep = "${lockScreen}";
      after-resume = "${pkgs.wlopm}/bin/wlopm --on '*'";
    };
  };

  wayland.windowManager.mango = {
    enable = true;
    settings = {
      animations = 0;
      drag_lock = 1;
      trackpad_natural_scrolling = 1;
      xkb_rules_layout = "br";

      border_radius = 0;
      root_color = col "base00";
      border_color = col "base03";
      focus_color = col "base0B";
      urgent_color = col "base08";
      maximized_screen_color = col "base0B";
      scratchpad_color = col "base0D";
      global_color = col "base0E";
      overlay_color = col "base0C";

      gap_outer_horizontal = 15;
      gap_outer_vertical = 15;

      cursor_size = config.stylix.cursor.size;
      cursor_theme = config.stylix.cursor.name;

      exec_once = [
        "dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP"
        "mako"
        "swaybg -i ~/Pictures/Wallpapers/my-neighbor-totoro-sunflowers.png -m fill"
      ];

      # Floating tools; app_id is a regex in Mango, hence the variants.
      window_rule = [
        "is_floating:1,width:1500,height:900,app_id:org\\.[Pp]ulse[Aa]udio\\.pavucontrol"
        # mpv sizes itself from the video; a Mango size would override it.
        "is_floating:1,app_id:mpv"
        "is_floating:1,app_id:imv"
        "is_floating:1,app_id:(nm-connection-editor|org\\.gnome\\.nm[-_]connection[-_]editor)"
        "is_floating:1,is_fullscreen:1,app_id:(flameshot|org\\.flameshot\\.Flameshot)"
        "is_floating:1,app_id:nmtui"
        # Pin badged's initial dialog size; the window is patched resizable
        # (see home/default.nix) so it can grow to fit the password row.
        "is_floating:1,width:388,height:422,app_id:badged"
        # Pin Anki's progress dialogs taller at map time. They map with a
        # 1-line label (their .ui geometry is 310x69, sized for a 9pt font),
        # then the sync timer swaps in a 2-line label needing 95px at Inter
        # 14pt; Mango ignores that passive min-size growth on an already
        # mapped window, clipping the text. At map their titles are "Anki"
        # (default) or "Checking..."; the main window ("<profile> - Anki")
        # never matches. No is_floating: transients already float, and
        # taller content still wins via min-size clamping.
        "height:130,app_id:net\\.ankiweb\\.Anki,title:^(Anki|Checking\\.\\.\\.|Syncing\\.\\.\\.)$"
      ];

      # Super+I toggles monocle <-> tile (master-stack): switch_layout
      # (bound below) cycles through circle_layout, landing on its first
      # entry from any layout outside the circle. Monocle first, so the
      # first press always enters monocle and the next returns to tile.
      circle_layout = "monocle,tile";

      bind = binds;

      mousebind = [
        "SUPER,btn_left,moveresize,curmove"
        "SUPER+SHIFT,btn_left,moveresize,curresize"
      ];
    };
  };

  # If the Flameshot daemon ever starts, keep it out of the tray, and
  # paint its UI with the Stylix accent instead of the default purple
  # (#740096): uiColor is the main colour, contrastUiColor its dark pair
  # (the same accent-on-background pairing tofi's selection uses).
  xdg.configFile."flameshot/flameshot.ini".text = ''
    [General]
    disabledTrayIcon=true
    uiColor=${config.lib.stylix.colors.withHashtag.base0B}
    contrastUiColor=${config.lib.stylix.colors.withHashtag.base00}
  '';
}
