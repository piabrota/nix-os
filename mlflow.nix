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

    systemd.services.marola-wave-global = lib.mkIf
      (config.piabrota.marolaSite.enable && (config.piabrota.marolaSite.package.waveGlobalMlflow or false))
      {
        description = "Archive the staged global Marola wave forecast in MLflow and publish it";
        requires = [ "mlflow.service" ];
        after = [ "mlflow.service" ];
        unitConfig.ConditionPathExists = "/var/lib/marola-waves/.sync-private/global-inbox/latest.json";
        serviceConfig = {
          Type = "oneshot";
          User = "marola";
          Group = "marola";
          UMask = "0022";
          ExecStart = utils.escapeSystemdExecArgs [
            "${config.piabrota.marolaSite.package}/bin/marola-tools"
            "wave-sync-global"
            "/var/lib/marola-waves/.sync-private/global-inbox"
            "http://127.0.0.1:5000"
            "/var/lib/marola-waves"
            "/var/lib/marola-waves/.sync-private"
            "marola-wave"
          ];
          TimeoutStartSec = "15min";
          NoNewPrivileges = true;
          PrivateTmp = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          ReadWritePaths = [ "/var/lib/marola-waves" ];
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
