# SPDX-License-Identifier: MIT
# Module: github-runner (NixOS) – a self-hosted GitHub Actions runner that stays registered: GitHub's runner from
# nixpkgs, `github-runner-setup` to register it once, and a systemd user service that runs it from then on, at every
# start of the VM. The NixOS twin of omaflake/macos/github-runner – the same commands, the same files.
#
# Nothing about the repository is in the image: a recipe is the same for everyone, so which repository or organisation
# the runner serves and its registration token belong to the VM – in omaflake (module/v4, plan B206: asked in the New VM
# form, changed in the VM's settings or with `omaf settings <vm>`; omaflake hands them to github-runner-setup at the
# VM's first start and after a change; the URL is kept for the VM, the token is not), or by hand from the Mac:
#
#   omaf ssh <vm> github-runner-setup https://github.com/<owner>/<repo>   # then paste the token
#
# The token (GitHub: Settings → Actions → Runners → New self-hosted runner, valid for an hour) is used once; GitHub's
# runner keeps its own credentials in ~/.github-runner afterwards (`.runner`, `.credentials`, `.credentials_rsaparams`).
# `github-runner-remove` unregisters it the same way, with a removal token.
#
# Why a user service with lingering (not a system service): the guest user's sudo asks for a password, so a system
# service could not be started by `github-runner-setup`; `systemctl --user` needs none, and lingering starts the user's
# services at boot without a login. Jobs run as the guest user – with the module docker in the recipe they use Docker
# (the user is in the docker group), so `container:` jobs and service containers work. nixpkgs'
# `services.github-runners` is not used: it needs the repository's URL when the image is built.
#
# Checked in a VM of 1.0.0 (2026-12-05, aarch64-linux on a Mac, headless): registered for an organisation; a test
# repository's workflow ran on it – actions/checkout, `docker run` of gcc, and a container job (gcc) with a service
# container (redis) once dockerForJobs (below) was in. After `omaf stop` and `omaf start` it listened again within
# seconds (systemd stops it cleanly, so GitHub has no session left over). After `omaf upgrade` the registration is
# gone with the VM's state, as in the macOS module. OPEN: github-runner-remove with a removal token; x86_64-linux.
#
# 3.0.0 (module/v5, omaflake 0.9.4, plan B212): several runners per VM, in several organisations – as in the macOS
# module. Each runner has its own directory ~/.github-runners/<org>-<n> and its own instance of the user service
# github-runner@<org>-<n> (started at boot through a link in ~/.config/systemd/user/default.target.wants, which
# github-runner-setup makes), named <vm>@<host>-<org>[-<n>]; aarch64-linux and x86_64-linux alike (labels ARM64 or
# X64 from GitHub). Without a sign-in the single runner of 2.x stays as it was. OPEN: run with real organisations
# (needs omaflake's GitHub App, plan B212).
#
# 3.1.0: the runner's version is pinned here (runner.nix), 2.339.1 – GitHub gave no jobs to the 2.337.0 of omaflake
# 0.9.7's nixpkgs any more from 2026-12-25 on. Checked: the image's system built, the runner starts and says its version.
# OPEN: a job on 2.339.1.
#
# Jobs run with the guest user's rights in this VM (with Docker: root in it): give the runner only to repositories
# whose workflows you trust – on a public repository, a pull request from a fork can run code here.
{ config, lib, pkgs, settings, omaflake, ... }:

