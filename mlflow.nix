# The wave experiments use durable PostgreSQL metadata and local MLflow artifacts.
{ config, lib, pkgs, ... }:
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
        StateDirectory = "marola-wave-sync";
        StateDirectoryMode = "0700";
        UMask = "0022";
        ExecStart = lib.concatStringsSep " " [
          "${config.piabrota.marolaSite.package}/bin/marola-tools wave-sync"
          "https://github.com/marola-dev/marola-site.git"
          "http://127.0.0.1:5000"
          "/var/lib/marola-waves /var/lib/marola-wave-sync marola-wave"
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
