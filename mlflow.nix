# The forecast experiments use durable PostgreSQL metadata and local MLflow artifacts.
{ config, lib, pkgs, utils, ... }:
let
  # The nixpkgs MLflow source build lacks the compiled tracking UI.
  mlflowWheel = pkgs.fetchPypi {
    pname = "mlflow";
    version = "3.12.0";
    format = "wheel";
    dist = "py3";
    python = "py3";
    hash = "sha256-4cKO1MSFV8xSx2bxfxylgmdT3fJB1D8w+ZxF9+prPOA=";
  };
  trackingPython = pkgs.python3.override {
    packageOverrides = final: prev: {
      mlflow = prev.mlflow.overridePythonAttrs (old: {
        dependencies = old.dependencies ++ [ final.psycopg2 ];
        postInstall = (old.postInstall or "") + ''
          ${lib.getExe pkgs.unzip} -qo ${mlflowWheel} 'mlflow/server/js/build/*' -d "$out/${pkgs.python3.sitePackages}"
          test -s "$out/${pkgs.python3.sitePackages}/mlflow/server/js/build/index.html"
        '';
      });
      # MLflow 3.12 requires Starlette <1. Keep the compatibility pin local to MLflow.
      starlette = prev.starlette.overridePythonAttrs (_: {
        version = "0.52.1";
        src = pkgs.fetchPypi {
          pname = "starlette";
          version = "0.52.1";
          hash = "sha256-g07dGwojFnaUKS6U9Zd3O8P4nzYr5u/+4ZgWWjXWKTM=";
        };
      });
    };
  };
  mlflow = trackingPython.pkgs.mlflow;
  marolaSite = config.piabrota.marolaSite;
  windEnabled = marolaSite.enable && (marolaSite.package.windRefresh or false);
  windFile = "/var/lib/marola-wind/latest.json";
  globalWaveEnabled = marolaSite.enable && (marolaSite.package.waveGlobalMlflow or false);
  verification = pkgs.linkFarm "marola-verification" (lib.mapAttrsToList
    (name: hash: {
      inherit name;
      path = pkgs.fetchurl {
        url = "https://raw.githubusercontent.com/marola-dev/marola-ml/45198a8de91602d1a84c6c5a03122b81f8d4461e/notebooks/${name}";
        inherit hash;
      };
    })
    {
      "score.py" = "sha256-Fz3kKXgLEtbSDXqCDHQIe6Wl7kGcuEQcqqKbFS+cPyc=";
      "forecasts.py" = "sha256-d/QpbSh7WTrnSKgv1SX+5lD9RyOsv0L1zY3rcgQOrTI=";
    });
  waveRoot = "/var/lib/marola-waves";
  wavePrivate = "${waveRoot}/.sync-private";
  waveToken = "/var/lib/marola-wave-secrets/github-token";
  waveIngest = pkgs.writeShellApplication {
    name = "marola-wave-ingest";
    runtimeInputs = [ pkgs.gh pkgs.coreutils ];
    text = ''
      export GH_TOKEN
      GH_TOKEN=$(cat "$CREDENTIALS_DIRECTORY/github-token")
      repo=marola-dev/marola-site
      completed=${wavePrivate}/ingested
      mkdir -p "$completed"
      runs=$(gh run list --repo "$repo" --workflow waves-global.yml --branch main \
        --status success --limit 80 --json databaseId --jq 'reverse | .[].databaseId')
      status=0
      while IFS= read -r run; do
        [[ "$run" =~ ^[0-9]+$ && ! -e "$completed/$run" ]] || continue
        # Successful runs from before the 30-day feed used a different artifact name.
        count=$(gh api "repos/$repo/actions/runs/$run/artifacts?name=marola-global-wave-30d" \
          --jq '[.artifacts[] | select(.expired == false)] | length')
        if [[ "$count" == 0 ]]; then
          touch "$completed/$run"
          continue
        fi
        candidate=$(mktemp -d "${wavePrivate}/download.XXXXXX")
        trap 'rm -rf -- "$candidate"' EXIT
        if gh run download "$run" --repo "$repo" --name marola-global-wave-30d --dir "$candidate" \
          && ${marolaSite.package}/bin/marola-tools wave-sync-global "$candidate" \
            http://127.0.0.1:5000 ${waveRoot} ${wavePrivate} marola-wave; then
          touch "$completed/$run"
        else
          printf 'Failed to ingest forecast workflow run %s\n' "$run" >&2
          status=1
        fi
        rm -rf -- "$candidate"
        trap - EXIT
      done <<< "$runs"
      exit "$status"
    '';
  };
