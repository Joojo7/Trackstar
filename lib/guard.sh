# shellcheck shell=bash
# The network guard: what a job's user may and may not reach from inside the VM.

# Ranges a job is never allowed to reach: the Mac and the LAN, the tailnet, link-local, loopback of the host.
GUARD_BLOCKED_CIDRS="10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 169.254.0.0/16 127.0.0.0/8"
# Lima's DNS forwarders: containers resolve names through these, so DNS must pass.
GUARD_DNS_ADDRS="192.168.5.2, 192.168.5.3"

# nft ruleset for the job user. $uid is expanded by the VM's provisioning script, not here.
guard_nft_rules() {
  local blocked="" cidr extra=""
  for cidr in $GUARD_BLOCKED_CIDRS; do blocked="${blocked:+$blocked, }$cidr"; done
  for cidr in $EXTRA_ALLOWED_CIDRS; do extra="${extra:+$extra, }$cidr"; done
  printf 'table inet runner_guard\n'
  printf 'delete table inet runner_guard\n'
  printf 'table inet runner_guard {\n'
  printf '  chain output {\n'
  printf '    type filter hook output priority 0; policy accept;\n'
  # shellcheck disable=SC2016
  printf '    meta skuid != $uid accept\n'
  printf '    oif "lo" accept\n'
  printf '    ip daddr { %s } meta l4proto { tcp, udp } th dport 53 accept\n' "$GUARD_DNS_ADDRS"
  [ -z "$extra" ] || printf '    ip daddr { %s } accept\n' "$extra"
  printf '    ip daddr { %s } reject\n' "$blocked"
  printf '    meta nfproto ipv6 reject\n'
  printf '  }\n'
  printf '}\n'
}
