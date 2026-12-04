*This project has been created as part of the 42 curriculum by osarsar.*

# Cloud-1: automated deployment of Inception

One command deploys a WordPress site to one or many fresh **Ubuntu 22.04** servers
(only an SSH daemon and Python needed) using **Ansible** and **Docker Compose**.

```
                 Internet
                    │  only 22, 80, 443 open (ufw)
            ┌───────▼────────┐
            │     nginx      │  TLS 1.2/1.3, routes by URL path
            └──┬──────────┬──┘
     /  (*.php)│          │ /phpmyadmin/          network "frontend"
       ┌───────▼───┐  ┌───▼────────┐
       │ wordpress │  │ phpmyadmin │
       │ (php-fpm) │  │            │
       └───────┬───┘  └───┬────────┘
               │          │                       network "backend" (internal:
            ┌──▼──────────▼──┐                     no route to the outside)
            │    mariadb     │
            └────────────────┘
   volumes: db_data (database), wp_data (WordPress files, uploads)
```

## Requirements met

| Requirement | How |
|---|---|
| Fully automated, fresh Ubuntu 22.04 + SSH + Python | `site.yml` installs everything else (Docker, firewall, stack) |
| 1 process = 1 container | `db`, `wordpress` (php-fpm), `phpmyadmin`, `nginx`. `wpcli` is a one-shot tool, run by Ansible and removed (`--rm`) |
| `docker-compose.yml` | `roles/app/templates/docker-compose.yml.j2` → `/opt/cloud1/docker-compose.yml` |
| Restarts after reboot | Docker enabled at boot + `restart: unless-stopped` |
| Data kept after reboot | Named volumes `db_data` and `wp_data` |
| Several servers in parallel | Add hosts to the inventory; Ansible runs them in parallel (`forks = 10`) |
| Database not reachable from the internet | MariaDB publishes no port and sits on an `internal` network; only nginx publishes 80/443 |
| Only ports 22, 80, 443 | `ufw`: default deny incoming, allow 22/80/443 |
| TLS | Self-signed by default, Let's Encrypt with `tls_mode: letsencrypt` + a domain |
| URL routing | `/` → WordPress, `/phpmyadmin/` → phpMyAdmin, `http://` → `https://` |
| Ansible roles | `common`, `firewall`, `docker`, `tls`, `app`, `letsencrypt` |
| Portable | Nothing host-specific in the roles; tested on newly created VMs |
| Idempotent | 2nd run reports `changed=0` (`make lab-check`) |
| No hard-coded secrets | Passwords are random, in an Ansible Vault file that is git-ignored |

## Usage

```bash
make setup            # Ansible + collections in a virtualenv (.venv, or VENV=/path)
make vault            # random passwords -> group_vars/all/vault.yml (encrypted) + .vault_pass key
cp inventory/hosts.example.yml inventory/hosts.yml   # put your server IP(s) here
make ping             # check Ansible reaches the servers
make deploy           # deploy (all servers in parallel)
make vault-view       # show the passwords (WordPress admin, DB user)
```

Then open `https://<server>/` (WordPress, admin at `/wp-admin/`) and
`https://<server>/phpmyadmin/` (log in with `wp_user` + `vault_db_password`).

Let's Encrypt: point a domain (e.g. a free DuckDNS name) at the server, then in the inventory set
`domain: yourname.duckdns.org`, `tls_mode: letsencrypt` and `letsencrypt_email`. A systemd timer renews it.

### Local test lab (free)

`lab/lab.sh` boots fresh Ubuntu 22.04 cloud images with qemu/KVM, set up like a cloud instance
(the `ubuntu` user with your SSH key). VM *n* is on `127.0.0.1`: SSH `220n`, HTTPS `844n`.

```bash
make lab-up           # 2 VMs (LAB_VMS=1 for one)
make lab-deploy       # deploy to both, in parallel
make lab-check        # deploy twice: the 2nd run must change nothing
./lab/lab.sh ssh 1    # shell on VM 1
make lab-destroy
```

## Repository layout

```
site.yml                    the playbook: which roles run, in which order
ansible.cfg                 inventory, parallelism (forks), SSH pipelining
inventory/                  hosts.example.yml (real servers), lab.yml (local VMs)
group_vars/all/main.yml     settings (domain, users, pinned image versions)
group_vars/all/vault.yml    secrets, encrypted, NOT in git (vault.example.yml shows its shape)
roles/common                base packages, SSH: keys only
roles/firewall              ufw: 22/80/443 only
roles/docker                Docker Engine + compose plugin from Docker's apt repo
roles/tls                   self-signed certificate
roles/app                   compose file, nginx config, secrets, WordPress install via wp-cli
roles/letsencrypt           real certificate + renewal timer (optional)
lab/lab.sh                  local qemu test VMs
```

## Design notes (for the defense)

- **Why official images?** Cloud-1 allows them, unlike Inception. They are maintained, and the
  versions are pinned (never `latest`) so every deployment gets the same images.
- **Idempotence.** Each task describes a *state* (package present, file content, stack up).
  Commands that are not naturally idempotent are guarded: `creates:` (certificates),
  `wp core is-installed` / `wp user get` checks before installing.
- **Secrets.** In git: only an encrypted vault file, and in this repo it is git-ignored too. On the
  server: files in a root-only directory, mounted into containers as Docker secrets
  (`/run/secrets/...`, read through `*_FILE` variables), so they don't show up in
  `docker inspect` the way environment variables do. WordPress passwords are passed to wp-cli on
  stdin, so they never appear in `ps`.
- **Docker and ufw.** Docker publishes ports with its own iptables rules, which bypass ufw. So the
  rule is: only nginx publishes ports. The database is on an `internal` network.
- **Three traps hit while building this:**
  1. nginx checks regex locations (`~ \.php$`) before plain prefix locations, so
     `/phpmyadmin/index.php` went to WordPress. Fix: `location ^~ /phpmyadmin/`.
  2. Bind-mounting a single file: Ansible replaces files atomically (new inode), and the container
     kept seeing the old file. Fix: mount the directory.
  3. On a fresh, slow instance MariaDB's first start (creating its data files) took ~2 minutes,
     longer than the healthcheck allowed, so compose declared it unhealthy. Fix: `start_period: 5m`
     (failures during it don't count, and the first success ends it).
- **Known limit.** Changing a DB password in the vault after the first deployment does not change it
  in MariaDB (the image only uses it when it creates the database). Changing it takes a manual
  `ALTER USER`.

## Resources

- Ansible docs: <https://docs.ansible.com/>, `community.docker.docker_compose_v2`, `community.general.ufw`
- Docker Compose file reference: <https://docs.docker.com/reference/compose-file/>
- Official images: `mariadb`, `wordpress`, `phpmyadmin`, `nginx` on Docker Hub (environment variables, `*_FILE` secrets)
- WP-CLI: <https://developer.wordpress.org/cli/commands/>
- nginx location matching: <https://nginx.org/en/docs/http/ngx_http_core_module.html#location>
- Docker and ufw: <https://docs.docker.com/engine/network/packet-filtering-firewalls/>

### Use of AI

Claude (Anthropic) was used as a coding assistant: to draft the Ansible roles, the compose and nginx
templates, the lab script, and this README, and to run the tests on the local VMs (fresh deploy,
idempotence, reboot, firewall).

<!-- TODO osarsar: complete this honestly once you have reviewed the code, e.g. which parts you
rewrote, what you checked with peers, which design choices you kept or changed and why. -->

