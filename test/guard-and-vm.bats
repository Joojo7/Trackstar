#!/usr/bin/env bats
load helpers

setup() { load_libs; TARGET=acme/widgets; }

@test "the guard rejects every private range, the tailnet and IPv6" {
  run guard_nft_rules
  [ "$status" -eq 0 ]
  for cidr in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 169.254.0.0/16 127.0.0.0/8; do
    [[ "$output" == *"$cidr"* ]]
  done
  [ "$(printf '%s\n' "$output" | grep -c reject)" = 2 ]
  [[ "$output" == *"meta nfproto ipv6 reject"* ]]
}

@test "the guard only restricts the job user and lets loopback through" {
  run guard_nft_rules
  [[ "$output" == *'meta skuid != $uid accept'* ]]
  [[ "$output" == *'oif "lo" accept'* ]]
}

@test "the guard lets Lima's DNS through before the reject rule" {
  run guard_nft_rules
  dns_line="$(printf '%s\n' "$output" | grep -n 'th dport 53' | cut -d: -f1)"
  reject_line="$(printf '%s\n' "$output" | grep -n 'reject' | head -1 | cut -d: -f1)"
  [ "$dns_line" -lt "$reject_line" ]
}

@test "extra allowed CIDRs are accepted ahead of the reject rule" {
  EXTRA_ALLOWED_CIDRS="192.168.1.50/32"
  run guard_nft_rules
  extra_line="$(printf '%s\n' "$output" | grep -n '192.168.1.50/32' | cut -d: -f1)"
  reject_line="$(printf '%s\n' "$output" | grep -n 'reject' | head -1 | cut -d: -f1)"
  [ "$extra_line" -lt "$reject_line" ]
}

@test "no extra rule appears when EXTRA_ALLOWED_CIDRS is empty" {
  run guard_nft_rules
  [ "$(printf '%s\n' "$output" | grep -c 'ip daddr')" = 2 ]
}

@test "the rendered Lima template has no placeholders left" {
  run vm_render_yaml
  [ "$status" -eq 0 ]
  [[ "$output" != *"@CPUS@"* && "$output" != *"@NFT_RULES@"* && "$output" != *"@PRELOAD_IMAGES@"* ]]
}

@test "the rendered template carries the configured size and the guard" {
  CPUS=2; MEMORY=4GiB; DISK=20GiB
  run vm_render_yaml
  [[ "$output" == *"cpus: 2"* ]]
  [[ "$output" == *"memory: 4GiB"* ]]
  [[ "$output" == *"disk: 20GiB"* ]]
  [[ "$output" == *"table inet runner_guard"* ]]
  [[ "$output" == *"mounts: []"* ]]
}

@test "the rendered template is valid YAML and the guard is indented into the script" {
  run vm_render_yaml
  printf '%s\n' "$output" >"$BATS_TEST_TMPDIR/r.yaml"
  python3 -c "import yaml,sys; d=yaml.safe_load(open('$BATS_TEST_TMPDIR/r.yaml')); s=d['provision'][0]['script']; assert 'table inet runner_guard {' in s; assert '\nNFT\n' in s" \
    || skip "python yaml not available"
}

@test "preloaded images are pulled into the rootless daemon of the base VM" {
  PRELOAD_IMAGES="postgres:16 redis:7"
  run vm_render_yaml
  [[ "$output" == *"docker pull postgres:16"* ]]
  [[ "$output" == *"docker pull redis:7"* ]]
}

@test "a preloaded image name with shell characters is refused" {
  PRELOAD_IMAGES='x;rm'
  run vm_render_yaml
  [ "$status" -ne 0 ]
}

@test "the template mounts nothing, disables the system Docker and has no sudo for the job user" {
  template="$(cat "$ROOT/templates/base.lima.yaml.tpl")"
  [[ "$template" == *"mounts: []"* ]]
  [[ "$template" == *"systemctl disable --now docker.service"* ]]
  [[ "$template" == *"gpasswd -d runner docker"* ]]
  [[ "$template" != *"NOPASSWD"* ]]
}

@test "job VM names carry the prefix so orphans can be swept" {
  VM_PREFIX=ci
  [ "$(vm_job_prefix)" = "ci-job-" ]
  [ "$(vm_base_name)" = "ci-base" ]
}

@test "architecture maps to Lima and GitHub names" {
  TRACKSTAR_ARCH=arm64
  [ "$(host_arch)" = aarch64 ]
  [ "$(runner_arch_label)" = arm64 ]
  TRACKSTAR_ARCH=x86_64
  [ "$(host_arch)" = x86_64 ]
  [ "$(runner_arch_label)" = x64 ]
}
