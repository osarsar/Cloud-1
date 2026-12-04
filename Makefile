# Cloud-1 shortcuts. Everything here is a thin wrapper around ansible-playbook.
#
#   make setup         install Ansible + collections in a virtualenv
#   make vault         generate the encrypted secrets file (once)
#   make deploy        deploy to inventory/hosts.yml (your cloud servers)
#   make lab-up        start 2 local test VMs        make lab-deploy   deploy to them
#   make lab-check     deploy twice, prove the 2nd run changes nothing

# The virtualenv can live elsewhere (e.g. VENV=/goinfre/$USER/cloud1-venv when home is small).
VENV        ?= .venv
COLLECTIONS ?= $(VENV)/collections
LAB_VMS     ?= 2

export ANSIBLE_COLLECTIONS_PATH := $(abspath $(COLLECTIONS))
export ANSIBLE_VAULT            := $(VENV)/bin/ansible-vault

PLAYBOOK = $(VENV)/bin/ansible-playbook --vault-password-file .vault_pass site.yml

.PHONY: setup vault vault-view vault-edit deploy ping lab-up lab-down lab-destroy lab-status lab-ping lab-deploy lab-check

setup:
	python3 -m venv $(VENV)
	$(VENV)/bin/pip install --quiet --upgrade pip 'ansible-core>=2.17,<2.18'
	$(VENV)/bin/ansible-galaxy collection install -r requirements.yml -p $(COLLECTIONS)

vault:
	./scripts/new-vault.sh

vault-view:
	$(VENV)/bin/ansible-vault view --vault-password-file .vault_pass group_vars/all/vault.yml

vault-edit:
	$(VENV)/bin/ansible-vault edit --vault-password-file .vault_pass group_vars/all/vault.yml

# ---- real servers ----
ping:
	$(VENV)/bin/ansible cloud1 -m ping

deploy:
	$(PLAYBOOK)

# ---- local lab ----
lab-up:
	./lab/lab.sh up $(LAB_VMS)

lab-down:
	./lab/lab.sh down

lab-destroy:
	./lab/lab.sh destroy

lab-status:
	./lab/lab.sh status

lab-ping:
	$(VENV)/bin/ansible -i inventory/lab.yml cloud1 -m ping

lab-deploy:
	$(PLAYBOOK) -i inventory/lab.yml

# Idempotence test: the second run must report changed=0 (and no failures) on every host.
lab-check:
	$(PLAYBOOK) -i inventory/lab.yml
	$(PLAYBOOK) -i inventory/lab.yml | awk '{ print } /(changed|failed|unreachable)=[1-9]/ { bad = 1 } END { exit bad }' \
		&& echo "Idempotent: second run changed nothing" || { echo "NOT idempotent"; exit 1; }
