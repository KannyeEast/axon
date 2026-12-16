# The framework's commands. `just` lists them.
flake := justfile_directory()

alias c := check

# ── overview ────────
# This list
[group("default")]
default:
  @just --list

# ── flake ────────
# Check the flake, the sample cluster's systems and the cluster template, as CI does
[group("flake")]
check *ARGS: _stage
  #!/usr/bin/env bash
  set -euo pipefail
  cd {{flake}}
  nix flake check {{ARGS}}
  for host in $(nix eval --raw .#nixosConfigurations --apply 'c: toString (builtins.attrNames c)'); do
    echo "$host: $(nix eval --raw ".#nixosConfigurations.$host.config.system.build.toplevel.drvPath")"
  done
  repo=$(mktemp -d)
  trap 'rm -rf "$repo"' EXIT
  cd "$repo"
  nix flake init -t "{{flake}}#cluster"
  git init -q -b main
  git add --intent-to-add .
  nix flake check --override-input axon "{{flake}}"

# Build a cluster repo's host with this checkout of the framework
[group("flake")]
test HOST REPO="~/axon-hosts": _stage
  nix build --no-link --print-out-paths {{REPO}}#nixosConfigurations.{{HOST}}.config.system.build.toplevel --override-input axon {{flake}}

# Format, then offer to remove dead code
[group("flake")]
fmt:
  #!/usr/bin/env bash
  set -euo pipefail
  cd {{flake}}
  nix fmt
  if nix run nixpkgs#deadnix -- --fail .; then
    echo "No dead code."
  else
    read -rp "Remove the above? [y/N] " reply
    if [[ "$reply" =~ ^[Yy]$ ]]; then
      nix run nixpkgs#deadnix -- --edit .
    fi
  fi

# The host.toml / cluster.toml reference
[group("flake")]
docs:
  nix build {{flake}}#options --no-link --print-out-paths | xargs cat \
    | if command -v bat >/dev/null; then bat -l toml --style=plain; else cat; fi

# ── git ────────
# Push dev and put it up for review: the review branch and its pull request into main
[group("git")]
pr:
  #!/usr/bin/env bash
  set -euo pipefail
  cd {{flake}}
  git push origin dev
  git fetch -q origin main
  if git diff --quiet origin/main dev; then
    echo "main already has everything on dev."
    exit 0
  fi
  # a branch of its own, so pushing dev doesn't start a review; only this does
  git push origin +dev:review
  # git config, not git remote get-url: that one ignores remotes from the system config
  forge=$(git config --get remote.origin.url | sed -E 's#^(ssh://)?[^@/]+@([^:/]+)[:/]#https://\2/#; s#\.git$##')
  api=$(sed -E 's#^(https?://[^/]+)/(.*)$#\1/api/v1/repos/\2#' <<<"$forge")
  token=$(cat "${XDG_CONFIG_HOME:-$HOME/.config}/forgejo/token")
  call() { curl --silent --show-error --fail-with-body -H "Authorization: token $token" -H "Content-Type: application/json" "$@"; }
  open=$(call "$api/pulls?state=open&limit=50" | jq '[.[] | select(.base.ref == "main" and .head.ref == "review")] | length')
  if [ "$open" -eq 0 ]; then
    call -X POST "$api/pulls" --data '{"base": "main", "head": "review", "title": "dev to main"}' | jq -r .html_url
  fi

# ── private helpers ────────
# Flakes only see files git knows about
[private]
_stage:
  @git -C {{flake}} add --intent-to-add .
