# shellcheck shell=bash
# Public-repository safety. On a public repo, anyone can open a fork pull request
# whose workflow runs on your machine. Trackstar refuses public targets unless you
# opt in explicitly, and then checks GitHub's approval setting where the API allows.

PUBLIC_FLAG="--i-understand-public-repos"

# fork_approval_policy owner/repo -> prints the policy, or "unknown"
fork_approval_policy() {
  local response
  response="$(gh_api GET "/repos/$1/actions/permissions/fork-pr-contributor-approval" 2>/dev/null)" || { printf 'unknown\n'; return 0; }
  printf '%s' "$response" | jq -r '.approval_policy // "unknown"'
}

public_repo_warning() {
  cat >&2 <<WARN

  $1 is a PUBLIC repository.

  A self-hosted runner on a public repository lets anyone who can open a pull
  request run code on this Mac. Trackstar's VM-per-job design limits the damage,
  but it is not a reason to skip the GitHub setting below.

  Required: Settings > Actions > General > "Fork pull request workflows from
  outside collaborators" > "Require approval for all outside collaborators".

WARN
}

# safety_check_targets: 0 when every watched repository is private, or public and acknowledged.
safety_check_targets() {
  local repo status=0 policy
  while IFS= read -r repo; do
    [ -n "$repo" ] || continue
    repo_is_public "$repo"
    case $? in
      1) ;; # private
      0)
        if [ "$ALLOW_PUBLIC_REPOS" != 1 ]; then
          public_repo_warning "$repo"
          printf 'Refusing to continue. If you understand the risk, run setup again with %s\n' "$PUBLIC_FLAG" >&2
          status=1
        else
          public_repo_warning "$repo"
          policy="$(fork_approval_policy "$repo")"
          if [ "$policy" = all_external_contributors ]; then
            info "Good: $repo requires approval for all outside collaborators."
          else
            warn "$repo approval policy is '$policy'. Set it to 'Require approval for all outside collaborators'."
          fi
        fi
        ;;
      *) warn "could not tell whether $repo is public; check that the token can read it."; status=1 ;;
    esac
  done <<<"$(queue_repos)"
  return "$status"
}
