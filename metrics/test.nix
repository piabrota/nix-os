# checks.metrics: four VMs. `hub` has the collector, the public page and the pull (piabrota2's
# roles), `edge` has the collector and the published location on the site's vhost (piabrota's
# roles), `locked` has the page with `web.htpasswdFile` set, and `client` is an address that is not
# in the allow list. TLS and ACME are off in the VM (there is no ACME server), so every request is
# plain HTTP, and the names are the node names, not metrics.piabrota.art and www.piabrota.art.
# Everything else is the real module: the units, their sandbox, nginx, robots.txt and the agent
# block. Needs KVM to run in reasonable time.
{ pkgs, ... }:
{
  name = "metrics";

  nodes =
    let
      common = {
        imports = [ ../favicon.nix ../loco.nix ../metrics.nix ];
        networking.firewall.allowedTCPPorts = [ 80 ];
        environment.systemPackages = [ pkgs.jq pkgs.curl ];
      };
    in
    {
      hub = { lib, ... }: {
        imports = [ common ];
        services.openssh.enable = true;
        environment.etc."piabrota/metrics-tunnel.pub" = {
          text = "# The test installs its generated public key here.";
          mode = "0444";
        };
        piabrota.metrics = {
          workstation.enable = true;
          name = "piabrota2";
          label = "piabrota2 (KVM 4)";
          collector = {
            enable = true;
            interval = 2;
          };
          probe.enable = true;
          visits.enable = true;
          web = {
            enable = true;
            domain = "hub";
          };
          pull = {
            enable = true;
            url = "http://edge/_metrics/piabrota.json";
          };
        };
        services.nginx.virtualHosts.hub = {
          forceSSL = lib.mkForce false;
          enableACME = lib.mkForce false;
        };
      };

      locked = { lib, ... }: {
        imports = [ common ];
        piabrota.metrics.web = {
          enable = true;
          domain = "locked";
          htpasswdFile = "/etc/metrics-test-htpasswd";
        };
        services.nginx.virtualHosts.locked = {
          forceSSL = lib.mkForce false;
          enableACME = lib.mkForce false;
        };
        environment.systemPackages = [ pkgs.openssl ];
      };

      edge = { lib, nodes, ... }: {
        imports = [ common ../site.nix ];
        environment.systemPackages = [ pkgs.busybox pkgs.openssh (pkgs.callPackage ../scala { }) ];
        piabrota.metrics = {
          name = "piabrota";
          label = "piabrota (KVM 1)";
          collector = {
            enable = true;
            interval = 2;
          };
          publish = {
            enable = true;
            allowFrom = [ nodes.hub.networking.primaryIPAddress ];
          };
        };
        # The site, with a stand-in page in place of the Gleam build, on the name `edge`.
        piabrota.site = {
          enable = true;
          domain = "edge";
          redirectFrom = [ ];
          skills = null;
          figures = null;
          hermes = null;
          root = pkgs.runCommand "site-stand-in" { } ''
            mkdir $out
            echo the-site-home > $out/index.html
          '';
        };
        services.nginx.virtualHosts.edge = {
          addSSL = lib.mkForce false;
          enableACME = lib.mkForce false;
        };
      };

      client = {
        environment.systemPackages = [ pkgs.curl pkgs.jq ];
      };
    };

  testScript = ''
    import json

    start_all()
    hub.wait_for_unit("nginx.service")
    edge.wait_for_unit("nginx.service")
    locked.wait_for_unit("nginx.service")

    def code(node, cmd):
        return node.succeed(f"curl -s -o /dev/null -w '%{{http_code}}' {cmd}").strip()

    with subtest("The collector writes a valid, fresh file on both hosts"):
        for node, name in ((hub, "piabrota2"), (edge, "piabrota")):
            node.wait_until_succeeds(f"jq -e '.host == \"{name}\" and .v == 1' /run/metrics-web/{name}.json")
            node.succeed(f"jq -e '(now - .ts) < 20 and .vcpus >= 1 and .mem.total > 0 and .procs_total > 10 and (.top_mem | length) == 10' /run/metrics-web/{name}.json")
            node.succeed(f"jq -e '[.top_mem[].user] | index(\"root\")' /run/metrics-web/{name}.json")
            # The inventory: what the node's config declares; no Hermes, no OpenRig, one vhost or more.
            node.succeed(f"jq -e '.services_running > 5 and .inventory.sites >= 1 and .inventory.skills == 0 and .inventory.rigs == 0 and .inventory.packages > 0' /run/metrics-web/{name}.json")
            assert node.succeed(f"stat -c %a /run/metrics-web/{name}.json").strip() == "644"
            node.succeed("systemctl is-active metrics-collect.timer")
            node.fail("systemctl is-failed metrics-collect.service")

    with subtest("Workstation data crosses a private SSH forward and is filtered before publication"):
        hub.wait_for_unit("sshd.service")
        edge.succeed("ssh-keygen -q -t ed25519 -N \"\" -f /tmp/workstation-key")
        hub.succeed("test ! -L /etc/piabrota/metrics-tunnel.pub && test $(stat -c %a /etc/piabrota/metrics-tunnel.pub) = 444")
        public_key = edge.succeed("cat /tmp/workstation-key.pub").strip()
        hub.succeed(f"printf '%s\n' '{public_key}' > /tmp/metrics-tunnel.pub && install -m 0444 /tmp/metrics-tunnel.pub /etc/piabrota/metrics-tunnel.pub")
        host_key = hub.succeed("cat /etc/ssh/ssh_host_ed25519_key.pub").strip()
        edge.succeed(f"printf '%s\n' 'hub {host_key}' > /tmp/workstation-known-hosts")
        edge.succeed("METRICS_NAME=piabrota3 OUT_DIR=/tmp/workstation-web STATE_DIR=/tmp/workstation-state piabrota metrics-collect")
        edge.succeed("""jq -e '.host == "piabrota3" and .vcpus > 0 and (.cpu.cores | length) > 0 and .mem.total > 0 and (has("top_mem") or has("units") | not)' /tmp/workstation-web/piabrota3.json""")
        payload = json.dumps({"v": 1, "host": "piabrota3", "cpu": {"cores": [30], "total_pct": 30, "secret": "alice"},
                              "gpu": {"usage_pct": 55, "vram_used_bytes": 1024, "vram_total_bytes": 2048, "temp_c": 48,
                                      "memory_activity_pct": 16, "graphics_clock_mhz": 2715, "memory_clock_mhz": 10251,
                                      "power_w": 152.1, "power_limit_w": 450, "pstate": "P2", "encoder_pct": 0,
                                      "decoder_pct": 3, "pcie_rx_mb_per_s": 119, "pcie_tx_mb_per_s": 31,
                                      "processes": [{"user": "alice"}]},
                              "system": {"os": "Ubuntu 26.04.1 LTS"}, "cpu_temp_c": 52, "top_mem": [{"user": "alice"}]})
        edge.succeed(f"""printf '%s' '{payload}' | jq -c '.ts = now' > /tmp/workstation-web/piabrota3.json""")
        edge.succeed("busybox httpd -p 127.0.0.1:19108 -h /tmp/workstation-web")
        ssh = "ssh -F /dev/null -i /tmp/workstation-key -o UserKnownHostsFile=/tmp/workstation-known-hosts -o StrictHostKeyChecking=yes -o BatchMode=yes"
        edge.fail(f"{ssh} metrics-tunnel@hub id")
        edge.fail(f"{ssh} -o ExitOnForwardFailure=yes -fNT -R 127.0.0.1:19110:127.0.0.1:19108 metrics-tunnel@hub")
        edge.succeed(f"{ssh} -o ExitOnForwardFailure=yes -fNT -R 127.0.0.1:19109:127.0.0.1:19108 metrics-tunnel@hub")
        hub.succeed("curl -fsS --max-time 3 http://127.0.0.1:19109/piabrota3.json | jq -e '.host == \"piabrota3\"'")
        client.fail("curl -fsS --max-time 2 http://hub:19109/piabrota3.json")
        client.wait_until_succeeds("curl -fsS http://hub/data/piabrota3.json | jq -e '.gpu.temp_c == 48 and .cpu_temp_c == 52 and .system.os == \"Ubuntu 26.04.1 LTS\" and (tostring | contains(\"alice\") | not)'")
        client.wait_until_succeeds("curl -fsS http://hub/data/all.json | jq -e '.hosts.piabrota3.data.gpu.usage_pct == 55'")
        client.wait_until_succeeds("curl -fsS http://hub/metrics | grep 'gpu_vram_used_bytes{host=\"piabrota3\"} 1024'")
        client.succeed("""curl -fsS http://hub/data/piabrota3.json | jq -e '.gpu | .memory_activity_pct == 16 and
          .graphics_clock_mhz == 2715 and .memory_clock_mhz == 10251 and .power_w == 152.1 and
          .power_limit_w == 450 and .pstate == "P2" and .encoder_pct == 0 and .decoder_pct == 3 and
          .pcie_rx_mb_per_s == 119 and .pcie_tx_mb_per_s == 31'""")
        client.succeed("""curl -fsS http://hub/data/all.json | jq -e '.hosts.piabrota3.data.gpu.pstate == "P2"'""")
        client.succeed("""curl -fsS http://hub/metrics | grep 'gpu_pcie_rx_mb_per_second{host="piabrota3"} 119'""")
        hub.succeed("systemctl is-active metrics-pull-piabrota3.timer")

    with subtest("The probe asks the hub's site, and the collector shows the answer"):
        hub.wait_until_succeeds("jq -e '.domains.list[] | select(.name == \"hub\") | .up and .code == 200' /run/metrics-web/piabrota2.json", timeout=60)
        hub.succeed("jq -e '.domains.total == .domains.up and (.system.nixos | length) > 0' /run/metrics-web/piabrota2.json")
        # The VM cannot reach GitHub: no count, and the unit does not fail.
        hub.succeed("jq -e 'has(\"repo\") | not' /run/metrics-web/piabrota2.json")
        hub.fail("systemctl is-failed metrics-probe.service")
        hub.fail("ls -A /run/metrics-web | grep -q probe")

    with subtest("The collector's sandbox"):
        assert hub.succeed("systemctl show metrics-collect.service -p PrivateNetwork --value").strip() == "yes"
        hub.succeed("systemctl show metrics-collect.service -p MemoryMax --value | grep -qx 67108864")
        print(hub.succeed("systemd-analyze security metrics-collect.service --no-pager | tail -n 1"))
        print(hub.succeed("systemd-analyze security metrics-pull.service --no-pager | tail -n 1"))
        print(hub.succeed("systemd-analyze security metrics-probe.service --no-pager | tail -n 1"))

    BROWSER = "-A 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36'"
    TAG = "noindex, nofollow, noarchive, noimageindex, noai, noimageai"

    with subtest("The page and its data are public"):
        assert code(client, "http://hub/") == "200"
        assert code(client, "http://hub/data/piabrota2.json") == "200"
        # No login is set, so a login that a client sends is ignored: this is a normal request.
        assert code(client, "-u metrics:wrong http://hub/") == "200"
        assert code(client, "-u metrics:wrong http://hub/data/piabrota2.json") == "200"
        # No grep -q: it closes the pipe early and curl fails with exit code 23.
        client.succeed("curl -s http://hub/ | grep -c 'piabrota metrics'")
        client.succeed("curl -s http://hub/data/piabrota2.json | jq -e '.host == \"piabrota2\"'")
        client.succeed("curl -sI http://hub/data/piabrota2.json | grep -i '^cache-control: no-store'")
        client.succeed("curl -sI http://hub/data/piabrota2.json | grep -i '^x-frame-options: DENY'")

    with subtest("Every host's numbers for machines: /data/all.json and /metrics"):
        hub.wait_until_succeeds("jq -e '.hosts.piabrota2.fresh and .hosts.piabrota2.data.uptime_s > 0' /run/metrics-web/all.json", timeout=60)
        client.succeed("curl -s http://hub/data/all.json | jq -e '.v == 1 and (.hosts | has(\"piabrota2\"))'")
        assert code(client, "http://hub/metrics") == "200"
        client.succeed("curl -sI http://hub/metrics | grep -i '^content-type: text/plain; version=0.0.4'")
        client.succeed("curl -sI http://hub/metrics | grep -i '^cache-control: no-store'")
        client.succeed("curl -s http://hub/metrics | grep -c '^piabrota_host_fresh{host=\"piabrota2\"} 1$'")
        assert code(client, "-A GPTBot http://hub/metrics") == "403"
        assert hub.succeed("systemctl show metrics-export.service -p PrivateNetwork --value").strip() == "yes"
        hub.fail("systemctl is-failed metrics-export.service")
        # Not on a host without the page.
        edge.fail("systemctl cat metrics-export.service")

    with subtest("robots.txt tells every crawler to go away"):
        assert code(client, "http://hub/robots.txt") == "200"
        client.succeed("curl -sI http://hub/robots.txt | grep -i '^content-type: text/plain'")
        client.succeed("curl -sI http://hub/robots.txt | grep -i '^cache-control: public, max-age=86400'")
        robots = client.succeed("curl -s http://hub/robots.txt")
        assert "User-agent: GPTBot\nDisallow: /\n" in robots, robots
        assert "User-agent: ClaudeBot\nDisallow: /\n" in robots, robots
        assert robots.endswith("User-agent: *\nDisallow: /\n"), robots
        assert robots.count("User-agent:") == robots.count("Disallow: /\n") >= 170, robots

    with subtest("Named AI agents get a 403, every other client a 200"):
        for agent in ("GPTBot", "gptbot/1.1", "Mozilla/5.0 (compatible; ClaudeBot/1.0)", "Google-Extended",
                      "ChatGPT Agent", "Mozilla/5.0 (compatible; bigsur.ai)", "DeepSeekBot/1.0"):
            assert code(client, f"-A '{agent}' http://hub/") == "403", agent
            assert code(client, f"-A '{agent}' http://hub/data/piabrota2.json") == "403", agent
            assert code(client, f"-A '{agent}' http://hub/favicon.svg") == "403", agent
            # The file that tells the agent to go away stays readable.
            assert code(client, f"-A '{agent}' http://hub/robots.txt") == "200", agent
        assert code(client, f"{BROWSER} http://hub/") == "200"
        assert code(client, f"{BROWSER} http://hub/data/piabrota2.json") == "200"
        assert code(client, "http://hub/") == "200"  # curl's own User-Agent
        assert code(client, "-A python-requests/2.31.0 http://hub/") == "200"
        # Link previews: the list leaves out names that would match these.
        assert code(client, "-A 'LinkedInBot/1.0 (compatible; Mozilla/5.0)' http://hub/") == "200"
        assert code(client, "-A 'facebookexternalhit/1.1' http://hub/") == "200"
        assert code(client, "-H 'User-Agent:' http://hub/") == "200"  # no User-Agent

    with subtest("A page a browser gets is a visit; a bot, a script or a JSON poll is not"):
        # Let the public rate-limit bucket drain after the preceding API and bot requests.
        hub.sleep(4)
        hub.succeed("rm -f /run/metrics-state/piabrota2.visits && : > /var/log/nginx/visits.log")
        for _ in range(3):
            assert code(client, f"{BROWSER} http://hub/") == "200"
        assert code(client, f"{BROWSER} http://hub/data/piabrota2.json") == "200"
        assert code(client, f"{BROWSER} http://hub/nothing") == "404"
        assert code(client, "http://hub/") == "200"  # curl
        assert code(client, "-A 'Mozilla/5.0 (compatible; Googlebot/2.1)' http://hub/") == "200"
        assert code(client, "-A GPTBot http://hub/") == "403"
        assert hub.succeed("wc -l < /var/log/nginx/visits.log").strip() == "3"
        hub.succeed("awk 'NF != 3 || $2 != \"hub\" { exit 1 }' /var/log/nginx/visits.log")
        # The other requests still reach access.log, in the combined format.
        hub.succeed("grep -q 'GET /nothing HTTP/1.1. 404' /var/log/nginx/access.log")
        hub.wait_until_succeeds("jq -e '.domains.list[] | select(.name == \"hub\") | .views == 3 and .visitors == 1' /run/metrics-web/piabrota2.json", timeout=150)
        hub.succeed("jq -e '.domains.views == 3 and .domains.visitors == 1' /run/metrics-web/piabrota2.json")
        hub.fail("systemctl is-failed metrics-probe.service")

    with subtest("Every response carries X-Robots-Tag"):
        for path in ("/", "/data/piabrota2.json", "/robots.txt", "/favicon.svg"):
            client.succeed(f"curl -sI http://hub{path} | grep -i '^x-robots-tag: {TAG}'")
        client.succeed(f"curl -sI -A GPTBot http://hub/ | grep -i '^x-robots-tag: {TAG}'")

    with subtest("With web.htpasswdFile set, the page asks for a login again"):
        locked.succeed("echo \"metrics:$(openssl passwd -apr1 s3cret)\" > /etc/metrics-test-htpasswd && chmod 644 /etc/metrics-test-htpasswd")
        assert code(client, "http://locked/") == "401"
        assert code(client, "http://locked/data/x.json") == "401"
        assert code(client, "-u metrics:wrong http://locked/") == "401"
        assert code(client, "-u metrics:s3cret http://locked/") == "200"
        assert code(client, "-A GPTBot -u metrics:s3cret http://locked/") == "403"

    with subtest("The state is not in the served folder"):
        hub.succeed("test -s /run/metrics-state/piabrota2.state")
        hub.fail("ls -A /run/metrics-web | grep -q state")
        assert code(client, "http://hub/data/piabrota2.state") == "404"

    with subtest("The hub pulls the edge's file"):
        hub.wait_until_succeeds("jq -e '.host == \"piabrota\"' /run/metrics-web/piabrota.json", timeout=60)
        client.succeed("curl -s http://hub/data/piabrota.json | jq -e '.label == \"piabrota (KVM 1)\"'")
        hub.fail("systemctl is-failed metrics-pull.service")

    with subtest("The edge serves its file to the hub's address only"):
        assert code(client, "-4 http://edge/_metrics/piabrota.json") == "403"
        assert code(hub, "-4 http://edge/_metrics/piabrota.json") == "200"
        assert code(edge, "-4 http://edge/_metrics/piabrota.json") == "403"
        assert code(client, "-4 http://edge/_metrics/piabrota2.json") == "404"

    with subtest("The site's other paths are the same"):
        assert client.succeed("curl -s http://edge/").strip() == "the-site-home"
        assert code(client, "http://edge/nixos") == "302"
        assert code(client, "http://edge/nothing-here") == "404"

    with subtest("A stopped edge collector leaves the pulled file as it was"):
        edge.succeed("systemctl stop metrics-collect.timer")
        # is-active fails while a oneshot is "activating", so ask for the state itself.
        edge.wait_until_succeeds("systemctl show metrics-collect.service -p ActiveState --value | grep -qx inactive")
        hub.succeed("systemctl is-active metrics-pull.timer")
        # The hub's copy may lag the edge's file by a pull or two (a VM is slow): wait until it
        # has caught up with the last file the edge wrote, then watch it stay.
        last = json.loads(edge.succeed("cat /run/metrics-web/piabrota.json"))["ts"]
        hub.wait_until_succeeds(f"jq -e '.ts == {last}' /run/metrics-web/piabrota.json", timeout=120)
        before = last
        mine_before = json.loads(hub.succeed("cat /run/metrics-web/piabrota2.json"))["ts"]
        hub.sleep(10)
        after = json.loads(hub.succeed("cat /run/metrics-web/piabrota.json"))["ts"]
        mine_after = json.loads(hub.succeed("cat /run/metrics-web/piabrota2.json"))["ts"]
        assert before == after, (before, after)
        assert mine_after > mine_before, (mine_before, mine_after)
        assert client.succeed("curl -s http://hub/data/piabrota.json | jq .ts").strip() == str(after)

    with subtest("A failed pull keeps the old file and the unit does not fail"):
        edge.succeed("systemctl stop nginx.service")
        hub.sleep(6)
        hub.succeed("jq -e '.host == \"piabrota\"' /run/metrics-web/piabrota.json")
        hub.fail("systemctl is-failed metrics-pull.service")
  '';
}
