# Tasks due tomorrow: one daily check of the tasks file opened by
# Super+J (mango.nix, tasks.md in the XDG Documents dir). The script
# parses unchecked checklist lines only, so completed tasks (checked
# [x]/[X], which the nixvim tasks logic files under Completed) never
# count, and a task counts on the day before its `· due YYYY-MM-DD`
# stamp (due "in 1 day"); tasks due today, overdue, later, or without
# a due stamp stay silent. Sub-tasks are lines of their own, so an
# open sub-task with a due stamp counts even if its parent has none.
# Silent (exit 0, no notification) when nothing is due tomorrow or the
# file does not exist yet.
#
# Timer: daily at 09:00, Persistent so a run missed because the
# machine was off/asleep fires at the next login that same day.
# TASKS_FILE/TASKS_TODAY override the file/date (used for testing the
# built script without touching the real tasks.md); NOTIFY_SEND
# overrides the notify-send binary likewise.
{ config, pkgs, ... }:

let
  tasksFile = "${config.xdg.userDirs.documents}/tasks.md";

  tasksDueNotify = pkgs.writeShellScript "tasks-due-notify" ''
    file="''${TASKS_FILE:-${tasksFile}}"
    [ -f "$file" ] || exit 0

    today="''${TASKS_TODAY:-$(${pkgs.coreutils}/bin/date +%F)}"
    target="$(${pkgs.coreutils}/bin/date -d "$today + 1 day" +%F)" || exit 0

    due_tasks=()
    while IFS= read -r line || [ -n "$line" ]; do
      # Open checklist items only, any indent/bullet: "- [ ] text".
      # Checked [x]/[X] lines and non-task lines never count.
      if [[ $line =~ ^[[:space:]]*[-*+][[:space:]]\[[[:space:]]\][[:space:]]*(.*)$ ]]; then
        rest="''${BASH_REMATCH[1]}"
      else
        continue
      fi
      [[ $rest =~ ·[[:space:]]due[[:space:]]([0-9]{4}-[0-9]{2}-[0-9]{2}) ]] || continue
      [ "''${BASH_REMATCH[1]}" = "$target" ] || continue
      # Task name without the created/due/done stamps.
      name="''${rest// · created [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/}"
      name="''${name// · due [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/}"
      name="''${name// · done [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/}"
      name="$(printf '%s' "$name" | ${pkgs.gnused}/bin/sed 's/[[:space:]]*$//')"
      due_tasks+=("$name")
    done < "$file"

    [ ''${#due_tasks[@]} -gt 0 ] || exit 0

    if [ ''${#due_tasks[@]} -eq 1 ]; then
      title="Task due tomorrow"
    else
      title="''${#due_tasks[@]} tasks due tomorrow"
    fi
    body=""
    for task in "''${due_tasks[@]}"; do
      body+="• $task"$'\n'
    done
    body="''${body%$'\n'}"

    ''${NOTIFY_SEND:-${pkgs.libnotify}/bin/notify-send} \
      --app-name=Tasks --urgency=normal "$title" "$body"
  '';
in
{
  systemd.user.services.tasks-due-notify = {
    Unit.Description = "Notify about tasks due tomorrow in tasks.md";
    Service = {
      Type = "oneshot";
      ExecStart = "${tasksDueNotify}";
    };
  };

  systemd.user.timers.tasks-due-notify = {
    Unit.Description = "Daily check for tasks due tomorrow";
    Timer = {
      Unit = "tasks-due-notify.service";
      OnCalendar = "*-*-* 09:00:00";
      Persistent = true;
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