let
  runner = pkgs.callPackage ./runner.nix { };

  # Container jobs: GitHub's runner hands a job's container the Node it runs actions with (actions/checkout, …) as
  # /__e/node24 – in nixpkgs' runner a link into the Nix store, and a Node linked against the store's libraries. A job
  # container has no /nix/store, so every JavaScript action failed there ("stat /__e/node24/bin/node: no such file or
  # directory", seen 2026-12-05). The runner finds docker on its PATH: this docker adds the Nix store, read-only, to
  # the containers it creates – for the runner and its jobs, not for the user's own shell. The store holds no secrets
  # and is readable by everyone in the VM anyway.
  dockerForJobs = pkgs.writeShellScriptBin "docker" ''
    docker=${config.virtualisation.docker.package}/bin/docker
    if [ "''${1:-}" = create ]; then shift; exec "$docker" create -v /nix/store:/nix/store:ro "$@"; fi
    exec "$docker" "$@"
  '';
  runnerPath = lib.optionalString (omaflake.has "omaflake/docker") "${dockerForJobs}/bin:";
  unit = "github-runner";
  # Labels every runner from this module carries besides GitHub's own (self-hosted, Linux, ARM64 or X64)
  labels = [ "omaflake" ];

  common = ''
    export RUNNER_ROOT="$HOME/.github-runner"
    mkdir -p "$RUNNER_ROOT"
  '';

  readToken = what: ''
    token=""
    if [ -t 0 ]; then
      printf '${what}: ' >&2
      IFS= read -rs token; echo >&2
    else
      # `omaf ssh <vm> <command>` gives no terminal: say what it waits for (the pasted token stays visible)
      echo "Paste the ${lib.toLower what} and press Return:" >&2
      IFS= read -r token || true   # a token without a final newline is read too
    fi
  '';

  setup = pkgs.writeShellApplication {
    name = "github-runner-setup";
    runtimeInputs = [ runner pkgs.systemd pkgs.hostname pkgs.jq pkgs.gnused pkgs.gnugrep pkgs.coreutils ];
    text = ''
      # A runner's instance of github-runner@ (several runners, below); the link makes it start at boot (lingering)
      service_start() {
        local wants="$HOME/.config/systemd/user/default.target.wants"
        mkdir -p "$wants"
        ln -sfn "/etc/systemd/user/${unit}@.service" "$wants/${unit}@$1.service"
        systemctl --user daemon-reload 2>/dev/null || true
        systemctl --user is-active --quiet "${unit}@$1.service" \
          || systemctl --user start "${unit}@$1.service" 2>/dev/null \
          || echo "$1 starts at the next start of this VM (the user's services are not reachable now)."
      }
      service_stop() {
        systemctl --user stop "${unit}@$1.service" 2>/dev/null || true
        rm -f "$HOME/.config/systemd/user/default.target.wants/${unit}@$1.service"
      }

      # Several runners (module/v5's `runners`, omaflake 0.9.4, plan B212): one row per organisation with its count,
      # runner group and a registration token omaflake made on the host just before; `remove_token` where runners go.
      # Each runner has its own directory ~/.github-runners/<org>-<n> and its own service; named <vm>@<host>-<org>,
      # -2, -3 … for more. A runner registered already under its name and group is left as it is.
      runners_from_json() {
        local json=$1 root="$HOME/.github-runners" base failed=0 mentioned=" "
        if [ -n "''${OMAFLAKE_VM:-}" ]; then base=$OMAFLAKE_VM''${OMAFLAKE_HOST:+@$OMAFLAKE_HOST}; else base=$name; fi
        mkdir -p "$root"
        agent_name() { grep -o '"agentName": *"[^"]*"' "$1/.runner" 2>/dev/null | sed 's/.*: *"//; s/"$//' || true; }
        while IFS= read -r row; do
          local org count group token rtoken n key dir rname
          org=$(jq -r '.org' <<<"$row")
          count=$(jq -r '.count // 0' <<<"$row")
          group=$(jq -r '.group // "Default"' <<<"$row")
          token=$(jq -r '.token // empty' <<<"$row")
          rtoken=$(jq -r '.remove_token // empty' <<<"$row")
          case "$org" in ""|-*|*[!A-Za-z0-9-]*) echo "github-runner-setup: not an organisation: $org" >&2; failed=1; continue ;; esac
          case "$count" in ""|*[!0-9]*) count=0 ;; esac
          mentioned="$mentioned$org "
          n=1
          while [ "$n" -le "$count" ]; do
            key="$org-$n"; dir="$root/$key"; rname="$base-$org"
            [ "$n" -eq 1 ] || rname="$rname-$n"
            if [ "$(agent_name "$dir")" = "$rname" ] && [ "$(cat "$dir/.omaflake-group" 2>/dev/null || true)" = "$group" ]; then
              echo "$rname is registered in $org already."
              service_start "$key"
            elif [ -z "$token" ]; then
              echo "github-runner-setup: no registration token for $org" >&2; failed=1
            else
              service_stop "$key"
              rm -rf "$dir"; mkdir -p "$dir"
              if RUNNER_ROOT="$dir" config.sh --unattended --disableupdate --replace \
                  --url "https://github.com/$org" --token "$token" --name "$rname" --runnergroup "$group" \
                  --labels "${lib.concatStringsSep "," labels}" --work "$dir/_work"; then
                printf '%s' "$group" > "$dir/.omaflake-group"
                service_start "$key"
                echo "$rname is registered in $org (runner group $group) and running."
              else
                rm -rf "$dir"
                echo "github-runner-setup: $rname was not registered in $org" >&2; failed=1
              fi
            fi
            n=$((n + 1))
          done
          # More than it should have: the last ones go – deregistered on GitHub with the removal token
          for dir in "$root/$org"-*; do
            [ -d "$dir" ] || continue
            key=''${dir##*/}; n=''${key##*-}
            case "$n" in ""|*[!0-9]*) continue ;; esac
            [ "$key" = "$org-$n" ] && [ "$n" -gt "$count" ] || continue
            service_stop "$key"
            gone=$(agent_name "$dir")
            if [ -n "$rtoken" ] && RUNNER_ROOT="$dir" config.sh remove --token "$rtoken"; then
              echo "''${gone:-$key} is deregistered from $org."
            else
              echo "github-runner-setup: $key removed here – GitHub may still list it as offline" >&2
            fi
            rm -rf "$dir"
          done
        done < <(jq -c '(.runners // []) | .[]' <<<"$json")
        # Runners of an organisation no row names any more (omaflake names every one it had): only here
        for dir in "$root"/*; do
          [ -d "$dir" ] || continue
          key=''${dir##*/}
          case "$mentioned" in *" ''${key%-*} "*) continue ;; esac
          service_stop "$key"
          rm -rf "$dir"
          echo "github-runner-setup: $key removed here – GitHub may still list it as offline" >&2
        done
        return "$failed"
      }

      usage() {
        cat <<'EOF'
      Usage: github-runner-setup <url> [--name <name>] [--labels <a,b>] [--group <runner group>]

      Registers this VM as a self-hosted GitHub Actions runner for <url> – a repository
      (https://github.com/<owner>/<repo>) or an organisation (https://github.com/<org>) – and starts it.
      The registration token is read from standard input (GitHub: Settings → Actions → Runners →
      New self-hosted runner – the value after --token, valid for an hour). From the Mac:

        omaf ssh <vm> github-runner-setup https://github.com/<owner>/<repo>     # then paste it
        omaf ssh <vm> github-runner-setup https://github.com/<owner> < token.txt

      A token made for an organisation needs the organisation's URL, one made for a repository the
      repository's – GitHub answers "404 Not Found" otherwise.

      The runner is named <vm>@<host> unless --name gives one. Registering again replaces the earlier registration of the same name.
      EOF
      }
      [ $# -ge 1 ] || { usage >&2; exit 2; }
      # The runner's name, unless one is given: <vm>@<host> (omaflake 0.9.2 and later hand both over). This VM's host
      # name is the recipe's, the same in every VM of the image – a second VM would replace the first's registration –
      # so without them it gets the start of this VM's machine id
      if [ -n "''${OMAFLAKE_VM:-}" ]; then
        name=$OMAFLAKE_VM''${OMAFLAKE_HOST:+@$OMAFLAKE_HOST}
      else
        name=$(hostname -s)
        id=$(cut -c1-6 /etc/machine-id 2>/dev/null || true)
        [ -z "$id" ] || name="$name-$id"
      fi
      extra=""
      group=""
      token=""
      if [ "$1" = --omaflake-setup ]; then
        # From omaflake (the VM's settings in the app, `omaf settings`; module/v4, plan B206): the values as one JSON
        # object on standard input – the token never on a command line. Without a token (it is used once and not
        # kept): nothing to do while the runner is registered with this URL; another URL needs a new token
        json=$(cat)
        value() { jq -r --arg k "$1" '.[$k] // empty' <<<"$json"; }
        url=$(value url)
        if jq -e '(.runners // null) != null' <<<"$json" >/dev/null || [ -d "$HOME/.github-runners" ]; then
          rc=0
          runners_from_json "$json" || rc=1
          [ -n "$url" ] || exit "$rc"
        fi
        token=$(value token)
        group=$(value group)
        given=$(value name)
        [ -z "$given" ] || name=$given
        [ -n "$url" ] || { echo "github-runner-setup: no runners and no URL" >&2; exit 2; }
        # What people type: "owner", "owner/repo", "github.com/owner/…" or the whole URL – GitHub's script takes only
        # the whole URL ("Invalid configuration provided for url")
        case "$url" in
          https://* | http://*) ;;
          github.com/* | www.github.com/*) url="https://$url" ;;
          *) url="https://github.com/''${url#/}" ;;
        esac
        url=''${url%/}; url=''${url%.git}
        if [ -z "$token" ]; then
          # grep, not jq: .runner may start with a byte order mark (OPEN: verified only by the earlier code doing so)
          field() { grep -o "\"$1\": *\"[^\"]*\"" "$HOME/.github-runner/.runner" 2>/dev/null | sed 's/.*: *"//; s/"$//' || true; }
          registered=$(field gitHubUrl)
          registeredName=$(field agentName)
          if [ -n "$registered" ] && [ "''${registered%/}" = "''${url%/}" ] && [ "$registeredName" = "$name" ]; then
            echo "The runner is registered with $url as $name already."
            exit 0
          fi
          echo "github-runner-setup: a new registration token is needed to register with $url as $name" >&2
          exit 2
        fi
      else
        case "$1" in -h|--help) usage; exit 0 ;; esac
        url=$1; shift
        # What people type: "owner", "owner/repo", "github.com/owner/…" or the whole URL – GitHub's script takes only
        # the whole URL ("Invalid configuration provided for url")
        case "$url" in
          https://* | http://*) ;;
          github.com/* | www.github.com/*) url="https://$url" ;;
          *) url="https://github.com/''${url#/}" ;;
        esac
        url=''${url%/}; url=''${url%.git}
        while [ $# -gt 0 ]; do
          case "$1" in
            --name) name=$2; shift 2 ;;
            --labels) extra=",$2"; shift 2 ;;
            --group) group=$2; shift 2 ;;
            *) usage >&2; exit 2 ;;
          esac
        done

        ${readToken "Registration token"}
      fi
      [ -n "$token" ] || { echo "github-runner-setup: no token on standard input" >&2; exit 2; }

      ${common}
      # A runner already registered here is stopped first; config.sh refuses to configure a configured runner –
      # so the earlier registration is put aside, and back when the new one fails (a wrong token or URL)
      systemctl --user stop ${unit}.service 2>/dev/null || true
      files=(.runner .credentials .credentials_rsaparams)
      previous="$RUNNER_ROOT/.previous"
      if [ -f "$RUNNER_ROOT/.runner" ]; then
        mkdir -p "$previous"
        for f in "''${files[@]}"; do [ ! -e "$RUNNER_ROOT/$f" ] || mv -f "$RUNNER_ROOT/$f" "$previous/"; done
      fi

      args=(--unattended --disableupdate --replace
        --url "$url" --token "$token" --name "$name"
        --labels "${lib.concatStringsSep "," labels}$extra"
        --work "$RUNNER_ROOT/_work")
      [ -z "$group" ] || args+=(--runnergroup "$group")
      if ! config.sh "''${args[@]}"; then
        if [ -f "$previous/.runner" ]; then
          for f in "''${files[@]}"; do [ ! -e "$previous/$f" ] || mv -f "$previous/$f" "$RUNNER_ROOT/"; done
          rmdir "$previous" 2>/dev/null || true
          systemctl --user start ${unit}.service 2>/dev/null || true
          echo "github-runner-setup: not registered – the earlier registration is back" >&2
        fi
        exit 1
      fi
      rm -rf "$previous"

      if systemctl --user restart ${unit}.service; then
        echo "The runner is running; its log: journalctl --user -u ${unit}, details in ~/.github-runner/_diag"
      else
        echo "The runner starts at the next start of this VM (the user's services are not reachable now)."
      fi
    '';
  };

  remove = pkgs.writeShellApplication {
    name = "github-runner-remove";
    runtimeInputs = [ runner pkgs.systemd ];
    text = ''
      if [ "''${1:-}" = "-h" ] || [ "''${1:-}" = "--help" ]; then
        echo "Usage: github-runner-remove   (the removal token on standard input – GitHub: the runner's page → Remove)"
        exit 0
      fi
      ${common}
      [ -f "$RUNNER_ROOT/.runner" ] || { echo "github-runner-remove: this VM is not registered" >&2; exit 1; }
      ${readToken "Removal token"}
      [ -n "$token" ] || { echo "github-runner-remove: no token on standard input" >&2; exit 2; }
      systemctl --user stop ${unit}.service 2>/dev/null || true
      config.sh remove --token "$token"
    '';
  };

  # The service's program: nothing to do until the runner is registered (exit 0 – systemd does not start it again;
  # github-runner-setup does). What jobs find on their PATH is written to the runner's `.path` at every start, so a
  # new image's packages reach jobs without registering again.
  start = pkgs.writeShellScriptBin "github-runner-start" ''
    # The runner's directory: the single runner's (2.x) unless one is given (several runners, 3.0)
    export RUNNER_ROOT="''${1:-$HOME/.github-runner}"
    mkdir -p "$RUNNER_ROOT"
    [ -f "$RUNNER_ROOT/.runner" ] || exit 0
    # The runner itself looks for docker (container jobs) and git on its PATH – a user service's is systemd's default
    export PATH="${runnerPath}/run/wrappers/bin:/etc/profiles/per-user/$USER/bin:/run/current-system/sw/bin"
    PATH="$PATH:/nix/var/nix/profiles/default/bin"
    printf '%s' "$PATH" > "$RUNNER_ROOT/.path"
    exec ${lib.getExe' runner "Runner.Listener"} run --startuptype service
  '';
in
{
  environment.systemPackages = [ setup remove start ];

  # The user's services start at boot, without a login
  users.users.${settings.user}.linger = true;

  systemd.user.services.${unit} = {
    description = "GitHub Actions runner (omaflake)";
    wantedBy = [ "default.target" ];
    unitConfig.ConditionUser = settings.user;
    serviceConfig = {
      ExecStart = lib.getExe start;
      # Again after a failure (the runner exits with an error when GitHub cannot be reached), not after a clean exit
      Restart = "on-failure";
      RestartSec = 30;
    };
  };

  # One instance per runner of several (3.0): github-runner@<org>-<n>, its directory ~/.github-runners/<org>-<n>;
  # github-runner-setup links the instances it makes into default.target.wants
  systemd.user.services."${unit}@" = {
    description = "GitHub Actions runner %i (omaflake)";
    unitConfig.ConditionUser = settings.user;
    serviceConfig = {
      ExecStart = "${lib.getExe start} %h/.github-runners/%i";
      Restart = "on-failure";
      RestartSec = 30;
    };
  };
}
