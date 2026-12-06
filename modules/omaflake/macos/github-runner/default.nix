# SPDX-License-Identifier: MIT
# Module: github-runner (macOS) – a self-hosted GitHub Actions runner that stays registered: GitHub's runner from
# nixpkgs, `github-runner-setup` to register it once, and a launch agent that runs it in the user's session from then
# on, at every start of the VM.
#
# Nothing about the repository is in the image: a recipe is the same for everyone, so which repository or organisation
# the runner serves and its registration token belong to the VM – in omaflake (module/v4, plan B206: asked in the New VM
# form, changed in the VM's settings or with `omaf settings <vm>`; omaflake hands them to github-runner-setup at the
# VM's first start and after a change; the URL is kept for the VM, the token is not), or by hand from the Mac:
#
#   omaf ssh <vm> github-runner-setup https://github.com/<owner>/<repo>   # the token on standard input
#
# The token (GitHub: Settings → Actions → Runners → New self-hosted runner, valid for an hour) is used once; GitHub's
# runner keeps its own credentials in ~/.github-runner afterwards (`.runner`, `.credentials`, `.credentials_rsaparams`).
# `github-runner-remove` unregisters it the same way, with a removal token.
#
# Why in the user's session (a launch agent, not a launch daemon): omaflake logs the guest user in at every start, also
# without a window, and Xcode's tools, the simulators and the keychain want a user's session – GitHub's own macOS
# runners run as a logged-in user too. nix-darwin's `services.github-runners` is not used: it needs the repository's URL
# when the image is built.
#
# Checked in a VM of 1.0.0 (2026-12-05, macOS 27.2.1 – base 26B131, headless): registered for an organisation and
# listed on GitHub; a test repository's workflow ran on it – actions/checkout, `xcodebuild -version` (Xcode 27.2),
# `swift test` of a package, a C program with clang, git from the Nix PATH. After `omaf stop` and `omaf start` the
# agent started it again; it was back after ~2 minutes (GitHub keeps the old session for a while: "A session for this
# runner already exists", then "Runner reconnected"). After `omaf upgrade` the registration is gone with the VM's
# state – `github-runner-setup` again, or `~/.github-runner/.runner`, `.credentials` and `.credentials_rsaparams`
# saved before and put back (done so in the test). Right after `omaf wait` the commands may not be on the PATH yet
# (the system is still being activated) – a minute later they are. The hints for input without a terminal, the check
# for an empty token and the earlier registration put back after a failed one were run on the Mac only (the scripts
# are the same there). OPEN: github-runner-remove with a removal token.
#
# Jobs run with the guest user's rights in this VM: give the runner only to repositories whose workflows you trust (on
# a public repository, a pull request from a fork can run code here) – see the recipe's description.
{ lib, pkgs, ... }:

