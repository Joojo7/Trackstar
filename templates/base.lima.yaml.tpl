# Lima template for the Trackstar base VM, rendered by `trackstar` from your config.
# A base VM is built from this once; every job runs in a copy-on-write clone of it
# that is deleted afterwards.
#
# Isolation model. Jobs run as the unprivileged `runner` user: no sudo, not in
# the `docker` group. Docker for jobs is a ROOTLESS daemon owned by `runner`,
# so nothing a job runs (its containers included) can become root in the VM.
# That is what makes the network guard hold: the kernel enforces it for every
# packet `runner` sends, and only root could lift it.

base: template:docker-rootful

vmType: vz

# Apple Silicon only, and only when ROSETTA=1: run x86-64 programs and images in the VM.
@ROSETTA@

# Hard caps, enforced by the hypervisor, so a job can never starve the host.
cpus: @CPUS@
memory: @MEMORY@
disk: @DISK@

# Nothing from the Mac is visible inside the VM: no home folder, no keys.
mounts: []

provision:
  - mode: system
    script: |
      #!/bin/bash
      # Lima runs this on every boot; the heavy setup happens once, in the
      # base VM, and clones skip it.
      set -euo pipefail
      [ -e /var/lib/runner-provisioned ] && exit 0
      export DEBIAN_FRONTEND=noninteractive

      apt-get update -q
      apt-get install -y -q git curl jq ripgrep ca-certificates build-essential python3 \
        nftables uidmap dbus-user-session slirp4netns docker-ce-rootless-extras

      # The job user: no sudo, not in the docker group.
      id runner >/dev/null 2>&1 || useradd --create-home --shell /bin/bash runner
      gpasswd -d runner docker >/dev/null 2>&1 || true
      uid="$(id -u runner)"

      # The system (root) Docker is for nobody: off for good.
      systemctl disable --now docker.service docker.socket containerd.service || true

      # Network guard, applied at every boot before anything else runs.
      cat > /etc/runner-guard.nft <<NFT
@NFT_RULES@
      NFT
      cat > /etc/systemd/system/runner-guard.service <<UNIT
      [Unit]
      Description=Network guard for CI jobs (no Mac, LAN or tailnet)
      DefaultDependencies=no
      Before=network-pre.target user@$uid.service
      Wants=network-pre.target

      [Service]
      Type=oneshot
      RemainAfterExit=yes
      ExecStart=/usr/sbin/nft -f /etc/runner-guard.nft

      [Install]
      WantedBy=sysinit.target
      UNIT
      systemctl daemon-reload
      systemctl enable --now runner-guard.service

@REGISTRY_MIRRORS@
      # Rootless Docker owned by the runner user, started at boot (linger).
      loginctl enable-linger runner
      for _ in $(seq 1 30); do [ -S "/run/user/$uid/bus" ] && break; sleep 1; done
      sudo -u runner -H env XDG_RUNTIME_DIR="/run/user/$uid" \
        DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
        dockerd-rootless-setuptool.sh install
      sudo -u runner -H env XDG_RUNTIME_DIR="/run/user/$uid" \
        DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
        systemctl --user enable docker.service

      # The GitHub runner agent, for this VM's processor type.
      cd /home/runner
      if [ ! -x actions-runner/run.sh ]; then
        arch="$(uname -m | sed -e 's/x86_64/x64/' -e 's/aarch64/arm64/')"
        version="$(curl -fsSL https://api.github.com/repos/actions/runner/releases/latest | jq -r .tag_name | sed 's/^v//')"
        mkdir -p actions-runner
        curl -fsSL "https://github.com/actions/runner/releases/download/v${version}/actions-runner-linux-${arch}-${version}.tar.gz" \
          | tar -xz -C actions-runner
        actions-runner/bin/installdependencies.sh
      fi
      # The runner agent loads .env into every job: point Docker clients and
      # testcontainers (including its reaper's socket mount) at the rootless daemon.
      cat > actions-runner/.env <<ENV
      XDG_RUNTIME_DIR=/run/user/$uid
      DOCKER_HOST=unix:///run/user/$uid/docker.sock
      TESTCONTAINERS_DOCKER_SOCKET_OVERRIDE=/run/user/$uid/docker.sock
      ENV
      chown -R runner:runner actions-runner
@PRELOAD_IMAGES@
      touch /var/lib/runner-provisioned