in
{
  options.piabrota.mlflow.enable = lib.mkEnableOption "MLflow experiment tracking";

  config = lib.mkIf config.piabrota.mlflow.enable {
    users.groups.mlflow = { };
    users.users.mlflow = {
      isSystemUser = true;
      group = "mlflow";
    };

    services.postgresql = {
      enable = true;
      package = pkgs.postgresql_17;
      settings = {
        # PGX already uses TCP 5432. MLflow authenticates over a Unix socket with peer auth.
        listen_addresses = lib.mkForce "";
        max_connections = 20;
        shared_buffers = "32MB";
      };
      ensureDatabases = [ "mlflow" ];
      ensureUsers = [{
        name = "mlflow";
        ensureDBOwnership = true;
      }];
    };

    systemd.services.marola-wave-sync = lib.mkIf config.piabrota.marolaSite.enable {
      description = "Register and publish Marola wave forecasts";
      requires = [ "mlflow.service" ];
      after = [ "mlflow.service" "network-online.target" ];
      wants = [ "network-online.target" ];
      path = [ pkgs.git ];
      environment.GIT_TERMINAL_PROMPT = "0";
      serviceConfig = {
        Type = "oneshot";
        User = "marola";
        Group = "marola";
        UMask = "0022";
        ExecStart = lib.concatStringsSep " " [
          "${config.piabrota.marolaSite.package}/bin/marola-tools wave-sync"
          "https://github.com/marola-dev/marola-site.git"
          "http://127.0.0.1:5000"
          "/var/lib/marola-waves /var/lib/marola-waves/.sync-private marola-wave"
        ];
        TimeoutStartSec = "5min";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        ReadWritePaths = [ "/var/lib/marola-waves" ];
      };
    };
    systemd.timers.marola-wave-sync = lib.mkIf config.piabrota.marolaSite.enable {
      description = "Check for new Marola wave forecasts";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "90s";
        OnUnitInactiveSec = "5min";
      };
    };

    systemd.services.marola-wind-refresh = lib.mkIf windEnabled {
      description = "Register and publish the daily NOAA GFS wind forecast";
      requires = [ "mlflow.service" ];
      after = [ "mlflow.service" "network-online.target" ];
      wants = [ "network-online.target" ];
      startLimitIntervalSec = 3600;
      startLimitBurst = 3;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = utils.escapeSystemdExecArgs [
          "${marolaSite.package}/bin/marola-wind-refresh"
          "--tracking-uri"
          "http://127.0.0.1:5000"
          "--output"
          windFile
        ];
        User = "marola";
        Group = "marola";
        StateDirectory = "marola-wind";
        StateDirectoryMode = "0755";
        UMask = "0022";
        TimeoutStartSec = "10min";
        Restart = "on-failure";
        RestartSec = "5min";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
      };
    };
    systemd.timers.marola-wind-refresh = lib.mkIf windEnabled {
      description = "Refresh Marola wind at 06:00 in São Paulo";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "*-*-* 06:00:00 America/Sao_Paulo";
        AccuracySec = "1s";
        Persistent = true;
      };
    };

    services.nginx.virtualHosts = lib.mkIf windEnabled (lib.genAttrs ([ marolaSite.domain ] ++ marolaSite.aliases) (_: {
      locations."= /wind/latest.json" = {
        alias = windFile;
        extraConfig = "expires -1;";
      };
    }));

    systemd.services.marola-verification = lib.mkIf globalWaveEnabled {
      description = "Match NDBC reports to Marola wave and wind leads in MLflow";
      after = [ "network-online.target" "mlflow.service" ];
      wants = [ "network-online.target" "mlflow.service" ];
      environment.PYTHONPATH = "${verification}";
      serviceConfig = {
        Type = "oneshot";
        User = "marola";
        ExecStart = "${pkgs.python3}/bin/python3 -B ${verification}/score.py";
        TimeoutStartSec = "45min";
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        NoNewPrivileges = true;
      };
    };

    systemd.timers.marola-verification = lib.mkIf globalWaveEnabled {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "*-*-* *:15:00 UTC";
        OnActiveSec = "1min";
        Persistent = true;
      };
    };

    systemd.services.marola-wave-global = lib.mkIf globalWaveEnabled {
      description = "Archive piabrota3 global Marola wave forecasts in MLflow and publish them";
      requires = [ "mlflow.service" ];
      after = [ "mlflow.service" "network-online.target" ];
      wants = [ "network-online.target" ];
      unitConfig.ConditionPathExists = waveToken;
      serviceConfig = {
        Type = "oneshot";
        User = "marola";
        Group = "marola";
        UMask = "0022";
        LoadCredential = "github-token:${waveToken}";
        ExecStart = lib.getExe waveIngest;
        TimeoutStartSec = "45min";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        ReadWritePaths = [ waveRoot ];
      };
    };

    systemd.timers.marola-wave-global = lib.mkIf globalWaveEnabled {
      description = "Check GitHub Actions for completed global Marola wave forecasts";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnUnitInactiveSec = "10min";
      };
    };

    systemd.services.mlflow = {
      description = "MLflow experiment tracking";
      wantedBy = [ "multi-user.target" ];
      requires = [ "postgresql.service" ];
      after = [ "postgresql.service" ];
      # The runner executes forecasts; MLflow only records their metadata and artifacts.
      environment = {
        MLFLOW_SERVER_ENABLE_JOB_EXECUTION = "false";
        # The CLI starts Uvicorn with a fresh Python process.
        PYTHONPATH = trackingPython.pkgs.makePythonPath [ mlflow ];
      };
      serviceConfig = {
        User = "mlflow";
        Group = "mlflow";
        StateDirectory = "mlflow";
        StateDirectoryMode = "0700";
        WorkingDirectory = "/var/lib/mlflow";
        UMask = "0077";
        ExecStart = lib.concatStringsSep " " [
          "${lib.getExe mlflow} server"
          "--host 127.0.0.1 --port 5000 --workers 1"
          "--backend-store-uri postgresql+psycopg2:///mlflow?host=/run/postgresql"
          "--serve-artifacts --artifacts-destination /var/lib/mlflow/artifacts"
        ];
        Restart = "on-failure";
        RestartSec = "5s";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
      };
    };
  };
}