let
  runner = pkgs.github-runner;
  label = "org.omaflake.github-runner";
  # Labels every runner from this module carries besides GitHub's own (self-hosted, macOS, ARM64)
  labels = [ "omaflake" ];

  # What jobs find on their PATH: the system's Nix packages, Homebrew's (when the recipe has it) and macOS's own.
  # Written to the runner's `.path` at every start, so a new image's packages reach jobs without registering again.
  jobPath = lib.concatStringsSep ":" [
    "/run/current-system/sw/bin"
    "/nix/var/nix/profiles/default/bin"
    "/opt/homebrew/bin"
    "/opt/homebrew/sbin"
    "/usr/local/bin"
    "/usr/bin"
    "/bin"
    "/usr/sbin"
    "/sbin"
  ];

  common = ''
    export RUNNER_ROOT="$HOME/.github-runner"
    mkdir -p "$RUNNER_ROOT"
  '';

  setup = pkgs.writeShellApplication {
    name = "github-runner-setup";
    runtimeInputs = [ runner pkgs.jq ];
    text = ''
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
      # The runner's name, unless one is given: <vm>@<host> (omaflake 0.9.2 and later hand both over), else this VM's
      # host name – omaflake names each macOS VM after itself
      if [ -n "''${OMAFLAKE_VM:-}" ]; then
        name=$OMAFLAKE_VM''${OMAFLAKE_HOST:+@$OMAFLAKE_HOST}
      else
        name=$(/usr/sbin/scutil --get LocalHostName 2>/dev/null || /bin/hostname -s)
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
        token=$(value token)
        group=$(value group)
        given=$(value name)
        [ -z "$given" ] || name=$given
        [ -n "$url" ] || { echo "github-runner-setup: no URL" >&2; exit 2; }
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

        if [ -t 0 ]; then
          printf 'Registration token: ' >&2
          IFS= read -rs token; echo >&2
        else
          # `omaf ssh <vm> <command>` gives no terminal: say what it waits for (the pasted token stays visible)
          echo "Paste the registration token and press Return:" >&2
          IFS= read -r token || true   # a token without a final newline is read too
        fi
      fi
      [ -n "$token" ] || { echo "github-runner-setup: no token on standard input" >&2; exit 2; }

      ${common}
      # A runner already registered here is stopped first; config.sh refuses to configure a configured runner
      /bin/launchctl bootout "gui/$(id -u)/${label}" 2>/dev/null || true
      # … so the earlier registration is put aside, and back when the new one fails (a wrong token or URL)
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
          /bin/launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/${label}.plist" 2>/dev/null || true
          echo "github-runner-setup: not registered – the earlier registration is back" >&2
        fi
        exit 1
      fi
      rm -rf "$previous"

      # Start it now when the user's session is there (omaflake logs the user in at start); else at the next start
      plist="$HOME/Library/LaunchAgents/${label}.plist"
      if /bin/launchctl bootstrap "gui/$(id -u)" "$plist" 2>/dev/null \
        || /bin/launchctl kickstart -k "gui/$(id -u)/${label}" 2>/dev/null; then
        echo "The runner is running; its log: /tmp/github-runner.launchd.log, details in ~/.github-runner/_diag"
      else
        echo "The runner starts at the next start of this VM (no user session now)."
      fi
    '';
  };

  remove = pkgs.writeShellApplication {
    name = "github-runner-remove";
    runtimeInputs = [ runner ];
    text = ''
      if [ "''${1:-}" = "-h" ] || [ "''${1:-}" = "--help" ]; then
        echo "Usage: github-runner-remove   (the removal token on standard input – GitHub: the runner's page → Remove)"
        exit 0
      fi
      ${common}
      [ -f "$RUNNER_ROOT/.runner" ] || { echo "github-runner-remove: this VM is not registered" >&2; exit 1; }
      token=""
      if [ -t 0 ]; then
        printf 'Removal token: ' >&2
        IFS= read -rs token; echo >&2
      else
        echo "Paste the removal token and press Return:" >&2
        IFS= read -r token || true   # a token without a final newline is read too
      fi
      [ -n "$token" ] || { echo "github-runner-remove: no token on standard input" >&2; exit 2; }
      /bin/launchctl bootout "gui/$(id -u)/${label}" 2>/dev/null || true
      config.sh remove --token "$token"
    '';
  };

  # The launch agent's program: nothing to do until the runner is registered (exit 0 – launchd does not start it
  # again; github-runner-setup does)
  start = pkgs.writeShellScript "github-runner-start" ''
    ${common}
    [ -f "$RUNNER_ROOT/.runner" ] || exit 0
    # The runner itself looks for git and other tools on its PATH – launchd's is only /usr/bin:/bin:/usr/sbin:/sbin
    export PATH="${jobPath}"
    printf '%s' "$PATH" > "$RUNNER_ROOT/.path"
    exec ${lib.getExe' runner "Runner.Listener"} run --startuptype service
  '';
in
{
  environment.systemPackages = [ setup remove ];

  launchd.user.agents.github-runner.serviceConfig = {
    Label = label;
    # Started through omaflake's launchd start (plan BM25), so macOS names the background item "omaflake", not "sh";
    # the Nix store may not be mounted yet when the session starts
    ProgramArguments = [ "/usr/local/libexec/omaflake" "/bin/sh" "-c" "/bin/wait4path /nix/store && exec ${start}" ];
    RunAtLoad = true;
    # Again after a failure (the runner exits with an error when GitHub cannot be reached), not after a clean exit
    KeepAlive.SuccessfulExit = false;
    ThrottleInterval = 30;
    ProcessType = "Interactive";
    StandardOutPath = "/tmp/github-runner.launchd.log";
    StandardErrorPath = "/tmp/github-runner.launchd.log";
  };
}
