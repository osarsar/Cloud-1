#!/usr/bin/env bash
# Create group_vars/all/vault.yml with random passwords, encrypted with Ansible Vault.
# The vault key goes to .vault_pass. Both files are in .gitignore: no secret ever reaches git.
set -euo pipefail
cd "$(dirname "$0")/.."

VAULT=group_vars/all/vault.yml
KEY=.vault_pass
ANSIBLE_VAULT="${ANSIBLE_VAULT:-ansible-vault}"

[[ -e "$VAULT" ]] && { echo "$VAULT already exists, not overwriting (delete it first)."; exit 1; }

rand() { openssl rand -base64 32 | tr -dc 'A-Za-z0-9' | head -c "${1:-24}"; }

umask 077
[[ -f "$KEY" ]] || rand 48 > "$KEY"

cat > "$VAULT" <<EOF
vault_db_root_password: "$(rand)"
vault_db_password: "$(rand)"
vault_wp_admin_password: "$(rand)"
vault_wp_user_password: "$(rand)"
EOF
"$ANSIBLE_VAULT" encrypt --vault-password-file "$KEY" "$VAULT"
echo "Created $VAULT (encrypted). Show it with: make vault-view"
